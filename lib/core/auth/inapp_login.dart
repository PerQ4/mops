import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../webview/webview_environment.dart';

/// Встроенный браузер для входа — на Windows и macOS.
///
/// На Linux панель входа сделана на WebKitGTK (`linux/runner/webview_login.cc`):
/// Flutter встроенного браузера там не предоставляет. На остальных системах
/// используем `flutter_inappwebview` — он работает через WebView2 в Windows и
/// WKWebView в macOS, и у него есть доступ к cookie.
///
/// Возвращает строку cookie после входа или null, если вход закрыли.
Future<String?> openInAppLogin(
  BuildContext context, {
  required String url,
  required String cookieHost,
  required bool Function(String cookies) isDone,
}) {
  return Navigator.of(context).push<String>(
    MaterialPageRoute<String>(
      builder: (BuildContext context) => _LoginPage(
        url: url,
        cookieHost: cookieHost,
        isDone: isDone,
      ),
    ),
  );
}

/// Доступен ли встроенный браузер на этой системе.
bool get inAppLoginAvailable => Platform.isWindows || Platform.isMacOS;

/// Cookie, по которым видно, что сессия действительно сменилась.
///
/// Остальные (`VISITOR_INFO1_LIVE`, `SIDCC`, `NID` и подобные) меняются сами по
/// себе, к аккаунту не относятся и не должны выглядеть как новый вход.
const List<String> kSessionCookieNames = <String>[
  'SAPISID',
  '__Secure-1PAPISID',
  '__Secure-3PAPISID',
  'sp_dc',
];

/// Подпись сессии: значения только сессионных cookie.
///
/// Нужна, чтобы отличить «пользователь вошёл заново» от «в браузере уже лежал
/// вход, и страница вернулась на целевой домен сама». Без этого панель входа
/// закрывалась сразу после открытия: старые cookie удовлетворяли проверке, и
/// выбрать другой аккаунт было невозможно.
@visibleForTesting
String sessionCookieSignature(String cookies) {
  final List<String> pairs = <String>[];
  for (final String name in kSessionCookieNames) {
    final String? value = _cookieValue(cookies, name);
    if (value != null && value.isNotEmpty) pairs.add('$name=$value');
  }
  return pairs.join('; ');
}

/// Адреса, у которых нужно стереть cookie, чтобы выйти из аккаунта.
///
/// Google и YouTube выставляют cookie на родительский домен (`.google.com`,
/// `.youtube.com`), поэтому одного адреса входа мало: без родителя сессия
/// останется, и страница снова откроется уже вошедшей.
@visibleForTesting
List<String> cookieScopeUrls(String loginUrl, String cookieHost) {
  final Set<String> urls = <String>{loginUrl, cookieHost};
  for (final String host in <String>[
    Uri.parse(loginUrl).host,
    Uri.parse(cookieHost).host,
  ]) {
    final List<String> parts = host.split('.');
    // Берём последние два сегмента: `music.youtube.com` -> `youtube.com`,
    // `accounts.google.com` -> `google.com`. Для `localhost` остаётся как есть.
    if (parts.length > 2) {
      urls.add('https://${parts.sublist(parts.length - 2).join('.')}');
    }
  }
  return urls.toList(growable: false);
}

String? _cookieValue(String cookies, String name) {
  for (final String part in cookies.split(';')) {
    final int at = part.indexOf('=');
    if (at <= 0) continue;
    if (part.substring(0, at).trim() == name) {
      return part.substring(at + 1).trim();
    }
  }
  return null;
}

class _LoginPage extends StatefulWidget {
  const _LoginPage({
    required this.url,
    required this.cookieHost,
    required this.isDone,
  });

  final String url;
  final String cookieHost;
  final bool Function(String cookies) isDone;

  @override
  State<_LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<_LoginPage> {
  InAppWebViewController? _controller;

  bool _checking = false;

  /// Почему браузер не открылся: показываем текстом, а не пустым окном.
  String? _error;

  /// Подпись сессии на момент открытия панели.
  ///
  /// Пока cookie те же, вход не считается новым: иначе панель захлопывалась
  /// сразу, не давая ни сменить аккаунт, ни войти в другой.
  String _baseline = '';

  /// Уже показали подсказку «вы вошли этим же аккаунтом».
  bool _sameAccount = false;

  late final String _targetHost = Uri.parse(widget.cookieHost).host;

  @override
  void initState() {
    super.initState();
    unawaited(_rememberBaseline());
  }

  Future<void> _rememberBaseline() async {
    _baseline = sessionCookieSignature(await _cookies());
  }

  /// Cookie сервиса одной строкой — в том же виде, что ждёт `isDone`.
  Future<String> _cookies() async {
    final List<Cookie> cookies = await cookieManager().getCookies(
      url: WebUri(widget.cookieHost),
    );
    // Смешивать домены нельзя: имена (SID, SAPISID) дублируются, и YouTube
    // считает нас гостем.
    return cookies
        .where((Cookie c) => c.value.isNotEmpty)
        .map((Cookie c) => '${c.name}=${c.value}')
        .join('; ');
  }

  /// Проверяет cookie после загрузки: вход мог уже состояться.
  ///
  /// [force] — пользователь сам нажал «Готово»: принимаем то, что есть.
  /// Иначе закрываем панель только когда (1) страница вернулась на целевой
  /// домен и (2) сессия отличается от той, что была до открытия панели.
  Future<void> _checkCookies({bool force = false, WebUri? url}) async {
    if (_checking || !mounted) return;
    _checking = true;
    try {
      final String joined = await _cookies();
      if (!widget.isDone(joined)) return;
      if (!force && !_onTargetHost(url)) return;
      final String session = sessionCookieSignature(joined);
      if (!force && session.isNotEmpty && session == _baseline) {
        // Вход есть, но он от той же сессии, что и до открытия панели.
        if (!_sameAccount && mounted) {
          setState(() => _sameAccount = true);
        }
        return;
      }
      if (mounted) Navigator.of(context).pop(joined);
    } on Object {
      // Не получилось прочитать cookie — попробуем на следующей загрузке.
    } finally {
      _checking = false;
    }
  }

  bool _onTargetHost(WebUri? url) {
    if (url == null) return false;
    final String host = url.host;
    return host == _targetHost || host.endsWith('.$_targetHost');
  }

  /// Выход из текущего входа и повторное открытие страницы входа.
  ///
  /// Стираем cookie только тех доменов, которые относятся к этому входу:
  /// общая очистка выкинула бы и сессию другого сервиса (например, вход в
  /// Spotify при импорте плейлистов).
  Future<void> _switchAccount() async {
    setState(() {
      _sameAccount = false;
      _error = null;
    });
    try {
      for (final String url in cookieScopeUrls(widget.url, widget.cookieHost)) {
        final List<Cookie> cookies = await cookieManager().getCookies(
          url: WebUri(url),
        );
        for (final Cookie cookie in cookies) {
          final String? path = cookie.path;
          await cookieManager().deleteCookies(
            url: WebUri(url),
            domain: cookie.domain,
            path: path == null || path.isEmpty ? '/' : path,
          );
        }
      }
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _error = 'Не удалось выйти из аккаунта: $error');
      return;
    }
    // Подпись сброшена: следующий вход — заведомо новый.
    _baseline = '';
    await _controller?.loadUrl(
      urlRequest: URLRequest(url: WebUri(widget.url)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Вход'),
        actions: <Widget>[
          IconButton(
            tooltip: 'Сменить аккаунт',
            icon: const Icon(Icons.swap_horiz),
            onPressed: _switchAccount,
          ),
          TextButton(
            onPressed: () async {
              await _checkCookies(force: true);
            },
            child: const Text('Готово'),
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          // Ошибку загрузки показываем текстом: пустое окно ничего не
          // объясняет, а причина обычно в сети или в самом движке браузера.
          if (_error != null)
            Container(
              width: double.infinity,
              color: scheme.errorContainer,
              padding: const EdgeInsets.all(12),
              child: Text(
                _error!,
                style: TextStyle(color: scheme.onErrorContainer),
              ),
            ),
          if (_sameAccount)
            Container(
              width: double.infinity,
              color: scheme.secondaryContainer,
              padding: const EdgeInsets.all(12),
              child: Text(
                'Вы вошли этим же аккаунтом. Чтобы войти другим, нажмите '
                '«Сменить аккаунт» — браузер выйдет из текущего входа.',
                style: TextStyle(color: scheme.onSecondaryContainer),
              ),
            ),
          Expanded(
            child: InAppWebView(
              // Окружение WebView2, подготовленное при старте: с ним данные
              // браузера лежат в каталоге приложения, а не рядом с exe.
              webViewEnvironment: mopsWebViewEnvironment,
              initialUrlRequest: URLRequest(url: WebUri(widget.url)),
              onWebViewCreated: (InAppWebViewController controller) {
                _controller = controller;
              },
              onLoadStop: (InAppWebViewController controller, WebUri? url) {
                unawaited(_checkCookies(url: url));
              },
              // Вход в Google заканчивается переходом внутри страницы, без
              // полной перезагрузки: без этого обработчика панель ждала бы
              // загрузки, которой уже не будет.
              onUpdateVisitedHistory:
                  (InAppWebViewController controller, WebUri? url, bool? _) {
                unawaited(_checkCookies(url: url));
              },
              onReceivedError:
                  (InAppWebViewController controller, WebResourceRequest request,
                      WebResourceError error) {
                // Частичные ошибки (картинки, скрипты) окно не ломают —
                // показываем только сбой самой страницы.
                if (request.isForMainFrame != true) return;
                if (!mounted) return;
                setState(() {
                  _error = 'Страница входа не загрузилась: '
                      '${error.description}';
                });
              },
            ),
          ),
        ],
      ),
    );
  }
}
