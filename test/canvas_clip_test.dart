// Канвас: откуда берётся адрес видео и как он разбирается. Сеть не нужна —
// подставляем фиктивный http-клиент, как в `innertube_upload_test.dart`.
//
// Фикстура повторяет ответ сервиса `artwork.boidu.dev` (им же пользуется
// ArchiveTune): поля взяты из их модели `CanvasArtwork` — `animated`,
// `videoUrl`, вертикальные варианты и `static` со стоп-кадром.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:mops/core/innertube/innertube_client.dart';
import 'package:mops/state/providers.dart';

/// Ответ сервиса на запрос `?s=Blinding Lights&a=The Weeknd`.
Map<String, dynamic> canvasFixture() => <String, dynamic>{
  'name': 'Blinding Lights',
  'artist': 'The Weeknd',
  'albumId': '1499378108',
  'albumName': 'After Hours',
  'static': 'https://is1-ssl.mzstatic.com/image/thumb/a/100x100bb.jpg',
  'animated':
      'https://video-ssl.itunes.apple.com/itunes-assets/Video/v4/canvas.mp4',
  'animatedVertical':
      'https://video-ssl.itunes.apple.com/itunes-assets/Video/v4/vert.mp4',
  'videoUrl':
      'https://video-ssl.itunes.apple.com/itunes-assets/Video/v4/canvas.mp4',
  'videoUrlVertical': null,
};

void main() {
  test('адрес канваса берётся из поля animated', () {
    final CanvasClip? clip = canvasClipFromJson(canvasFixture());
    expect(clip, isNotNull);
    expect(
      clip!.videoUrl,
      'https://video-ssl.itunes.apple.com/itunes-assets/Video/v4/canvas.mp4',
      reason: 'обычный канвас предпочтительнее вертикального',
    );
    expect(clip.song, 'Blinding Lights');
    expect(clip.artist, 'The Weeknd');
  });

  test('старое поле videoUrl — запасное', () {
    final Map<String, dynamic> json = canvasFixture()..remove('animated');
    expect(
      canvasClipFromJson(json)?.videoUrl,
      'https://video-ssl.itunes.apple.com/itunes-assets/Video/v4/canvas.mp4',
    );
  });

  test('только вертикальный вариант тоже годится', () {
    final Map<String, dynamic> json = canvasFixture()
      ..remove('animated')
      ..remove('videoUrl');
    expect(
      canvasClipFromJson(json)?.videoUrl,
      'https://video-ssl.itunes.apple.com/itunes-assets/Video/v4/vert.mp4',
    );
  });

  test('конверт вокруг объекта не ломает разбор', () {
    expect(
      canvasClipFromJson(<String, dynamic>{'data': canvasFixture()})?.videoUrl,
      isNotEmpty,
    );
  });

  test('HLS и не-http адреса не годятся для <video>', () {
    // WebView2 не играет m3u8 нативно, а javascript: — это уже не видео.
    for (final String bad in <String>[
      'https://example.test/canvas.m3u8',
      'javascript:alert(1)',
      'file:///C:/canvas.mp4',
      '',
    ]) {
      final Map<String, dynamic> json = canvasFixture()
        ..['animated'] = bad
        ..['videoUrl'] = bad
        ..remove('animatedVertical')
        ..remove('videoUrlVertical');
      expect(
        canvasClipFromJson(json),
        isNull,
        reason: 'адрес «$bad» не должен попасть в плеер',
      );
    }
  });

  test('канваса нет — это null, а не ошибка', () {
    expect(canvasClipFromJson(<String, dynamic>{}), isNull);
    expect(canvasClipFromJson(<String, dynamic>{'name': 'Без канваса'}), isNull);
    expect(canvasClipFromJson('не json'), isNull);
  });

  test('запрос: адрес сервиса, s/a и storefront', () async {
    Uri? asked;
    final MockClient mock = MockClient((http.Request request) async {
      asked = request.url;
      return http.Response(
        jsonEncode(canvasFixture()),
        200,
        headers: <String, String>{'content-type': 'application/json'},
      );
    });

    final CanvasClip? clip = await InnerTubeClient(
      httpClient: mock,
    ).canvasClip(title: 'Blinding Lights', artist: 'The Weeknd', storefront: 'US');

    expect(asked, isNotNull);
    expect(asked!.host, 'artwork.boidu.dev');
    expect(asked!.queryParameters['s'], 'Blinding Lights');
    expect(asked!.queryParameters['a'], 'The Weeknd');
    expect(
      asked!.queryParameters['storefront'],
      'us',
      reason: 'сервис ждёт storefront в нижнем регистре',
    );
    expect(clip?.videoUrl, endsWith('canvas.mp4'));
  });

  test('отказ сервиса — тоже «канваса нет»', () async {
    for (final int code in <int>[404, 429, 500]) {
      final CanvasClip? clip = await InnerTubeClient(
        httpClient: MockClient((_) async => http.Response('', code)),
      ).canvasClip(title: 'Песня', artist: 'Исполнитель');
      expect(clip, isNull, reason: 'HTTP $code не должен ронять обложку');
    }
  });

  test('имена очищаются как в ArchiveTune', () {
    expect(canvasSongTitle('Song (Official Video)'), 'Song');
    expect(canvasSongTitle('Song [Remastered 2011]'), 'Song');
    expect(canvasSongTitle('Song (feat. Someone)'), 'Song');
    expect(canvasSongTitle('Song - Official Music Video'), 'Song');
    // Пометки, которые владелец просил тоже считать хвостами.
    expect(canvasSongTitle('Song (Remastered)'), 'Song');
    expect(canvasSongTitle('Song - 2011 Remastered'), 'Song');
    // Название без пометок не портится, скобки в нём — часть имени.
    expect(canvasSongTitle('Blinding Lights'), 'Blinding Lights');
    expect(canvasSongTitle("(Don't Fear) The Reaper"), "(Don't Fear) The Reaper");
    // Несколько исполнителей — только первый.
    expect(canvasArtistName('The Weeknd, Daft Punk'), 'The Weeknd');
    expect(canvasArtistName('A & B'), 'A');
    expect(canvasArtistName('A feat. B'), 'A');
  });

  test('чужой канвас не показывается', () {
    final CanvasClip clip = canvasClipFromJson(canvasFixture())!;
    // YouTube Music подписывает трек полнее, чем сервис канвасов.
    expect(
      canvasClipMatchesSong(
        clip,
        title: 'Blinding Lights (Official Video)',
        artist: 'The Weeknd',
      ),
      isTrue,
    );
    expect(
      canvasClipMatchesSong(
        clip,
        title: 'Blinding Lights (Remastered)',
        artist: 'The Weeknd',
      ),
      isTrue,
      reason: 'ремастер — та же песня, скобочный хвост сравнению не мешает',
    );
    expect(
      canvasClipMatchesSong(
        clip,
        title: 'Save Your Tears',
        artist: 'The Weeknd',
      ),
      isFalse,
      reason: 'похожий трек того же исполнителя — не повод показывать клип',
    );
    expect(
      canvasClipMatchesSong(
        clip,
        title: 'Blinding Lights',
        artist: 'Некто Другой',
      ),
      isFalse,
    );
  });

  test('кэш: несовпавший канвас не показывается и ответ живёт 60 секунд', () async {
    int calls = 0;
    final MockClient mock = MockClient((http.Request request) async {
      calls++;
      return http.Response(
        jsonEncode(<String, dynamic>{
          ...canvasFixture(),
          'name': 'Save Your Tears',
        }),
        200,
      );
    });

    final CanvasClipCache cache = CanvasClipCache(
      InnerTubeClient(httpClient: mock),
      // Каталога нет: в этом тесте важно только поведение кэша ответов.
      directory: () async => null,
    );
    addTearDown(cache.dispose);

    const CanvasRequest request = CanvasRequest(
      videoId: 'dQw4w9WgXcQ',
      title: 'Blinding Lights',
      artist: 'The Weeknd',
    );

    expect(await cache.clip(request, storefront: 'us'), isNull);
    final int afterFirst = calls;
    expect(afterFirst, greaterThan(0));

    // Второй заход того же трека — из памяти, без сети.
    expect(await cache.clip(request, storefront: 'us'), isNull);
    expect(calls, afterFirst, reason: 'ответ сервиса кэшируется на 60 секунд');
  });

  test('кэш: найденный канвас отдаётся и помнит сетевой адрес', () async {
    final CanvasClipCache cache = CanvasClipCache(
      InnerTubeClient(
        httpClient: MockClient(
          (http.Request request) async =>
              http.Response(jsonEncode(canvasFixture()), 200),
        ),
      ),
      directory: () async => null,
    );
    addTearDown(cache.dispose);

    final CanvasClip? clip = await cache.clip(
      const CanvasRequest(
        videoId: 'dQw4w9WgXcQ',
        title: 'Blinding Lights',
        artist: 'The Weeknd',
      ),
      storefront: 'us',
    );

    expect(clip, isNotNull);
    expect(
      clip!.videoUrl,
      startsWith('http'),
      reason: 'скачанного файла ещё нет — играем из сети',
    );
    expect(clip.remoteVideoUrl, isNull);
  });

  test('скачанный клип играет из файла, сетевой адрес остаётся запасом', () async {
    final Directory dir = await Directory.systemTemp.createTemp(
      'mops_canvas_test',
    );
    addTearDown(() async {
      if (dir.existsSync()) await dir.delete(recursive: true);
    });

    final Map<String, dynamic> json = canvasFixture();
    final String remote = json['animated']! as String;
    // Файл «уже скачан»: имя в кэше — хэш адреса.
    File(
      '${dir.path}${Platform.pathSeparator}${CanvasClipCache.fileName(remote)}.mp4',
    ).writeAsBytesSync(<int>[0, 1, 2, 3]);

    final CanvasClipCache cache = CanvasClipCache(
      InnerTubeClient(
        httpClient: MockClient(
          (http.Request request) async =>
              http.Response(jsonEncode(json), 200),
        ),
      ),
      directory: () async => dir,
    );
    addTearDown(cache.dispose);

    final CanvasClip? clip = await cache.clip(
      const CanvasRequest(
        videoId: 'dQw4w9WgXcQ',
        title: 'Blinding Lights',
        artist: 'The Weeknd',
      ),
      storefront: 'us',
    );

    expect(clip, isNotNull);
    expect(
      clip!.videoUrl,
      startsWith('file:'),
      reason: 'повторное включение трека не должно тянуть видео из сети',
    );
    expect(
      clip.remoteVideoUrl,
      remote,
      reason: 'если WebView2 не откроет файл, страница возьмёт сетевой адрес',
    );
  });

  test('мёртвый основной сервис — пробуем зеркало', () async {
    final List<String> hosts = <String>[];
    final MockClient mock = MockClient((http.Request request) async {
      hosts.add(request.url.host);
      if (request.url.host == 'artwork.boidu.dev') {
        throw http.ClientException('connection reset');
      }
      return http.Response(jsonEncode(canvasFixture()), 200);
    });

    final CanvasClip? clip = await InnerTubeClient(
      httpClient: mock,
    ).canvasClip(title: 'Blinding Lights', artist: 'The Weeknd');

    expect(
      hosts,
      <String>['artwork.boidu.dev', 'artwork.betterlyrics.org'],
      reason: 'основной хост не ответил — запрос уходит на зеркало',
    );
    expect(clip?.videoUrl, endsWith('canvas.mp4'));
  });

  test('статус канваса: 404 — сервис жив, клипа нет', () async {
    final CanvasClipCache cache = CanvasClipCache(
      InnerTubeClient(
        httpClient: MockClient((_) async => http.Response('', 404)),
      ),
      directory: () async => null,
    );
    addTearDown(cache.dispose);

    final CanvasLookup lookup = await cache.lookup(
      const CanvasRequest(
        videoId: 'dQw4w9WgXcQ',
        title: 'Песня',
        artist: 'Исполнитель',
      ),
    );

    expect(lookup.clip, isNull);
    expect(lookup.reachable, isTrue);
  });

  test('статус канваса: 5xx на всех зеркалах — сервис недоступен', () async {
    final CanvasClipCache cache = CanvasClipCache(
      InnerTubeClient(
        httpClient: MockClient((_) async => http.Response('', 525)),
      ),
      directory: () async => null,
    );
    addTearDown(cache.dispose);

    final CanvasLookup lookup = await cache.lookup(
      const CanvasRequest(
        videoId: 'dQw4w9WgXcQ',
        title: 'Песня',
        artist: 'Исполнитель',
      ),
    );

    expect(lookup.clip, isNull);
    expect(
      lookup.reachable,
      isFalse,
      reason: '525 у сломанного зеркала — не ответ сервиса',
    );
  });
}
