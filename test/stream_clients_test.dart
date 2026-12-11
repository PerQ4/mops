// Перебор клиентов YouTube: порядок как в ArchiveTune, поля запроса и отказы.
//
// Сеть не нужна: InnerTube подменён, медиасервер — локальный. Проверяется то,
// что решает судьбу трека: кого спрашиваем и в каком порядке, что кладём в
// запрос, когда включаем веб-сессию и каким текстом заканчивается полный отказ.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mops/core/audio/audio_engine.dart';
import 'package:mops/core/innertube/innertube_client.dart';
import 'package:mops/core/playback/playback_failure.dart';
import 'package:mops/data/local/app_settings.dart';
import 'package:mops/data/sources/stream_resolver.dart';
import 'package:mops/data/sources/youtube_clients.dart';

/// Медиасервер: отдаёт байт на `Range`, если адрес не помечен отказавшим.
class _FakeMediaServer {
  _FakeMediaServer._(this._server);

  final HttpServer _server;

  /// Пути запросов в порядке поступления.
  final List<String> requested = <String>[];

  /// Адреса, которые сервер перестал отдавать (как протухшая ссылка).
  final Set<String> refused = <String>{};

  static Future<_FakeMediaServer> start() async {
    final HttpServer server =
        await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final _FakeMediaServer fake = _FakeMediaServer._(server);
    server.listen(fake._handle);
    return fake;
  }

  Uri url(String path) => Uri.parse('http://127.0.0.1:${_server.port}$path');

  Future<void> close() => _server.close(force: true);

  Future<void> _handle(HttpRequest request) async {
    requested.add(request.uri.path);
    final HttpResponse response = request.response;
    try {
      if (refused.contains(request.uri.path)) {
        response.statusCode = HttpStatus.serviceUnavailable;
      } else {
        response
          ..statusCode = HttpStatus.partialContent
          ..headers.contentLength = 1
          ..headers.set(HttpHeaders.contentRangeHeader, 'bytes 0-0/1024')
          ..add(<int>[0]);
      }
      await response.close();
    } on Object {
      // Проверка обрывает соединение после первого байта — так и надо.
    }
  }
}

/// Один вызов `player` — по нему видно и клиента, и тело, и заголовки.
class _PlayerCall {
  const _PlayerCall(
    this.clientName,
    this.body,
    this.headers,
    this.authenticated,
  );

  final String clientName;
  final Map<String, dynamic> body;
  final Map<String, String> headers;
  final bool authenticated;
}

/// InnerTube, который отдаёт ответ по сценарию теста.
class _FakeInnerTube extends InnerTubeClient {
  _FakeInnerTube(this.onPlayer, {this.fakeConfig});

  final Future<Map<String, dynamic>> Function(_PlayerCall call) onPlayer;
  final InnerTubeConfig? fakeConfig;
  final List<_PlayerCall> calls = <_PlayerCall>[];

  /// Конфигурация страницы: visitorData, версия веб-клиента и метка подписи.
  @override
  InnerTubeConfig? get config => fakeConfig;

  @override
  Future<Map<String, dynamic>> post(
    String endpoint, {
    Map<String, dynamic> body = const <String, dynamic>{},
    Map<String, String> query = const <String, String>{},
    bool authenticated = false,
    Map<String, String> extraHeaders = const <String, String>{},
  }) async {
    final Map<String, dynamic> client = (body['context'] as Map)['client']
        as Map<String, dynamic>;
    final _PlayerCall call = _PlayerCall(
      '${client['clientName']}',
      body,
      extraHeaders,
      authenticated,
    );
    calls.add(call);
    return onPlayer(call);
  }
}

/// Заглушка веб-сессии: браузер в тестах не поднимается.
class _FakeWebSession implements StreamResolver {
  _FakeWebSession({this.result, this.failure, this.available = true});

  final ResolvedStream? result;
  final Object? failure;
  final bool available;
  int calls = 0;

  @override
  bool get isAvailable => available;

  @override
  Future<ResolvedStream> resolve(
    String videoId, {
    required AudioQuality quality,
    String? preferContainer,
  }) async {
    calls++;
    final Object? error = failure;
    if (error != null) throw error;
    return result!;
  }

  @override
  void dispose() {}
}

Map<String, dynamic> _playerOk(
  List<Map<String, dynamic>> formats, {
  String key = 'adaptiveFormats',
}) =>
    <String, dynamic>{
      'playabilityStatus': <String, dynamic>{'status': 'OK'},
      'streamingData': <String, dynamic>{key: formats},
    };

Map<String, dynamic> _playerGate(String status, {String? reason}) =>
    <String, dynamic>{
      'playabilityStatus': <String, dynamic>{
        'status': status,
        'reason': ?reason,
      },
    };

Map<String, dynamic> _format(
  String mime,
  int bitrate,
  Uri url, {
  bool cipher = false,
  int? sampleRate,
}) =>
    <String, dynamic>{
      'mimeType': mime,
      'bitrate': bitrate,
      if (cipher)
        'signatureCipher': 'url=$url&s=signature'
      else
        'url': url.toString(),
      'audioSampleRate': ?sampleRate?.toString(),
    };

ResolvedStream _stream(Uri url) => ResolvedStream(
      url: url,
      bitrateKbps: 128,
      container: 'm4a',
      mimeType: 'audio/mp4',
      expiresAt: DateTime.now().add(const Duration(hours: 1)),
    );

YoutubeStreamResolver _resolver(
  _FakeInnerTube innerTube, {
  StreamResolver? web,
  Duration cacheProbeTtl = const Duration(minutes: 1),
}) =>
    YoutubeStreamResolver(
      innerTube: innerTube,
      locale: 'ru',
      region: 'RU',
      clientChoice: StreamSource.auto,
      webSession: web ?? _FakeWebSession(available: false),
      fallbackLinks: (String _) async => const <ResolvedStream>[],
      cacheProbeTtl: cacheProbeTtl,
    );

void main() {
  late _FakeMediaServer server;

  setUp(() async {
    StreamRequestHeaders.clear();
    server = await _FakeMediaServer.start();
  });

  tearDown(() async {
    await server.close();
  });

  group('порядок профилей', () {
    test('авто идёт по списку ArchiveTune до первого рабочего', () async {
      final _FakeInnerTube innerTube = _FakeInnerTube((_PlayerCall call) async {
        if (call.clientName == 'WEB_REMIX') {
          return _playerOk(<Map<String, dynamic>>[
            _format('audio/webm', 160000, server.url('/ok')),
          ]);
        }
        return _playerGate(
          'LOGIN_REQUIRED',
          reason: "Sign in to confirm you're not a bot",
        );
      });
      final YoutubeStreamResolver resolver = _resolver(innerTube);
      addTearDown(resolver.dispose);

      final ResolvedStream stream =
          await resolver.resolve('vid', quality: AudioQuality.high);

      expect(stream.url.path, '/ok');
      expect(
        innerTube.calls.map((_PlayerCall c) => c.clientName).toList(),
        <String>['VISIONOS', 'ANDROID_VR', 'IOS', 'WEB_REMIX'],
      );
    });

    test('следующий трек начинается с клиента, который только что сработал',
        () async {
      final _FakeInnerTube innerTube = _FakeInnerTube((_PlayerCall call) async {
        if (call.clientName == 'WEB_REMIX') {
          return _playerOk(<Map<String, dynamic>>[
            _format('audio/webm', 160000, server.url('/ok')),
          ]);
        }
        return _playerGate('LOGIN_REQUIRED');
      });
      final YoutubeStreamResolver resolver = _resolver(innerTube);
      addTearDown(resolver.dispose);

      await resolver.resolve('first', quality: AudioQuality.high);
      expect(innerTube.calls.last.clientName, 'WEB_REMIX');

      innerTube.calls.clear();
      await resolver.resolve('second', quality: AudioQuality.high);

      // Прошлый успех не заставляет заново перебирать VR-профили.
      expect(innerTube.calls.single.clientName, 'WEB_REMIX');
    });

    test('Android Music подключается только при живой сессии', () {
      final List<String> anonymous = YoutubeClients.forChoice(
        StreamSource.auto,
      ).map((YoutubeClientProfile p) => p.name).toList();
      expect(anonymous, isNot(contains('ANDROID_MUSIC')));

      final List<YoutubeClientProfile> withLogin =
          YoutubeClients.forChoice(StreamSource.auto, canUseLogin: true);
      expect(withLogin.last.name, 'ANDROID_MUSIC');
      expect(withLogin.last.useLogin, isTrue);
    });

    test('с входом Android Music спрашивается с cookie, остальные — без',
        () async {
      final _FakeInnerTube innerTube = _FakeInnerTube((_PlayerCall call) async {
        if (call.clientName == 'ANDROID_MUSIC') {
          return _playerOk(<Map<String, dynamic>>[
            _format('audio/webm', 160000, server.url('/ok')),
          ]);
        }
        return _playerGate('LOGIN_REQUIRED');
      });
      innerTube.setAuth(BearerAuth('token'));
      final YoutubeStreamResolver resolver = _resolver(innerTube);
      addTearDown(resolver.dispose);

      final ResolvedStream stream =
          await resolver.resolve('vid', quality: AudioQuality.high);

      expect(stream.url.path, '/ok');
      expect(innerTube.calls.last.clientName, 'ANDROID_MUSIC');
      expect(innerTube.calls.last.authenticated, isTrue,
          reason: 'Android Music без сессии отвечает LOGIN_REQUIRED');
      expect(innerTube.calls.first.authenticated, isFalse,
          reason: 'VR-профилям авторизация ломает запрос (400)');
    });
  });

  group('поля запроса', () {
    test('visitorData, playbackContext и числовой заголовок клиента', () async {
      final _FakeInnerTube innerTube = _FakeInnerTube(
        (_PlayerCall call) async => _playerOk(<Map<String, dynamic>>[
          _format('audio/mp4', 131000, server.url('/ok')),
        ]),
        fakeConfig: const InnerTubeConfig(
          apiKey: 'key',
          apiVersion: 'v1',
          clientName: 'WEB_REMIX',
          clientVersion: '1.20250101.01.00',
          visitorData: 'visitor-42',
          gl: 'RU',
          hl: 'ru',
          sts: '19999',
        ),
      );
      final YoutubeStreamResolver resolver = _resolver(innerTube);
      addTearDown(resolver.dispose);

      await resolver.resolve('vid', quality: AudioQuality.high);

      final _PlayerCall call = innerTube.calls.single;
      expect(call.body['contentCheckOk'], isTrue);
      expect(call.body['racyCheckOk'], isTrue);

      final Map<String, dynamic> client =
          (call.body['context'] as Map)['client'] as Map<String, dynamic>;
      expect(client['clientName'], 'VISIONOS');
      expect(client['visitorData'], 'visitor-42');

      final Map<String, dynamic> playback =
          call.body['playbackContext'] as Map<String, dynamic>;
      final Map<String, dynamic> content =
          playback['contentPlaybackContext'] as Map<String, dynamic>;
      expect(content['signatureTimestamp'], 19999);

      // Сервер ждёт в этом заголовке число, а не имя веб-клиента.
      expect(call.headers['X-YouTube-Client-Name'], '101');
      expect(call.headers['X-YouTube-Client-Name'], isNot('WEB_REMIX'));
      expect(call.headers['X-YouTube-Client-Version'], '1.02');
      expect(call.authenticated, isFalse);
    });
  });

  group('выбор формата', () {
    test('при равном битрейте Opus важнее AAC', () async {
      final _FakeInnerTube innerTube = _FakeInnerTube(
        (_PlayerCall call) async => _playerOk(<Map<String, dynamic>>[
          _format('audio/mp4; codecs="mp4a.40.2"', 160000, server.url('/aac')),
          _format(
            'audio/webm; codecs="opus"',
            160000,
            server.url('/opus'),
            sampleRate: 48000,
          ),
        ]),
      );
      final YoutubeStreamResolver resolver = _resolver(innerTube);
      addTearDown(resolver.dispose);

      final ResolvedStream stream =
          await resolver.resolve('vid', quality: AudioQuality.high);

      expect(stream.url.path, '/opus');
    });

    test('дорожка внутри formats подходит для видеоклипа', () async {
      final _FakeInnerTube innerTube = _FakeInnerTube(
        (_PlayerCall call) async => _playerOk(
          <Map<String, dynamic>>[
            _format('audio/mp4; codecs="mp4a.40.2"', 128000, server.url('/m')),
          ],
          key: 'formats',
        ),
      );
      final YoutubeStreamResolver resolver = _resolver(innerTube);
      addTearDown(resolver.dispose);

      final ResolvedStream stream =
          await resolver.resolve('vid', quality: AudioQuality.medium);

      expect(stream.url.path, '/m');
      expect(stream.container, 'm4a');
    });
  });

  group('отказы и веб-сессия', () {
    test('все клиенты отказали — в тексте последний playabilityStatus', () async {
      final _FakeInnerTube innerTube = _FakeInnerTube(
        (_PlayerCall call) async => _playerGate(
          'UNPLAYABLE',
          reason: 'Video unavailable',
        ),
      );
      final YoutubeStreamResolver resolver = _resolver(innerTube);
      addTearDown(resolver.dispose);

      Object? failure;
      try {
        await resolver.resolve('vid', quality: AudioQuality.high);
      } on Object catch (error) {
        failure = error;
      }

      expect(failure, isA<StreamResolutionException>());
      final StreamResolutionException error =
          failure! as StreamResolutionException;
      expect(error.message, contains('UNPLAYABLE'));
      expect(error.message, contains('Video unavailable'));
      // Последним отвечал веб-клиент — его и называем.
      expect(error.message, contains('WEB_REMIX'));
      expect(error.unavailable, isTrue);
      expect(failureOfResolution(error), PlaybackFailure.unavailable);
    });

    test('LOGIN_REQUIRED у всех — включается веб-сессия', () async {
      final _FakeWebSession web =
          _FakeWebSession(result: _stream(server.url('/web')));
      final _FakeInnerTube innerTube = _FakeInnerTube(
        (_PlayerCall call) async => _playerGate(
          'LOGIN_REQUIRED',
          reason: "Sign in to confirm you're not a bot",
        ),
      );
      final YoutubeStreamResolver resolver = _resolver(innerTube, web: web);
      addTearDown(resolver.dispose);

      final ResolvedStream stream =
          await resolver.resolve('vid', quality: AudioQuality.high);

      expect(web.calls, 1);
      expect(stream.url.path, '/web');
    });

    test('LOGIN_REQUIRED и браузер не помог — просят войти, не искать замену',
        () async {
      final _FakeWebSession web = _FakeWebSession(
        failure: StreamResolutionException('страница не заиграла'),
      );
      final _FakeInnerTube innerTube = _FakeInnerTube(
        (_PlayerCall call) async => _playerGate('LOGIN_REQUIRED'),
      );
      final YoutubeStreamResolver resolver = _resolver(innerTube, web: web);
      addTearDown(resolver.dispose);

      Object? failure;
      try {
        await resolver.resolve('vid', quality: AudioQuality.high);
      } on Object catch (error) {
        failure = error;
      }

      final StreamResolutionException error =
          failure! as StreamResolutionException;
      expect(web.calls, 1);
      expect(error.message, contains('требует вход'));
      expect(error.message, contains('LOGIN_REQUIRED'));
      expect(failureOfResolution(error), PlaybackFailure.needsLogin);
    });

    test('только зашифрованные дорожки — тоже повод открыть браузер', () async {
      final _FakeWebSession web =
          _FakeWebSession(result: _stream(server.url('/web')));
      final _FakeInnerTube innerTube = _FakeInnerTube(
        (_PlayerCall call) async => _playerOk(<Map<String, dynamic>>[
          _format(
            'audio/webm',
            160000,
            server.url('/cipher'),
            cipher: true,
          ),
        ]),
      );
      final YoutubeStreamResolver resolver = _resolver(innerTube, web: web);
      addTearDown(resolver.dispose);

      final ResolvedStream stream =
          await resolver.resolve('vid', quality: AudioQuality.high);

      expect(web.calls, 1);
      expect(stream.url.path, '/web');
    });
  });

  group('кэш ссылок', () {
    test('ссылка, которую сервер перестал отдавать, не берётся из кэша',
        () async {
      int calls = 0;
      final _FakeInnerTube innerTube = _FakeInnerTube((_PlayerCall call) async {
        calls++;
        return _playerOk(<Map<String, dynamic>>[
          _format(
            'audio/mp4',
            131000,
            server.url(calls == 1 ? '/one' : '/two'),
          ),
        ]);
      });
      final YoutubeStreamResolver resolver = _resolver(
        innerTube,
        cacheProbeTtl: Duration.zero,
      );
      addTearDown(resolver.dispose);

      final ResolvedStream first =
          await resolver.resolve('vid', quality: AudioQuality.high);
      expect(first.url.path, '/one');

      // Ссылка ещё не истекла по `expire`, но медиасервер её уже не отдаёт.
      server.refused.add('/one');
      final ResolvedStream second =
          await resolver.resolve('vid', quality: AudioQuality.high);

      expect(second.url.path, '/two');
      expect(server.requested, <String>['/one', '/one', '/two']);
    });
  });
}
