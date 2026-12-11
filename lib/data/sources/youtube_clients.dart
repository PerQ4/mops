import '../local/app_settings.dart';

/// Профиль клиента YouTube: чем приложение представляется в запросе.
///
/// YouTube выдаёт ссылку на поток по-разному в зависимости от клиента:
/// одним он требует PO-токен, другим — вход. Профили ниже проверены на живых
/// запросах и не требуют ни того, ни другого.
///
/// Библиотека `youtube_explode_dart` умеет принимать такие профили, но её
/// собственный путь получения манифеста с ними падает (`403`), поэтому запрос
/// делает наш InnerTube-клиент — см. `stream_resolver.dart`.
class YoutubeClientProfile {
  const YoutubeClientProfile({
    required this.label,
    required this.name,
    required this.version,
    required this.numericId,
    required this.userAgent,
    this.extra = const <String, Object?>{},
    this.useLogin = false,
  });

  /// Название для интерфейса и логов.
  final String label;

  /// Имя клиента в теле запроса (`clientName`).
  final String name;

  /// Версия клиента (`clientVersion`).
  final String version;

  /// Числовой идентификатор для заголовка `X-YouTube-Client-Name`.
  final String numericId;

  /// Пользовательский агент клиента.
  final String userAgent;

  /// Дополнительные поля контекста (`osName`, `deviceModel` и прочие).
  final Map<String, Object?> extra;

  /// Нужна ли этому клиенту авторизация, чтобы отдать поток.
  ///
  /// ArchiveTune шлёт cookie только клиентам, которые её поддерживают, и
  /// пропускает «требующие входа» без неё. Android Music — как раз такой:
  /// без сессии он отвечает `LOGIN_REQUIRED`, поэтому в перебор без входа он
  /// не попадает.
  final bool useLogin;

  /// Контекст клиента для тела запроса.
  ///
  /// `visitorData` нужен веб-клиентам (`WEB_REMIX`): с ним YouTube считает
  /// запрос продолжением той же анонимной сессии, что и страница, и отдаёт
  /// поток, который иначе требует входа или PO-токена.
  Map<String, dynamic> context({
    required String locale,
    required String region,
    String visitorData = '',
  }) =>
      <String, dynamic>{
        'clientName': name,
        'clientVersion': version,
        'hl': locale,
        'gl': region,
        'utcOffsetMinutes': 0,
        'userAgent': userAgent,
        if (visitorData.isNotEmpty) 'visitorData': visitorData,
        ...extra,
      };

  /// Заголовки, которыми клиент представляется.
  ///
  /// Имена совпадают по регистру с базовыми заголовками InnerTube-клиента:
  /// иначе вместо числового идентификатора клиента уходило бы имя веб-клиента
  /// (`WEB_REMIX`) — сервер ждёт там число и узнаёт клиента по нему.
  Map<String, String> get headers => <String, String>{
        'X-YouTube-Client-Name': numericId,
        'X-YouTube-Client-Version': version,
        'User-Agent': userAgent,
      };
}

/// Профили клиентов YouTube, проверенные на живых запросах.
abstract final class YoutubeClients {
  /// Клиент очков Apple Vision Pro.
  ///
  /// Внутренний клиент YouTube (может перестать работать в любой момент), но
  /// именно он отдаёт поток целиком: Android VR и iOS получают только первый
  /// мегабайт, а этот — весь файл. Проверено на живом соединении.
  static const YoutubeClientProfile visionOs = YoutubeClientProfile(
    label: 'visionOS',
    name: 'VISIONOS',
    version: '1.02',
    numericId: '101',
    userAgent: 'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) '
        'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 '
        'Safari/605.1.15',
    extra: <String, Object?>{
      'osName': 'visionOS',
      'osVersion': '26.5.23O471',
      'deviceMake': 'Apple',
      'deviceModel': 'RealityDevice17,1',
    },
  );

  /// Клиент очков Oculus — не требует ни входа, ни PO-токена.
  ///
  /// Версия 1.65.10 отдаёт поток, а 1.61.48 уже отвечает «войдите, чтобы
  /// подтвердить, что вы не робот».
  static const YoutubeClientProfile androidVr = YoutubeClientProfile(
    label: 'Android VR',
    name: 'ANDROID_VR',
    version: '1.65.10',
    numericId: '28',
    userAgent: 'com.google.android.apps.youtube.vr.oculus/1.65.10 '
        '(Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip',
    extra: <String, Object?>{
      'osName': 'Android',
      'osVersion': '12L',
      'deviceMake': 'Oculus',
      'deviceModel': 'Quest 3',
      'androidSdkVersion': 32,
    },
  );

  /// Клиент iPhone — запасной вариант, тоже без входа и PO-токена.
  static const YoutubeClientProfile ios = YoutubeClientProfile(
    label: 'iOS',
    name: 'IOS',
    version: '20.10.4',
    numericId: '5',
    userAgent: 'com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 '
        'like Mac OS X;)',
    extra: <String, Object?>{
      'deviceMake': 'Apple',
      'deviceModel': 'iPhone16,2',
      'osName': 'IOS',
      'osVersion': '18.3.2.22B83',
    },
  );

  /// Клиент Android Music — основной клиент ArchiveTune, когда есть вход.
  ///
  /// Без cookie он отвечает `LOGIN_REQUIRED`, поэтому включается в перебор
  /// только при живой сессии (см. [YoutubeClientProfile.useLogin]).
  static const YoutubeClientProfile androidMusic = YoutubeClientProfile(
    label: 'Android Music',
    name: 'ANDROID_MUSIC',
    version: '7.27.52',
    numericId: '21',
    userAgent: 'com.google.android.apps.youtube.music/7.27.52 '
        '(Linux; U; Android 14; Pixel 8 Build/AP1A.240505.005) gzip',
    extra: <String, Object?>{
      'osName': 'Android',
      'osVersion': '14',
      'deviceMake': 'Google',
      'deviceModel': 'Pixel 8',
      'androidSdkVersion': 34,
    },
    useLogin: true,
  );

  /// Версия веб-клиента, если конфигурацию страницы получить не удалось.
  ///
  /// Значение из InnerTune/ArchiveTune; рабочий вариант подставляется из
  /// `INNERTUBE_CLIENT_VERSION` страницы YouTube Music (см. `InnerTubeConfig`).
  static const String _webRemixFallbackVersion = '1.20240731.01.00';

  /// Анонимный клиент YouTube Music (`WEB_REMIX`).
  ///
  /// Версия берётся со страницы: YouTube сверяет её с актуальной и на устаревшую
  /// отвечает пустым ответом. `visitorData` передаётся отдельно в контексте
  /// (см. [YoutubeClientProfile.context]).
  static YoutubeClientProfile webRemix(String version) {
    final String clientVersion =
        version.trim().isEmpty ? _webRemixFallbackVersion : version.trim();
    return YoutubeClientProfile(
      label: 'YouTube Music (WEB_REMIX)',
      name: 'WEB_REMIX',
      version: clientVersion,
      numericId: '67',
      userAgent: 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
          'AppleWebKit/537.36 (KHTML, like Gecko) '
          'Chrome/126.0.0.0 Safari/537.36',
      extra: <String, Object?>{
        'osName': 'Windows',
        'osVersion': '10.0',
        'platform': 'DESKTOP',
      },
    );
  }

  /// Профили в порядке попыток для выбранного в настройках варианта.
  ///
  /// Порядок авто-режима повторяет `STREAM_FALLBACK_CLIENTS` из ArchiveTune:
  /// visionOS, Android VR, затем веб-клиент YouTube Music. iOS добавлен между
  /// ними: у ArchiveTune он тоже в списке предпочтительных, а нам известен как
  /// рабочий без PO-токена. `WEB`, `MWEB` и `WEB_CREATOR` не переносим: им
  /// нужен PO-токен, а его место у нас занимает веб-сессия приложения
  /// (`web_session_resolver.dart`).
  ///
  /// Пустой список означает «клиент библиотеки по умолчанию» — тогда запрос
  /// делает `youtube_explode_dart` своим обычным клиентом.
  ///
  /// Встраиваемый клиент телевизора (`TVHTML5_SIMPLY_EMBEDDED_PLAYER`) пробовали
  /// добавить, когда эти профили начали отвечать «войдите, чтобы
  /// подтвердить, что вы не робот»: YouTube ответил «больше не поддерживается
  /// в этом приложении или на этом устройстве», поэтому его здесь нет.
  static List<YoutubeClientProfile> forChoice(
    StreamSource choice, {
    String webRemixVersion = '',
    bool canUseLogin = false,
  }) {
    switch (choice) {
      case StreamSource.auto:
        return <YoutubeClientProfile>[
          visionOs,
          androidVr,
          ios,
          webRemix(webRemixVersion),
          if (canUseLogin) androidMusic,
        ];
      case StreamSource.visionOs:
        // Явный выбор — диагностический: пользователь просит конкретный
        // профиль, и подмешивать к нему другие значит скрыть его отказ.
        return <YoutubeClientProfile>[visionOs];
      case StreamSource.androidVr:
        return <YoutubeClientProfile>[androidVr];
      case StreamSource.ios:
        return <YoutubeClientProfile>[ios];
      case StreamSource.library:
        return const <YoutubeClientProfile>[];
    }
  }
}
