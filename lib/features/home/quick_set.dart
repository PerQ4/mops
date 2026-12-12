import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/layout.dart';
import '../../data/local/listening_stats.dart';
import '../../data/models/models.dart';
import '../../state/library_providers.dart';
import '../../state/player_controller.dart';
import '../../state/providers.dart';
import '../../widgets/section_carousel.dart';
import '../../widgets/track_menu.dart';
import '../common/navigation.dart';

/// «Быстрый набор» — мозаика треков и альбомов под шапкой главной.
///
/// Как `speedDialItems` в ArchiveTune (`home/HomeModels.kt`): это не рубрики,
/// а музыка, которую можно сразу включить или открыть. Треки берутся из
/// локальной истории прослушивания, альбомы — из уже полученной секции
/// «Быстрый выбор» и сохранённых альбомов библиотеки (если есть сессия).
/// Настроения и жанры остаются в чипах и в «Обзоре» — здесь их нет.
///
/// Порядок плиток — чередование: трек, альбом, трек, альбом. Если один из
/// наборов кончился, остаток идёт как есть; блок не группирует все треки
/// подряд. Нет ни истории, ни альбомов — блока нет вовсе, без заглушки.
class HomeQuickSet extends ConsumerWidget {
  const HomeQuickSet({super.key, this.section});

  /// Секция «Быстрый выбор» из ленты (уже вынута `splitHomeTop`).
  final BrowseSection? section;

  /// Сколько треков истории и альбомов брать максимум.
  ///
  /// Сетка всё равно покажет не больше одного экрана (11 плиток на широком
  /// окне, 7 на телефоне). Запас нужен, чтобы чередование не обрывалось на
  /// первом же типе.
  static const int _maxTracks = 12;
  static const int _maxAlbums = 12;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<Track> history = _historyTracks(
      ref.watch(listeningStatsProvider),
    );
    final List<Album> albums = _albums(
      section,
      // Провайдер сам возвращает пустой список без входа в аккаунт, поэтому
      // отдельно проверять сессию не нужно: запроса без авторизации нет.
      ref.watch(likedAlbumsProvider).value ?? const <Album>[],
    );

    if (history.isEmpty && albums.isEmpty) return const SizedBox.shrink();

    final List<QuickTile> tiles = _interleave(
      <QuickTile>[
        for (final Track track in history)
          if (track.id.isNotEmpty) _trackTile(context, ref, track, history),
      ],
      <QuickTile>[for (final Album album in albums) _albumTile(context, album)],
    );
    if (tiles.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(bottom: AppLayout.feedSectionGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const SectionHeader(title: 'Быстрый набор'),
          QuickTileGrid(tiles: tiles),
        ],
      ),
    );
  }

  /// Плитка трека: обложка по `trackId`, подпись «название / исполнитель».
  ///
  /// Клик включает трек и ставит его в начало очереди из остальной истории;
  /// правая кнопка открывает то же меню, что у строки трека.
  QuickTile _trackTile(
    BuildContext context,
    WidgetRef ref,
    Track track,
    List<Track> history,
  ) {
    void play() {
      // Контекст начинается с выбранного трека, поэтому он играет первым,
      // а следующими идут остальные прослушанные — как очередь из истории.
      final List<Track> queue = <Track>[
        track,
        ...history.where((Track other) => other.id != track.id),
      ];
      unawaited(
        ref
            .read(playerControllerProvider.notifier)
            .playTrack(track, context: queue),
      );
    }

    return QuickTile(
      title: track.title,
      subtitle: track.artistLine,
      imageUrl: track.thumbnails.sized(512),
      imageFallbacks: _trackFallbacks(track.id),
      icon: Icons.play_arrow_rounded,
      onTap: play,
      onPlay: play,
      onSecondaryTap: (Offset _) => unawaited(showTrackMenu(context, track)),
    );
  }

  /// Плитка альбома: подпись «название / год или исполнитель», клик открывает
  /// страницу альбома.
  QuickTile _albumTile(BuildContext context, Album album) {
    final String year = album.year?.trim() ?? '';
    final String? subtitle = year.isNotEmpty
        ? year
        : (album.artistLine.isEmpty ? null : album.artistLine);
    return QuickTile(
      title: album.title,
      subtitle: subtitle,
      imageUrl: album.thumbnails.sized(512),
      icon: Icons.album_rounded,
      preferTall: true,
      onTap: () => unawaited(AppRoutes.album(context, album.id)),
    );
  }

  /// Уникальные треки истории по `trackId`.
  ///
  /// Порядок: сначала чаще слушаемые, при равенстве — более свежие. Для
  /// названия и исполнителей берём самую новую запись трека: метаданные
  /// могли уточнить позже.
  static List<Track> _historyTracks(List<ListenEvent> events) {
    if (events.isEmpty) return const <Track>[];
    final Map<String, _HistoryEntry> byId = <String, _HistoryEntry>{};
    for (final ListenEvent event in events) {
      if (event.trackId.isEmpty) continue;
      final _HistoryEntry entry = byId.putIfAbsent(
        event.trackId,
        () => _HistoryEntry(event),
      );
      entry.plays++;
      if (event.at.isAfter(entry.latest.at)) entry.latest = event;
    }
    final List<_HistoryEntry> entries = byId.values.toList()
      ..sort((_HistoryEntry a, _HistoryEntry b) {
        final int byPlays = b.plays.compareTo(a.plays);
        return byPlays != 0 ? byPlays : b.latest.at.compareTo(a.latest.at);
      });
    return <Track>[
      for (final _HistoryEntry entry in entries.take(_maxTracks))
        _trackFrom(entry.latest),
    ];
  }

  static Track _trackFrom(ListenEvent event) {
    return Track(
      id: event.trackId,
      title: event.title,
      artists: <ArtistRef>[
        for (final String name in event.artists) ArtistRef(name: name),
      ],
      album: event.album == null || event.album!.isEmpty
          ? null
          : AlbumRef(name: event.album!),
      thumbnails: <Thumbnail>[
        Thumbnail(
          url: 'https://i.ytimg.com/vi/${event.trackId}/hqdefault.jpg',
          width: 480,
        ),
      ],
    );
  }

  /// Запасные обложки истории: если `hqdefault` не отдался, пробуем меньший
  /// класс. Адрес строится по `trackId` — других данных в журнале нет.
  static List<String> _trackFallbacks(String trackId) => <String>[
    'https://i.ytimg.com/vi/$trackId/mqdefault.jpg',
  ];

  /// Альбомы из секции и библиотеки без дублей по `id`.
  ///
  /// Секция идёт первой: это то, что уже видно в ленте, — библиотека лишь
  /// дополняет набор.
  static List<Album> _albums(BrowseSection? section, List<Album> library) {
    final Set<String> seen = <String>{};
    final List<Album> result = <Album>[];
    final Iterable<Album> fromSection = (section?.items ?? const <BrowseItem>[])
        .whereType<AlbumItem>()
        .map((AlbumItem item) => item.album);
    for (final Album album in <Album>[...fromSection, ...library]) {
      if (album.id.isEmpty || !seen.add(album.id)) continue;
      result.add(album);
      if (result.length >= _maxAlbums) break;
    }
    return result;
  }

  /// Чередует треки и альбомы, а не выкладывает их блоками.
  static List<QuickTile> _interleave(
    List<QuickTile> tracks,
    List<QuickTile> albums,
  ) {
    final int rounds = math.max(tracks.length, albums.length);
    return <QuickTile>[
      for (int i = 0; i < rounds; i++) ...<QuickTile>[
        if (i < tracks.length) tracks[i],
        if (i < albums.length) albums[i],
      ],
    ];
  }
}

/// Накопитель по одному треку истории.
class _HistoryEntry {
  _HistoryEntry(this.latest);

  ListenEvent latest;
  int plays = 0;
}
