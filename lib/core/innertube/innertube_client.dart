import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:http/http.dart' as http;

import '../auth/sapisid_hash.dart';

/// Публичный ключ веб-клиента YouTube Music.
///
/// Он присутствует в HTML главной страницы, но его извлечение может не
/// сработать — например, если страница отдалась не полностью. Ключ не
/// секретный: его использует и `ytmusicapi`, и другие неофициальные клиенты.
const String kPublicInnerTubeKey = 'AIzaSyC9XL3ZjWddXya6X74dJoCTL-WEYFDNX30';

/// Источник заголовков авторизации для InnerTube.
abstract class AuthProvider {
  /// Заголовки, которые добавляются к каждому запросу (или пустая карта).
  Map<String, String> get headers;
}

/// Анонимный доступ — без входа в аккаунт.
class AnonymousAuth implements AuthProvider {
  const AnonymousAuth();

  @override
  Map<String, String> get headers => const <String, String>{};
}

/// Авторизация по OAuth access token (`Authorization: Bearer ...`).
class BearerAuth implements AuthProvider {
  BearerAuth(this.token);

  String token;

  @override
  Map<String, String> get headers => <String, String>{'Authorization': 'Bearer $token'};
}

/// Авторизация по cookie браузера (`SAPISIDHASH`).
class CookieAuth implements AuthProvider {
  CookieAuth(
    this.cookieString, {
    this.origin = SapisidHash.defaultOrigin,
  }) : _sapisid = SapisidHash.extractSapisid(cookieString);

  final String cookieString;
  final String origin;
  final String? _sapisid;

  /// Достаточно ли cookie для подписи (есть ли `SAPISID`).
  bool get isUsable => _sapisid != null && _sapisid.isNotEmpty;

  @override
  Map<String, String> get headers {
    final Map<String, String> result = <String, String>{'Cookie': cookieString};
    // Локальная переменная нужна для promotion: поле-геттер Dart не уточняет.
    final String? sapisid = _sapisid;
    if (sapisid != null && sapisid.isNotEmpty) {
      result['Authorization'] = SapisidHash.build(sapisid, origin: origin);
    }
    return result;
  }
}

/// Конфигурация InnerTube, вытащенная из HTML главной страницы.
class InnerTubeConfig {
  const InnerTubeConfig({
    required this.apiKey,
    required this.apiVersion,
    required this.clientName,
    required this.clientVersion,
    required this.visitorData,
    required this.gl,
    required this.hl,
    this.sts = '',
  });

  final String apiKey;
  final String apiVersion;
  final String clientName;
  final String clientVersion;
  final String visitorData;
  final String gl;
  final String hl;

  /// Метка времени подписи (`STS`) со страницы YouTube Music.
  ///
  /// Веб-клиенту она обязательна: без неё `player` отвечает «видео недоступно».
  final String sts;

  InnerTubeConfig copyWith({String? gl, String? hl}) => InnerTubeConfig(
        apiKey: apiKey,
        apiVersion: apiVersion,
        clientName: clientName,
        clientVersion: clientVersion,
        visitorData: visitorData,
        gl: gl ?? this.gl,
        hl: hl ?? this.hl,
        sts: sts,
      );
}

/// Клиент InnerTube (внутренний API YouTube Music).
///
/// Отвечает за:
///  * получение и кэширование конфигурации (`key`, `clientVersion`, `visitorData`);
///  * подстановку заголовков авторизации;
///  * POST-запросы к `music.youtube.com/youtubei/v1/<endpoint>`.
class InnerTubeClient {
  InnerTubeClient({
    http.Client? httpClient,
    this.auth = const AnonymousAuth(),
    this.locale = 'ru',
    this.region = 'RU',
  }) : _http = httpClient ?? http.Client();

  /// Основной адрес InnerTube — тот же, что у веб-клиента YouTube Music.
  static const String _primaryOrigin = 'https://music.youtube.com';

  /// Запасной адрес того же API.
  ///
  /// У YouTube один и тот же InnerTube отвечает на трёх хостах. Если провайдер
  /// ломает разрешение имени `music.youtube.com` (у владельца так и случилось:
  /// UDP-DNS отдаёт NXDOMAIN, а DoH разрешает), приложение перестаёт работать
  /// целиком, хотя `youtubei.googleapis.com` открывается. Поэтому при сетевой
  /// ошибке до основного хоста переключаемся на запасной до конца сеанса.
  static const String _fallbackOrigin = 'https://youtubei.googleapis.com';

  /// Адрес, который отвечает в этом сеансе.
  String _origin = _primaryOrigin;

  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:88.0) Gecko/20100101 Firefox/88.0';

  final http.Client _http;
  final String locale;
  final String region;

  /// Cookie, полученные от YouTube (VISITOR_INFO1_LIVE, SOCS и прочие).
  ///
  /// Реальный веб-клиент их присылает, и YouTube отвечает более полной
  /// разметкой. Без них, например, результаты поиска приходят «компактными»,
  /// без имени исполнителя.
  final Map<String, String> _cookies = <String, String>{};

  String get _cookieHeader {
    if (_cookies.isEmpty) return 'SOCS=CAI';
    return _cookies.entries
        .map((MapEntry<String, String> e) => '${e.key}=${e.value}')
        .join('; ');
  }

  /// Запоминает cookie из ответа.
  ///
  /// Несколько значений приходят одной строкой, разделённой запятыми,
  /// но `Expires` тоже содержит запятую — поэтому делим только перед
  /// началом следующей пары «имя=значение».
  void _captureCookies(http.BaseResponse response) {
    final String? raw = response.headers['set-cookie'];
    if (raw == null || raw.isEmpty) return;

    for (final String part
        in raw.split(RegExp(r',\s*(?=[A-Za-z0-9_\-]+=)'))) {
      final String pair = part.split(';').first.trim();
      final int eq = pair.indexOf('=');
      if (eq <= 0) continue;
      final String name = pair.substring(0, eq).trim();
      final String value = pair.substring(eq + 1).trim();
      if (name.isEmpty) continue;
      _cookies[name] = value;
    }
  }

  /// Текущая стратегия авторизации.
  AuthProvider auth;

  InnerTubeConfig? _config;

  /// Хост канвасов, который уже ответил в этой сессии, — его пробуем первым.
  String? _canvasServiceOrigin;

  /// Меняет стратегию авторизации (вход/выход) без пересоздания клиента.
  void setAuth(AuthProvider value) => auth = value;

  /// Есть ли сейчас авторизация (не гостевая).
  bool get hasAuth => auth is! AnonymousAuth;

  InnerTubeConfig? get config => _config;

  /// Адрес, который сейчас отвечает: основной или запасной.
  String get origin => _origin;

  /// Сетевая ошибка, после которой имеет смысл пробовать запасной хост.
  ///
  /// Ровно та, что бывает, когда имя не разрешается или соединение не
  /// устанавливается: `package:http` заворачивает `SocketException` в свой
  /// `ClientException`. HTTP-ответ сервера сюда не попадает — это уже ответ.
  static bool _isNetworkFailure(Object error) =>
      error is http.ClientException || error is TimeoutException;

  /// Загружает конфигурацию, если она ещё не загружена.
  Future<InnerTubeConfig> bootstrap({bool force = false}) async {
    if (_config != null && !force) return _config!;

    http.Response res;
    try {
      res = await _http.get(
        Uri.parse('$_origin/'),
        headers: <String, String>{
          'User-Agent': _userAgent,
          'Accept':
              'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
          'Accept-Language': '$locale,en;q=0.9',
          'Cookie': _cookieHeader,
        },
      ).timeout(const Duration(seconds: 20));
    } on Object catch (error) {
      if (_origin != _primaryOrigin || !_isNetworkFailure(error)) rethrow;
      // Основной хост недоступен — чаще всего имя не разрешается (у провайдера
      // UDP-DNS отдаёт NXDOMAIN, хотя DoH разрешает). У того же InnerTube есть
      // запасной адрес; на нём страницы с ключом нет, поэтому берём публичный
      // ключ веб-клиента. Работаем так до конца сеанса.
      _origin = _fallbackOrigin;
      debugPrint(
        '[Сеть] $_primaryOrigin недоступен ($error) — перехожу на '
        '$_fallbackOrigin',
      );
      _config = InnerTubeConfig(
        apiKey: kPublicInnerTubeKey,
        apiVersion: 'v1',
        clientName: 'WEB_REMIX',
        clientVersion: '1.20240101.01.00',
        visitorData: '',
        gl: region,
        hl: locale,
        sts: '',
      );
      return _config!;
    }
    _captureCookies(res);

    if (res.statusCode != 200) {
      throw InnerTubeException(
        'Не удалось загрузить конфигурацию YouTube Music '
        '(HTTP ${res.statusCode}). Возможно, регион недоступен без VPN.',
      );
    }

    final String html = res.body;
    if (html.contains('not optimized for your browser')) {
      throw InnerTubeException(
        'YouTube отклонил запрос браузера. Попробуйте позже или смените регион.',
      );
    }

    final String apiKey = _grab(html, r'"INNERTUBE_API_KEY":"(.*?)"');
    final String apiVersion =
        _grab(html, r'"INNERTUBE_API_VERSION":"(.*?)"', fallback: 'v1');
    String clientName =
        _grab(html, r'"INNERTUBE_CONTEXT_CLIENT_NAME":\s*"?(.*?)"?[,}]');
    // На странице YouTube Music здесь число (67) — это идентификатор клиента,
    // а не имя. С числом в `clientName` YouTube не узнаёт клиента и отвечает
    // как гостю: вход и библиотека не работают. Подставляем настоящее имя.
    if (clientName.isEmpty || int.tryParse(clientName) != null) {
      clientName = 'WEB_REMIX';
    }
    final String clientVersion =
        _grab(html, r'"INNERTUBE_CLIENT_VERSION":"(.*?)"');
    final String visitorData = _grab(html, r'"VISITOR_DATA":"(.*?)"');
    final String sts = _grab(html, r'"STS":\s*(\d+)');

    if (apiKey.isEmpty) {
      // Публичный ключ веб-клиента YouTube Music, он не является секретом:
      // без него не обходится ни один неофициальный клиент.
      _config = InnerTubeConfig(
        apiKey: kPublicInnerTubeKey,
        apiVersion: 'v1',
        clientName: 'WEB_REMIX',
        clientVersion: '1.20240101.01.00',
        visitorData: visitorData,
        gl: region,
        hl: locale,
        sts: sts,
      );
      return _config!;
    }

    _config = InnerTubeConfig(
      apiKey: apiKey,
      apiVersion: apiVersion.isEmpty ? 'v1' : apiVersion,
      clientName: clientName.isEmpty ? 'WEB_REMIX' : clientName,
      clientVersion: clientVersion.isEmpty ? '1.20240101.01.00' : clientVersion,
      visitorData: visitorData,
      sts: sts,
      gl: region,
      hl: locale,
    );
    return _config!;
  }

  /// Полный POST к InnerTube-эндпоинту.
  Future<Map<String, dynamic>> post(
    String endpoint, {
    Map<String, dynamic> body = const <String, dynamic>{},
    Map<String, String> query = const <String, String>{},
    bool authenticated = false,
    Map<String, String> extraHeaders = const <String, String>{},
  }) async {
    final InnerTubeConfig cfg = await bootstrap();

    final Uri uri = Uri.parse('$_origin/youtubei/${cfg.apiVersion}/$endpoint')
        .replace(
      queryParameters: <String, String>{
        ...query,
        // `alt=json` добавлять нельзя: с ним YouTube отвечает как гостю и
        // игнорирует авторизацию (проверено — с ним `logged_in: 0`, без него
        // приходят данные аккаунта).
        'key': cfg.apiKey,
        'prettyPrint': 'false',
      },
    );

    final Map<String, String> built = <String, String>{
      ..._baseHeaders(cfg),
      'Content-Type': 'application/json',
    };

    // Дополнительные заголовки вызывающего перекрывают стандартные: так можно
    // подставить профиль другого клиента YouTube.
    final Map<String, String> headers = <String, String>{...built, ...extraHeaders};

    if (authenticated) {
      headers.addAll(auth.headers);
    }

    final Map<String, dynamic> payload = <String, dynamic>{
      'context': _context(cfg),
      ...body,
    };

    http.Response res;
    try {
      res = await _http
          .post(uri, headers: headers, body: jsonEncode(payload))
          .timeout(const Duration(seconds: 30));
    } on Object catch (error) {
      if (_origin != _primaryOrigin || !_isNetworkFailure(error)) rethrow;
      // Тот же InnerTube, только на запасном хосте (см. `_fallbackOrigin`).
      _origin = _fallbackOrigin;
      debugPrint(
        '[Сеть] $_primaryOrigin недоступен ($error) — повторяю на $_fallbackOrigin',
      );
      final Uri retryUri =
          uri.replace(host: Uri.parse(_fallbackOrigin).host);
      res = await _http
          .post(retryUri, headers: headers, body: jsonEncode(payload))
          .timeout(const Duration(seconds: 30));
    }

    _captureCookies(res);

    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw InnerTubeException(
        'InnerTube $endpoint вернул HTTP ${res.statusCode}',
        statusCode: res.statusCode,
        body: res.body,
      );
    }

    final dynamic decoded = jsonDecode(utf8.decode(res.bodyBytes));
    if (decoded is Map<String, dynamic>) return decoded;
    throw InnerTubeException('Неожиданный ответ InnerTube для $endpoint');
  }

  /// Удобные обёртки над частыми эндпоинтами.
  Future<Map<String, dynamic>> browse(
    String browseId, {
    Map<String, dynamic> extra = const <String, dynamic>{},
    String? continuation,
    bool authenticated = false,
  }) {
    return post(
      'browse',
      body: <String, dynamic>{
        if (continuation != null)
          'continuation': continuation
        else
          'browseId': browseId,
        ...extra,
      },
      authenticated: authenticated,
    );
  }
  Future<Map<String, dynamic>> search(
    String query, {
    String? params,
    bool authenticated = false,
  }) {
    return post(
      'search',
      body: <String, dynamic>{'query': query, 'params': params},
      authenticated: authenticated,
    );
  }

  Future<Map<String, dynamic>> next(
    String videoId, {
    String? playlistId,
    bool authenticated = true,
  }) {
    return post(
      'next',
      body: <String, dynamic>{
        'videoId': videoId,
        'playlistId': ?playlistId,
        'isAudioOnly': true,
      },
      authenticated: authenticated,
    );
  }

  /// Канвас трека — короткое зацикленное видео вместо обложки.
  ///
  /// Почему запрос идёт не в InnerTube: канваса там нет. У ArchiveTune
  /// (`CanvasArtworkRepository` → `ArchiveTuneCanvas`) адрес берётся из
  /// отдельного сервиса по паре «песня + исполнитель», а `player`/`next`
  /// YouTube Music такого поля не отдают. Повторяем ровно этот запрос — и тем
  /// же HTTP-клиентом, что и остальные вызовы: он уже представляется браузером
  /// и держит общий пул соединений.
  ///
  /// `null` — нормальный ответ: канваса у трека нет либо сервис недоступен.
  Future<CanvasClip?> canvasClip({
    required String title,
    required String artist,
    String? storefront,
    bool forceRefresh = false,
  }) async {
    final ({CanvasClip? clip, bool reachable}) lookup = await canvasClipLookup(
      title: title,
      artist: artist,
      storefront: storefront,
      forceRefresh: forceRefresh,
    );
    return lookup.clip;
  }

  /// Канвас вместе с признаком «сервис вообще ответил».
  ///
  /// Нужен панели настройки: «клипа нет» и «сервис недоступен» — разные
  /// сообщения, а [canvasClip] намеренно скрывает разницу от экрана плеера.
  ///
  /// Зеркала перебираются по порядку, а первый ответивший хост запоминается на
  /// сессию, чтобы не ждать мёртвый сервис на каждом треке.
  Future<({CanvasClip? clip, bool reachable})> canvasClipLookup({
    required String title,
    required String artist,
    String? storefront,
    bool forceRefresh = false,
  }) async {
    // Пустые имена сервис всё равно отвергнет — не тратим на них запрос.
    if (title.trim().isEmpty || artist.trim().isEmpty) {
      return (clip: null, reachable: false);
    }

    final String? preferred = _canvasServiceOrigin;
    final List<String> hosts = <String>[
      ?preferred,
      for (final String host in kCanvasArtworkServices)
        if (host != preferred) host,
    ];

    for (final String host in hosts) {
      final Uri uri = Uri.parse(host).replace(
        queryParameters: <String, String>{
          's': title.trim(),
          'a': artist.trim(),
          if (storefront != null && storefront.trim().isNotEmpty)
            'storefront': storefront.trim().toLowerCase(),
        },
      );

      try {
        final http.Response res = await _http
            .get(
              uri,
              headers: <String, String>{
                'User-Agent': _userAgent,
                'Accept': 'application/json',
                if (forceRefresh) 'Cache-Control': 'no-cache',
              },
            )
            .timeout(const Duration(seconds: 18));
        // 5xx — хост сломан (у зеркала бывает 525), пробуем следующий. 4xx
        // значит, что сервис жив, но клипа не знает.
        if (res.statusCode >= 500) continue;
        _canvasServiceOrigin = host;
        if (res.statusCode != 200) {
          return (clip: null, reachable: true);
        }
        return (
          clip: canvasClipFromJson(jsonDecode(utf8.decode(res.bodyBytes))),
          reachable: true,
        );
      } on Object {
        // Сеть, таймаут, битый JSON — пробуем следующее зеркало.
        continue;
      }
    }

    return (clip: null, reachable: false);
  }

  /// Мутации (лайк, подписка, плейлисты) — всегда требуют входа.
  Future<Map<String, dynamic>> mutate(
    String endpoint,
    Map<String, dynamic> body,
  ) {
    return post(endpoint, body: body, authenticated: true);
  }

  /// Ресайзбл-загрузка файла (протокол Google `resumable`).
  ///
  /// Загрузка идёт мимо `/youtubei`: [path] — путь на том же хосте, например
  /// `/playlist_image_upload/playlist_custom_thumbnail`. Первый запрос
  /// (`start`) объявляет размер и тип файла и получает в заголовке
  /// `X-Goog-Upload-URL` адрес для байтов; второй (`upload, finalize`)
  /// отправляет их целиком с нулевого смещения. Возвращает разобранный JSON
  /// второго ответа — у обложки плейлиста там лежит `encryptedBlobId`.
  ///
  /// [metadata] — тело первого запроса. Для картинки веб-клиент отправляет
  /// пустое тело (размер и тип уходят заголовками), поэтому по умолчанию
  /// `null`; JSON нужен другим видам загрузки.
  Future<Map<String, dynamic>> uploadResumable(
    String path, {
    required Uint8List bytes,
    required String contentType,
    Map<String, String> query = const <String, String>{},
    Map<String, dynamic>? metadata,
    bool authenticated = true,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final InnerTubeConfig cfg = await bootstrap();

    Uri startUri = Uri.parse('$_origin$path');
    if (query.isNotEmpty) {
      startUri = startUri.replace(
        queryParameters: <String, String>{
          ...startUri.queryParameters,
          ...query,
        },
      );
    }

    final Map<String, String> startHeaders = <String, String>{
      ..._baseHeaders(cfg),
      // `origin` проверяется сервером так же, как у обычных запросов;
      // `X-Origin` уже лежит в базовых заголовках.
      'Origin': _origin,
      'Content-Type':
          metadata == null ? 'text/plain; charset=utf-8' : 'application/json',
      'X-Goog-Upload-Protocol': 'resumable',
      'X-Goog-Upload-Command': 'start',
      'X-Goog-Upload-Header-Content-Length': '${bytes.length}',
      'X-Goog-Upload-Header-Content-Type': contentType,
    };
    if (authenticated) startHeaders.addAll(auth.headers);

    final http.Response start = await _http
        .post(
          startUri,
          headers: startHeaders,
          body: metadata == null ? null : utf8.encode(jsonEncode(metadata)),
        )
        .timeout(timeout);
    _captureCookies(start);

    if (start.statusCode < 200 || start.statusCode >= 300) {
      throw InnerTubeException(
        'YouTube не начал загрузку файла (HTTP ${start.statusCode})',
        statusCode: start.statusCode,
        body: start.body,
      );
    }

    final String? uploadUrl = _header(start, 'x-goog-upload-url');
    if (uploadUrl == null || uploadUrl.isEmpty) {
      throw InnerTubeException(
        'YouTube не вернул адрес загрузки (X-Goog-Upload-URL).',
        statusCode: start.statusCode,
        body: start.body,
      );
    }

    final Uri uploadUri = Uri.parse(uploadUrl);
    // Сюда уедут cookie и подпись, поэтому адрес не должен уводить их на
    // чужой хост: ожидаем только https и домен YouTube.
    if (uploadUri.scheme != 'https' ||
        !(uploadUri.host == 'youtube.com' ||
            uploadUri.host.endsWith('.youtube.com'))) {
      throw InnerTubeException(
        'YouTube вернул неожиданный адрес загрузки: $uploadUrl',
      );
    }

    final Map<String, String> uploadHeaders = <String, String>{
      ..._baseHeaders(cfg),
      'Origin': _origin,
      // Тип картинки уже объявлен в заголовке первого запроса; сам запрос
      // с байтами веб-клиент помечает текстовым типом (так же делает
      // ytmusicapi — с `image/*` сервер отвечает ошибкой).
      'Content-Type': 'text/html; charset=UTF-8',
      'X-Goog-Upload-Command': 'upload, finalize',
      'X-Goog-Upload-Offset': '0',
    };
    if (authenticated) uploadHeaders.addAll(auth.headers);

    final http.Response res = await _http
        .post(uploadUri, headers: uploadHeaders, body: bytes)
        .timeout(timeout);
    _captureCookies(res);

    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw InnerTubeException(
        'YouTube отклонил загрузку файла (HTTP ${res.statusCode})',
        statusCode: res.statusCode,
        body: res.body,
      );
    }

    final dynamic decoded = jsonDecode(utf8.decode(res.bodyBytes));
    if (decoded is Map<String, dynamic>) return decoded;
    throw InnerTubeException('Неожиданный ответ загрузки файла.');
  }

  /// Заголовки, общие для всех запросов к music.youtube.com.
  Map<String, String> _baseHeaders(InnerTubeConfig cfg) => <String, String>{
        'User-Agent': _userAgent,
        'Accept': '*/*',
        'Accept-Language': '$locale,en;q=0.9',
        'X-Origin': _origin,
        'X-Goog-Visitor-Id': cfg.visitorData,
        'X-YouTube-Client-Name': cfg.clientName,
        'X-YouTube-Client-Version': cfg.clientVersion,
        'X-YouTube-Utc-Offset':
            (-DateTime.now().timeZoneOffset.inMinutes).toString(),
        'Cookie': _cookieHeader,
      };

  /// Значение заголовка без учёта регистра.
  ///
  /// `package:http` обычно отдаёт имена в нижнем регистре, но полагаться на
  /// это в протоколе загрузки не стоит: заголовок `X-Goog-Upload-URL`
  /// приходит от другого обработчика YouTube.
  static String? _header(http.BaseResponse response, String name) {
    final String lower = name.toLowerCase();
    for (final MapEntry<String, String> entry in response.headers.entries) {
      if (entry.key.toLowerCase() == lower) return entry.value;
    }
    return null;
  }

  Map<String, dynamic> _context(InnerTubeConfig cfg) => <String, dynamic>{
        'capabilities': <String, dynamic>{},
        'client': <String, dynamic>{
          'clientName': cfg.clientName,
          'clientVersion': cfg.clientVersion,
          'gl': cfg.gl,
          'hl': cfg.hl,
          'visitorData': cfg.visitorData,
          'utcOffsetMinutes': -DateTime.now().timeZoneOffset.inMinutes,
          'musicAppInfo': <String, dynamic>{
            'musicActivityMasterSwitch':
                'MUSIC_ACTIVITY_MASTER_SWITCH_INDETERMINATE',
            'musicLocationMasterSwitch':
                'MUSIC_LOCATION_MASTER_SWITCH_INDETERMINATE',
            'pwaInstallabilityStatus': 'PWA_INSTALLABILITY_STATUS_UNKNOWN',
          },
        },
        'user': <String, dynamic>{'enableSafetyMode': false},
        'request': <String, dynamic>{
          'internalExperimentFlags': <Map<String, String>>[
            <String, String>{
              'key': 'force_music_enable_outertube_tastebuilder_browse',
              'value': 'true',
            },
            <String, String>{
              'key': 'force_music_enable_outertube_playlist_detail_browse',
              'value': 'true',
            },
            <String, String>{
              'key': 'force_music_enable_outertube_search_suggestions',
              'value': 'true',
            },
          ],
          'sessionIndex': <String, dynamic>{},
        },
      };

  static String _grab(String html, String pattern, {String fallback = ''}) {
    final RegExpMatch? m = RegExp(pattern, dotAll: true).firstMatch(html);
    if (m == null) return fallback;
    final String? value = m.groupCount >= 1 ? m.group(1) : null;
    return (value == null || value.isEmpty) ? fallback : value;
  }

  void dispose() => _http.close();
}

/// Ошибка обращения к InnerTube.
class InnerTubeException implements Exception {
  InnerTubeException(this.message, {this.statusCode, this.body});

  final String message;
  final int? statusCode;
  final String? body;

  bool get isUnauthorized => statusCode == 401 || statusCode == 403;

  @override
  String toString() => message;
}

// ---------------------------------------------------------------------------
// Canvas — анимированная обложка трека
// ---------------------------------------------------------------------------

/// Сервис канвасов (artwork API BetterLyrics).
///
/// Тот же адрес, что у ArchiveTune (`ArchiveTuneCanvas.BASE_URL`). Запрос —
/// обычный GET с парой `s` (песня) и `a` (исполнитель); ответ — JSON с
/// адресами видео канваса.
const String kCanvasArtworkService = 'https://artwork.boidu.dev/';

/// Зеркала сервиса канвасов в порядке предпочтения.
///
/// `boidu.dev` бывает недоступен (connection reset), а прямой адрес
/// BetterLyrics отвечает и отдаёт тот же формат. Первый ответивший хост
/// запоминается на сессию (см. [InnerTubeClient.canvasClipLookup]).
const List<String> kCanvasArtworkServices = <String>[
  kCanvasArtworkService,
  'https://artwork.betterlyrics.org/',
];

/// Канвас трека: зацикленное видео, которым заменяется обложка.
class CanvasClip {
  const CanvasClip({
    required this.videoUrl,
    this.remoteVideoUrl,
    this.song,
    this.artist,
  });

  /// Что играть: обычно скачанный файл (`file:`), если его уже успели
  /// сохранить, иначе сетевой адрес.
  final String videoUrl;

  /// Сетевой адрес клипа, если [videoUrl] — локальный файл.
  ///
  /// Нужен запасом: WebView2 может отказаться открывать файл (`file:` из
  /// `file:`-страницы), и тогда страница сама переключается на этот адрес.
  final String? remoteVideoUrl;

  /// Название и исполнитель из ответа сервиса — по ним проверяем, что
  /// канвас принадлежит запрошенному треку, а не похожему.
  final String? song;
  final String? artist;
}

/// Разбирает ответ сервиса канвасов.
///
/// Поля повторяют модель ArchiveTune (`CanvasArtwork`): `animated` — готовое
/// видео канваса, `videoUrl` — оно же в старом ответе, `*Vertical` — книжный
/// вариант. Берём первый пригодный: вертикальный канвас в квадратную обложку
/// вписывается хуже обычного.
CanvasClip? canvasClipFromJson(Object? decoded) {
  final Map<String, dynamic>? json = _canvasObject(decoded);
  if (json == null) return null;

  final String? url = _canvasVideoUrl(json['animated']) ??
      _canvasVideoUrl(json['videoUrl']) ??
      _canvasVideoUrl(json['animatedVertical']) ??
      _canvasVideoUrl(json['videoUrlVertical']);
  if (url == null) return null;

  return CanvasClip(
    videoUrl: url,
    song: _canvasText(json['name']),
    artist: _canvasText(json['artist']),
  );
}

/// Достаёт объект канваса из ответа.
///
/// Сервис отвечает самим объектом, но если однажды завернёт его в конверт
/// (`data`, `canvas`, `artwork`, `result`), разбор не должен ломаться.
Map<String, dynamic>? _canvasObject(Object? decoded) {
  if (decoded is! Map) return null;
  for (final String key in <String>['data', 'canvas', 'artwork', 'result']) {
    final Object? nested = decoded[key];
    if (nested is Map) return Map<String, dynamic>.from(nested);
  }
  return Map<String, dynamic>.from(decoded);
}

/// Пригоден ли адрес для `<video>`.
///
/// HLS (`*.m3u8`) отбрасываем: WebView2 не умеет его нативно, а терять
/// канвас целиком из-за формата дешевле, чем показывать чёрный квадрат.
String? _canvasVideoUrl(Object? raw) {
  if (raw is! String) return null;
  final String value = raw.trim();
  if (value.isEmpty) return null;
  final Uri? uri = Uri.tryParse(value);
  if (uri == null || !uri.hasAuthority || uri.host.isEmpty) return null;
  if (uri.scheme != 'https' && uri.scheme != 'http') return null;
  if (uri.path.toLowerCase().contains('.m3u8')) return null;
  return uri.toString();
}

String? _canvasText(Object? raw) {
  if (raw is! String) return null;
  final String value = raw.trim();
  return value.isEmpty ? null : value;
}

/// Название песни для запроса канваса — как `normalizeCanvasSongTitle` у
/// ArchiveTune.
///
/// YouTube Music подписывает треки «(Official Video)», «[Remastered]» и
/// подобным, а сервис канвасов ищет по чистому названию. Убираем хвосты,
/// которые к названию песни не относятся, но название в скобках оставляем:
/// «(Don't Fear) The Reaper» — это часть имени, а не пометка.
String canvasSongTitle(String raw) {
  String value = raw
      // Квадратные скобки — всегда пометки: «[Remastered 2011]».
      .replaceAll(RegExp(r'\s*\[[^\]]*]'), '');
  // Круглые скобки убираем, только если внутри квалификатор.
  value = value.replaceAllMapped(_canvasBracket, (Match match) {
    final String inner = match.group(1)?.trim() ?? '';
    return _canvasIsQualifier(inner) ? '' : match.group(0)!;
  });
  // Хвост через дефис: «Song - Official Video», «Song - 2011 Remastered».
  final RegExpMatch? dash =
      RegExp(r'\s[-–—]\s[^-–—]*$').firstMatch(value);
  if (dash != null) {
    final String tail = dash.group(0)!.replaceFirst(RegExp(r'^\s[-–—]\s'), '');
    if (_canvasIsQualifier(tail)) value = value.substring(0, dash.start);
  }
  value = value.replaceAll(RegExp(r'\s+'), ' ').trim();
  value = value.replaceAll(RegExp(r'^[-\s]+|[-\s]+$'), '');
  return value.isEmpty ? raw.trim() : value;
}

/// Пометка ли это, а не часть названия: «Official Video», «feat. X»,
/// «Remastered 2011».
///
/// Смотрим на первое осмысленное слово: год перед пометкой («2011
/// Remastered») её не скрывает, а «(Live)» намеренно не считаем пометкой —
/// концертная запись и студийная песня — разные треки, и канвас от студийной
/// версии к концертной не подходит.
bool _canvasIsQualifier(String inner) {
  final List<String> words = inner
      .toLowerCase()
      .split(RegExp(r'[^a-zа-яё0-9.]+'))
      .where((String word) => word.isNotEmpty)
      .toList();
  final int first = words.indexWhere(
    (String word) => !RegExp(r'^\d+$').hasMatch(word),
  );
  if (first < 0) return false;
  return _canvasQualifiers.contains(words[first]);
}

/// Первые слова скобочных пометок, которые к названию не относятся.
const Set<String> _canvasQualifiers = <String>{
  'feat',
  'feat.',
  'ft',
  'ft.',
  'featuring',
  'with',
  'official',
  'music',
  'video',
  'mv',
  'audio',
  'lyric',
  'lyrics',
  'visualizer',
  'visualiser',
  'remaster',
  'remastered',
  'version',
  'edit',
  'mix',
  'remix',
  'mono',
  'stereo',
  'deluxe',
  'bonus',
  'anniversary',
  'explicit',
  'ost',
  'soundtrack',
};

/// Исполнитель для запроса канваса — только первый, как у ArchiveTune.
///
/// Сервис ищет по одному исполнителю; «A, B & C» и «A feat. B» дают промах.
String canvasArtistName(String raw) {
  final String value = raw.split(_canvasArtistSeparator).first.trim();
  return value.isEmpty ? raw.trim() : value;
}

/// Совпадает ли канвас с треком.
///
/// Сервис ищет по строке, а не по идентификатору видео, поэтому может отдать
/// канвас похожей песни. ArchiveTune сверяет нормализованные имена строго
/// (`matchesSongIdentity`), и мы делаем так же: лучше не показать канвас, чем
/// показать чужой клип под правильным названием.
bool canvasClipMatchesSong(
  CanvasClip clip, {
  required String title,
  required String artist,
}) {
  final String wantedSong = _canvasIdentity(canvasSongTitle(title));
  final String wantedArtist = _canvasIdentity(canvasArtistName(artist));
  final String foundSong =
      _canvasIdentity(canvasSongTitle(clip.song ?? ''));
  final String foundArtist =
      _canvasIdentity(canvasArtistName(clip.artist ?? ''));

  // Ответ без имён проверить нечем. ArchiveTune такие не получает, но если
  // сервис однажды их пришлёт, отказ показал бы канвас никогда — принимаем.
  if (foundSong.isEmpty || foundArtist.isEmpty) return true;
  return wantedSong == foundSong && wantedArtist == foundArtist;
}

/// Строка для сравнения имён: нижний регистр, только буквы и цифры.
String _canvasIdentity(String raw) {
  // NFKD в Dart нет, поэтому диакритику не раскладываем — сравнение выходит
  // чуть строже, чем у ArchiveTune. Расхождение означает лишь «канвас не
  // показан»: обложка остаётся на месте.
  return raw
      .toLowerCase()
      .replaceAll(_canvasCombiningMarks, '')
      .replaceAll(_canvasIdentitySeparator, ' ')
      .trim();
}

final RegExp _canvasBracket = RegExp(r'\s*\(([^()]*)\)');

/// Исполнители в строке: запятая, амперсанд, «x» и «feat.».
final RegExp _canvasArtistSeparator = RegExp(
  r'(?:\s*,\s*|\s*&\s*|\s+x\s+|\s+(?:feat\.?|ft\.?|featuring|with)\s+)',
  caseSensitive: false,
);

final RegExp _canvasCombiningMarks = RegExp(r'[\u0300-\u036f]+');

final RegExp _canvasIdentitySeparator = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

