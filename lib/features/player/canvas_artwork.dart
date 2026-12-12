import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/inapp_login.dart';
import '../../core/innertube/innertube_client.dart';
import '../../core/webview/webview_environment.dart';
import '../../data/local/app_settings.dart';
import '../../state/providers.dart';

/// Анимированная обложка играющего трека — Canvas.
///
/// Квадрат того же размера и с тем же скруглением, что у статичной обложки, но
/// внутри — зацикленное видео. Своих размеров виджет не задаёт: он занимает
/// место, которое дал вызывающий, и подменяет собой только картинку. Поэтому
/// кольцо прогресса, «гало» визуализатора и живая обложка остаются снаружи и
/// продолжают работать.
///
/// Почему встроенный браузер, а не видеоплеер: `media_kit` в этой сборке
/// собран без видео (`media_kit_libs_windows_audio`, и для видео нужен ANGLE).
/// Видео у нас показывает только WebView2 — им же открывается клип
/// (`clip_screen.dart`). Схема та же: локальная HTML-страница из asset
/// (`assets/canvas/canvas.html`) и обычный `<video muted autoplay loop>`.
///
/// Что видно, пока видео нет:
///  * канвас не нашёлся — возвращается [cover], как будто настройки нет;
///  * видео грузится — [cover] лежит поверх и закрывает окно браузера целиком,
///    а когда из страницы приходит «кадр есть», плавно уходит.
///
/// Обложка остаётся в дереве даже после появления видео: она держит на себе
/// клики и правый клик (меню трека) и точку перелёта Hero. Прозрачная
/// картинка ничего не стоит, зато поведение обложки не меняется.
class CanvasArtwork extends ConsumerStatefulWidget {
  const CanvasArtwork({
    required this.videoId,
    required this.title,
    required this.artist,
    required this.cover,
    required this.radius,
    required this.playing,
    super.key,
  });

  /// Идентификатор трека: отличает запросы провайдера и попадает в лог.
  /// Кэш сервиса ключуется парой «название|исполнитель» (см. `CanvasClipCache`).
  final String videoId;

  /// Название и исполнитель для поиска канваса на сервисе.
  final String title;
  final String artist;

  /// Статичная обложка: запасной вариант и подложка на время загрузки.
  final Widget cover;

  /// Скругление обложки: у канваса оно должно быть точно таким же.
  final BorderRadius radius;

  /// Играет ли трек: на паузе видео тоже стоит.
  final bool playing;

  @override
  ConsumerState<CanvasArtwork> createState() => _CanvasArtworkState();
}

class _CanvasArtworkState extends ConsumerState<CanvasArtwork> {
  /// Страница канваса в asset: один файл на все треки, адрес видео приходит
  /// из Dart (см. `mopsSetSource` в нём).
  static const String _pageAsset = 'assets/canvas/canvas.html';

  InAppWebViewController? _controller;

  /// Страница загрузилась — можно передавать ей адрес видео.
  bool _pageLoaded = false;

  /// Адрес, который уже стоит в `<video>`.
  String? _appliedUrl;

  /// Адрес, кадр которого уже пришёл: до этого обложка закрывает окно.
  String? _readyUrl;

  /// Канвас, который должен играть сейчас, — нужен при перезагрузке страницы.
  CanvasClip? _desiredClip;

  /// Передача адреса запланирована на конец кадра (см. [_syncClip]).
  bool _syncScheduled = false;

  @override
  Widget build(BuildContext context) {
    // На Linux встроенного браузера нет (WebKitGTK поднимается отдельно, см.
    // `inAppLoginAvailable`): там остаётся статичная обложка.
    if (!inAppLoginAvailable) return widget.cover;

    final bool enabled = ref.watch(
      settingsControllerProvider.select((AppSettings s) => s.canvasArtwork),
    );
    if (!enabled) return widget.cover;

    final CanvasClip? clip = ref
        .watch(
          canvasClipProvider(
            CanvasRequest(
              videoId: widget.videoId,
              title: widget.title,
              artist: widget.artist,
            ),
          ),
        )
        .value;

    // Канваса нет или он ещё ищется — на экране ровно то, что было бы без
    // настройки. Ошибки не показываем: отсутствие канваса — обычное дело.
    if (clip == null) return widget.cover;

    // Адрес мог смениться прямо в этом кадре: тогда обложка ещё закрывает
    // окно, пока страница не подтвердит новый кадр. `_readyUrl` сравнивается
    // с текущим адресом, поэтому старое «готово» само перестаёт действовать.
    _syncClip(clip);
    final bool ready = _readyUrl == clip.videoUrl;

    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        // Плеер: страница прозрачная, но обложка сверху всё равно скрывает
        // всё до первого кадра — ни белой вспышки, ни чёрного квадрата.
        // Скругляем только видео: у обложки своё скругление, и обрезать её
        // (и свечение живой обложки) снаружи нельзя.
        ClipRRect(borderRadius: widget.radius, child: _webView()),
        // Обложка поверх. Она же ловит клики и правый клик: у видео своих
        // органов управления нет, поэтому жесты должны остаться удобными.
        AnimatedOpacity(
          opacity: ready ? 0 : 1,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOut,
          child: widget.cover,
        ),
      ],
    );
  }

  @override
  void didUpdateWidget(covariant CanvasArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Нажали паузу — канвас замирает вместе с треком. Пока страницы нет,
    // адрес уедет вместе с первым вызовом `mopsSetSource`.
    if (oldWidget.playing != widget.playing) _applyPlaying();
  }

  /// Встроенный браузер с локальной страницей канваса.
  Widget _webView() {
    return InAppWebView(
      // Ключ постоянный: при смене трека WebView2 переиспользуется, а видео
      // меняется одним вызовом JS. Пересоздание браузера на каждый трек
      // стоило бы сотни миллисекунд и лишнюю память.
      key: const ValueKey<String>('canvas-webview'),
      // Своё окружение WebView2: иначе папка данных оказалась бы рядом с exe
      // (`Program Files`, куда писать нельзя), см. `webview_environment.dart`.
      webViewEnvironment: mopsWebViewEnvironment,
      initialFile: _pageAsset,
      initialSettings: InAppWebViewSettings(
        // Прозрачный фон страницы: пока кадр не пришёл, сквозь окно видна
        // обложка. Если платформа прозрачность проигнорирует, обложка всё
        // равно лежит сверху — визуально ничего не изменится.
        transparentBackground: true,
        javaScriptEnabled: true,
        // Автоплей без жеста: видео без звука браузер разрешает, но флаг
        // снимает и остальные ограничения.
        mediaPlaybackRequiresUserGesture: false,
        allowsInlineMediaPlayback: true,
        // Это картинка, а не страница: меню, зум и полосы прокрутки не нужны.
        disableContextMenu: true,
        supportZoom: false,
        verticalScrollBarEnabled: false,
        horizontalScrollBarEnabled: false,
        disableHorizontalScroll: true,
      ),
      onWebViewCreated: (InAppWebViewController controller) {
        _controller = controller;
        // Страница только создаётся: адрес передадим после `onLoadStop`.
        _appliedUrl = null;
      },
      onLoadStop: (InAppWebViewController controller, WebUri? url) {
        _pageLoaded = true;
        // Страница перезагрузилась (например, после сбоя) — адрес в ней
        // потерян, передаём заново.
        _appliedUrl = null;
        // Скругление дублируем в CSS: обрезка текстуры платформенного вида в
        // Flutter срабатывает не на всех сборках, а CSS — всегда.
        _evaluate('window.mopsSetRadius(${widget.radius.topLeft.x});');
        final CanvasClip? clip = _desiredClip;
        if (clip != null) _syncClip(clip);
      },
      onTitleChanged: (InAppWebViewController controller, String? title) {
        _onPageState(title);
      },
    );
  }

  /// Передаёт адрес видео, но не чаще одного раза за кадр.
  ///
  /// Вызывается из [build]: `evaluateJavascript` — асинхронная операция, а
  /// менять состояние (и дёргать браузер) прямо в сборке нельзя.
  void _syncClip(CanvasClip clip) {
    _desiredClip = clip;
    final String url = clip.videoUrl;
    if (!_pageLoaded || _syncScheduled || _appliedUrl == url) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((Duration _) {
      _syncScheduled = false;
      if (!mounted || _appliedUrl == url) return;
      _appliedUrl = url;
      final String? remote = clip.remoteVideoUrl;
      _evaluate(
        'window.mopsSetSource(${jsonEncode(url)}, '
        '${widget.playing ? 'true' : 'false'}, '
        '${remote == null ? 'null' : jsonEncode(remote)});',
      );
    });
  }

  void _applyPlaying() {
    if (!_pageLoaded || _appliedUrl == null) return;
    _evaluate('window.mopsSetPlaying(${widget.playing ? 'true' : 'false'});');
  }

  /// Вызов JS без ожидания результата и без ошибок на экране.
  ///
  /// Если браузер ещё не готов, адрес передастся при следующей сборке: для
  /// этого `_appliedUrl` сбрасывается только вместе со страницей.
  void _evaluate(String source) {
    final InAppWebViewController? controller = _controller;
    if (controller == null) {
      _appliedUrl = null;
      return;
    }
    controller.evaluateJavascript(source: source).catchError((Object _) {
      // Поздний вызов после закрытия окна — обычное дело, показывать нечего.
      return null;
    });
  }

  /// Состояние страницы канваса (см. `report()` в `canvas.html`).
  void _onPageState(String? title) {
    if (title == null) return;
    final String? url = _appliedUrl;
    if (url == null) return;

    switch (title) {
      // Кадр декодирован — можно открывать видео. `playing` приходит следом,
      // но ждать его не нужно: на паузе трека кадра тоже достаточно.
      case 'mops-canvas-frame':
      case 'mops-canvas-playing':
        if (_readyUrl != url && mounted) {
          setState(() => _readyUrl = url);
        }
      // Забуферизация: последний кадр остаётся на экране, обложку не
      // возвращаем — иначе видео мигало бы на каждом провале сети.
      case 'mops-canvas-error':
      case 'mops-canvas-blocked':
        // Автоплей запрещён или видео не открылось: показываем обложку.
        if (_readyUrl != null && mounted) {
          setState(() => _readyUrl = null);
        }
    }
  }
}
