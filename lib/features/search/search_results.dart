import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/layout.dart';
import '../../core/utils/format.dart';
import '../../data/models/models.dart';
import '../../data/sources/catalog_source.dart';
import '../../state/catalog_providers.dart';
import '../../state/player_controller.dart';
import '../../widgets/artwork.dart';
import '../../widgets/async_views.dart';
import '../../widgets/entity_menu.dart';
import '../../widgets/horizontal_list.dart';
import '../../widgets/media_card.dart';
import '../../widgets/section_list.dart';
import '../../widgets/track_menu.dart';
import '../../widgets/track_tile.dart';
import 'search_states.dart';

/// Выдача поиска: «лучший результат», затем секции по типам.
///
/// Ответ источника один раз раскладывается по группам, а не рисуется как
/// есть: YouTube в режиме «Всё» присылает элементы вперемешку (и часто одной
/// полкой «Результаты»), а ArchiveTune показывает их секциями «Треки»,
/// «Альбомы», «Исполнители», «Плейлисты». Группировка даёт тот же порядок без
/// пяти параллельных запросов: выбранный чип просто оставляет одну группу.
class SearchResultsView extends ConsumerWidget {
  const SearchResultsView({
    super.key,
    required this.query,
    required this.filter,
    required this.onSeeAll,
  });

  final String query;
  final SearchFilter filter;

  /// «Все» у заголовка секции: переключает чип на этот тип.
  final ValueChanged<SearchFilter> onSeeAll;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final SearchQuery key = SearchQuery(query, filter);
    final AsyncValue<List<BrowseSection>> results = ref.watch(
      searchResultsProvider(key),
    );

    // Ошибку проверяем раньше загрузки: Riverpod повторяет упавший запрос сам,
    // и во время повтора значение снова «загружается». Если смотреть на
    // `isLoading` первым, скелетон навсегда скрыл бы текст ошибки.
    if (results.hasError) {
      return SearchStateMessage(
        title: 'Поиск не удался',
        message: describeError(results.error!),
        icon: Icons.wifi_off_rounded,
        isError: true,
        action: FilledButton.tonalIcon(
          onPressed: () => ref.invalidate(searchResultsProvider(key)),
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Повторить'),
        ),
      );
    }
    if (!results.hasValue) {
      return const SearchResultsSkeleton();
    }

    final List<BrowseSection> sections = results.requireValue;
    final _SearchGroups groups = _SearchGroups.from(sections, filter);
    if (groups.isEmpty) {
      return SearchStateMessage(
        title: 'Ничего не найдено',
        message:
            'По запросу «$query» ничего не нашлось. Проверьте написание '
            'или попробуйте сформулировать иначе.',
        icon: Icons.search_off_rounded,
      );
    }
    return _ResultsBody(
      groups: groups,
      filter: filter,
      onSeeAll: onSeeAll,
    );
  }
}

/// Одна группа типов, полученная из плоского ответа источника.
class _SearchGroups {
  const _SearchGroups({
    this.top,
    this.tracks = const <Track>[],
    this.albums = const <Album>[],
    this.artists = const <Artist>[],
    this.playlists = const <Playlist>[],
  });

  final BrowseItem? top;
  final List<Track> tracks;
  final List<Album> albums;
  final List<Artist> artists;
  final List<Playlist> playlists;

  bool get isEmpty =>
      top == null &&
      tracks.isEmpty &&
      albums.isEmpty &&
      artists.isEmpty &&
      playlists.isEmpty;

  /// Раскладывает элементы ответа по типам, сохраняя порядок YouTube.
  ///
  /// «Лучший результат» берём из карточки `musicCardShelfRenderer` — разбор
  /// кладёт её отдельной секцией с этим заголовком. Если карточки нет, верхним
  /// становится первый элемент: трек, иначе альбом, исполнитель или плейлист.
  /// Верхний элемент убираем из его секции, чтобы он не повторялся дважды.
  factory _SearchGroups.from(
    List<BrowseSection> sections,
    SearchFilter filter,
  ) {
    final List<BrowseItem> all = <BrowseItem>[
      for (final BrowseSection section in sections) ...section.items,
    ];

    BrowseItem? top;
    if (filter == SearchFilter.all) {
      for (final BrowseSection section in sections) {
        if (section.title.trim().toLowerCase() == 'лучший результат' &&
            section.items.isNotEmpty) {
          top = section.items.first;
          break;
        }
      }
      top ??= _fallbackTop(all);
    }

    final String? topKey = top == null ? null : _itemKey(top);
    final Map<String, Track> tracks = <String, Track>{};
    final Map<String, Album> albums = <String, Album>{};
    final Map<String, Artist> artists = <String, Artist>{};
    final Map<String, Playlist> playlists = <String, Playlist>{};

    for (final BrowseItem item in all) {
      if (topKey != null && _itemKey(item) == topKey) continue;
      switch (item) {
        case TrackItem(:final Track track):
          tracks.putIfAbsent(track.id, () => track);
        case AlbumItem(:final Album album):
          albums.putIfAbsent(album.id, () => album);
        case ArtistItem(:final Artist artist):
          artists.putIfAbsent(artist.id, () => artist);
        case PlaylistItem(:final Playlist playlist):
          final String key = playlist.id.isEmpty
              ? 'title:${playlist.title}'
              : playlist.id;
          playlists.putIfAbsent(key, () => playlist);
      }
    }

    bool keep(SearchFilter type) => filter == SearchFilter.all || filter == type;

    return _SearchGroups(
      // Для конкретного фильтра `top` остаётся пустым: крупная карточка
      // повторяла бы единственную секцию.
      top: top,
      tracks: keep(SearchFilter.songs)
          ? tracks.values.toList(growable: false)
          : const <Track>[],
      albums: keep(SearchFilter.albums)
          ? albums.values.toList(growable: false)
          : const <Album>[],
      artists: keep(SearchFilter.artists)
          ? artists.values.toList(growable: false)
          : const <Artist>[],
      playlists: keep(SearchFilter.playlists)
          ? playlists.values.toList(growable: false)
          : const <Playlist>[],
    );
  }

  static BrowseItem? _fallbackTop(List<BrowseItem> items) {
    for (final Type type in <Type>[
      TrackItem,
      AlbumItem,
      ArtistItem,
      PlaylistItem,
    ]) {
      for (final BrowseItem item in items) {
        if (item.runtimeType == type) return item;
      }
    }
    return null;
  }
}

String _itemKey(BrowseItem item) => switch (item) {
  TrackItem(:final Track track) => 'track:${track.id}',
  AlbumItem(:final Album album) => 'album:${album.id}',
  ArtistItem(:final Artist artist) => 'artist:${artist.id}',
  PlaylistItem(:final Playlist playlist) =>
    'playlist:${playlist.id.isEmpty ? playlist.title : playlist.id}',
};

/// Прокручиваемое тело выдачи.
class _ResultsBody extends ConsumerWidget {
  const _ResultsBody({
    required this.groups,
    required this.filter,
    required this.onSeeAll,
  });

  final _SearchGroups groups;
  final SearchFilter filter;
  final ValueChanged<SearchFilter> onSeeAll;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Подсветка активной строки: позиция плеера меняется несколько раз в
    // секунду, поэтому слушаем только идентификатор и признак игры.
    final (String? currentId, bool isPlaying) = ref.watch(
      playerControllerProvider.select(
        (PlayerUiState s) => (s.current?.id, s.isPlaying),
      ),
    );
    final bool filtered = filter != SearchFilter.all;

    final List<Widget> children = <Widget>[];
    if (groups.top != null) {
      children.add(
        const _SectionHeader(
          title: 'Лучший результат',
          icon: Icons.auto_awesome_rounded,
          supporting: 'Самое близкое к запросу',
        ),
      );
      children.add(_TopResultCard(item: groups.top!));
    }
    if (groups.tracks.isNotEmpty) {
      children.add(
        _TrackResultSection(
          tracks: groups.tracks,
          // Обрезаем до четырёх только в сводке: в выбранном фильтре список
          // должен быть полным, иначе «Все» никуда не ведёт.
          preview: !filtered &&
              (groups.albums.isNotEmpty ||
                  groups.artists.isNotEmpty ||
                  groups.playlists.isNotEmpty),
          currentId: currentId,
          isPlaying: isPlaying,
          onSeeAll: () => onSeeAll(SearchFilter.songs),
        ),
      );
    }
    if (groups.albums.isNotEmpty) {
      children.add(
        _CardsSection(
          title: 'Альбомы',
          icon: Icons.album_outlined,
          items: groups.albums.map(AlbumItem.new).toList(growable: false),
          circular: false,
          unit: const _Unit('альбом', 'альбома', 'альбомов'),
          // Сводка показывает только начало полки, выбранный фильтр — всё
          // сеткой; поэтому «Все» есть лишь в сводке.
          onSeeAll: filtered
              ? null
              : () => onSeeAll(SearchFilter.albums),
        ),
      );
    }
    if (groups.artists.isNotEmpty) {
      children.add(
        _CardsSection(
          title: 'Исполнители',
          icon: Icons.person_outline_rounded,
          items: groups.artists.map(ArtistItem.new).toList(growable: false),
          circular: true,
          unit: const _Unit('исполнитель', 'исполнителя', 'исполнителей'),
          onSeeAll: filtered
              ? null
              : () => onSeeAll(SearchFilter.artists),
        ),
      );
    }
    if (groups.playlists.isNotEmpty) {
      children.add(
        _CardsSection(
          title: 'Плейлисты',
          icon: Icons.queue_music_rounded,
          items: groups.playlists.map(PlaylistItem.new).toList(growable: false),
          circular: false,
          unit: const _Unit('плейлист', 'плейлиста', 'плейлистов'),
          onSeeAll: filtered
              ? null
              : () => onSeeAll(SearchFilter.playlists),
        ),
      );
    }

    return ContentWidth(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppLayout.gutter,
          8,
          AppLayout.gutter,
          24 + AppLayout.floatingDockClearance,
        ),
        children: children,
      ),
    );
  }
}

/// «Лучший результат» — крупная карточка с обложкой, типом и действиями.
class _TopResultCard extends ConsumerWidget {
  const _TopResultCard({required this.item});

  final BrowseItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final (String type, String subtitle) = _describe(item);
    final (String? currentId, bool playing) = ref.watch(
      playerControllerProvider.select(
        (PlayerUiState s) => (s.current?.id, s.isPlaying),
      ),
    );
    final bool active = switch (item) {
      TrackItem(:final Track track) => currentId == track.id,
      _ => false,
    };

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double art = constraints.maxWidth < 560 ? 88 : 112;

        return Material(
          color: Colors.transparent,
          child: Ink(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(28),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[
                  scheme.primaryContainer,
                  Color.lerp(
                    scheme.secondaryContainer,
                    scheme.tertiaryContainer,
                    0.55,
                  )!,
                ],
              ),
            ),
            child: InkWell(
              onTap: () => _play(context, ref),
              borderRadius: BorderRadius.circular(28),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    _TopArtwork(item: item, size: art),
                    const SizedBox(width: 18),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              _TypePill(label: type, selected: active),
                              const Spacer(),
                              Builder(
                                builder: (BuildContext buttonContext) =>
                                    IconButton(
                                      tooltip: 'Действия',
                                      iconSize: 20,
                                      color: scheme.onPrimaryContainer,
                                      icon: const Icon(Icons.more_vert),
                                      onPressed: () => _openMenu(
                                        context,
                                        ref,
                                        item,
                                        _anchorOf(buttonContext),
                                      ),
                                    ),
                              ),
                            ],
                          ),
                          Text(
                            item.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: text.headlineSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.4,
                            ),
                          ),
                          if (subtitle.isNotEmpty) ...<Widget>[
                            const SizedBox(height: 4),
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.bodyMedium?.copyWith(
                                color: scheme.onPrimaryContainer.withValues(
                                  alpha: 0.75,
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: 14),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: <Widget>[
                              FilledButton.icon(
                                onPressed: () => _play(context, ref),
                                icon: Icon(
                                  item is TrackItem && active && playing
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                ),
                                label: Text(
                                  item is TrackItem && active && playing
                                      ? 'Пауза'
                                      : 'Слушать',
                                ),
                                style: FilledButton.styleFrom(
                                  backgroundColor: scheme.primary,
                                  foregroundColor: scheme.onPrimary,
                                ),
                              ),
                              if (item is! TrackItem)
                                TextButton(
                                  onPressed: () => _open(context, ref),
                                  style: TextButton.styleFrom(
                                    foregroundColor: scheme.onPrimaryContainer,
                                  ),
                                  child: Text(
                                    item is ArtistItem ? 'Профиль' : 'Открыть',
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _play(BuildContext context, WidgetRef ref) async {
    final PlayerController controller =
        ref.read(playerControllerProvider.notifier);
    switch (item) {
      case TrackItem(:final Track track):
        if (ref.read(playerControllerProvider).current?.id == track.id) {
          controller.togglePlayPause();
        } else {
          controller.playTrack(track);
        }
      case AlbumItem():
      case ArtistItem():
      case PlaylistItem():
        await playBrowseItem(context, ref, item);
    }
  }

  Future<void> _open(BuildContext context, WidgetRef ref) =>
      openBrowseItem(context, ref, item);
}

/// Обложка верхней карточки: тональное «гало» под повёрнутым квадратом.
class _TopArtwork extends StatelessWidget {
  const _TopArtwork({required this.item, required this.size});

  final BrowseItem item;
  final double size;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool circular = item is ArtistItem;

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: <Widget>[
          Transform.rotate(
            angle: 0.14,
            child: Container(
              width: size * 0.96,
              height: size * 0.96,
              decoration: BoxDecoration(
                color: scheme.tertiaryContainer.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(size * 0.32),
              ),
            ),
          ),
          Artwork(
            url: item.thumbnails.sized((size * 2).round()),
            size: size * 0.86,
            radius: BorderRadius.circular(circular ? size : 22),
            icon: circular
                ? Icons.person_outline_rounded
                : Icons.music_note_rounded,
          ),
        ],
      ),
    );
  }
}

/// Секция треков — обычными строками.
class _TrackResultSection extends ConsumerWidget {
  const _TrackResultSection({
    required this.tracks,
    required this.preview,
    required this.currentId,
    required this.isPlaying,
    required this.onSeeAll,
  });

  final List<Track> tracks;

  /// Свернуть до четырёх строк и показать «Все» — как `MaxSectionRows` в
  /// ArchiveTune. Если других секций нет, список отдаём целиком: обрезать
  /// единственное содержимое незачем.
  final bool preview;

  final String? currentId;
  final bool isPlaying;
  final VoidCallback onSeeAll;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final int limit = preview ? 4 : tracks.length;
    final int shown = tracks.length < limit ? tracks.length : limit;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _SectionHeader(
          title: 'Треки',
          icon: Icons.music_note_rounded,
          supporting: _count(
            tracks.length,
            const _Unit('трек', 'трека', 'треков'),
          ),
          onSeeAll: preview && tracks.length > shown ? onSeeAll : null,
        ),
        for (int i = 0; i < shown; i++)
          TrackTile(
            track: tracks[i],
            isCurrent: tracks[i].id == currentId,
            isPlaying: tracks[i].id == currentId && isPlaying,
            onTap: () => ref
                .read(playerControllerProvider.notifier)
                .playTrack(tracks[i], context: tracks),
          ),
      ],
    );
  }
}

/// Секция карточек: альбомы, исполнители, плейлисты.
class _CardsSection extends StatelessWidget {
  const _CardsSection({
    required this.title,
    required this.icon,
    required this.items,
    required this.circular,
    required this.unit,
    required this.onSeeAll,
  });

  final String title;
  final IconData icon;
  final List<BrowseItem> items;
  final bool circular;
  final _Unit unit;
  final VoidCallback? onSeeAll;

  /// Сколько карточек показываем в сводке: дальше — «Все».
  static const int _previewLimit = 12;

  @override
  Widget build(BuildContext context) {
    final double width = circular ? 132 : AppLayout.cardWidth;
    final double height = circular ? width + 52 : width + 82;
    final bool capped = onSeeAll != null && items.length > _previewLimit;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _SectionHeader(
          title: title,
          icon: icon,
          supporting: _count(items.length, unit),
          onSeeAll: capped ? onSeeAll : null,
        ),
        if (onSeeAll == null)
          // Выбранный тип: весь список сеткой, без горизонтальной ленты.
          _BrowseGrid(items: items)
        else
          HorizontalList(
            height: height,
            separator: 16,
            padding: EdgeInsets.zero,
            showScrollbar: false,
            itemCount: capped ? _previewLimit : items.length,
            itemBuilder: (BuildContext context, int index) => SizedBox(
              width: width,
              child: _ShelfCard(item: items[index], width: width),
            ),
          ),
      ],
    );
  }
}

/// Карточка карусели с плашкой типа — поверх обложки, как `label` у
/// `SearchMediaCard`.
class _ShelfCard extends ConsumerWidget {
  const _ShelfCard({required this.item, required this.width});

  final BrowseItem item;
  final double width;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bool circular = item is ArtistItem;
    final String? label = switch (item) {
      AlbumItem() => 'Альбом',
      PlaylistItem() => 'Плейлист',
      _ => null,
    };

    return Stack(
      children: <Widget>[
        BrowseItemCard(
          item: item,
          width: width,
          onTap: (BrowseItem tapped) => openBrowseItem(context, ref, tapped),
          onPlay: (BrowseItem tapped) =>
              playBrowseItem(context, ref, tapped),
        ),
        if (label != null && !circular)
          Positioned(
            top: 10,
            left: 10,
            child: IgnorePointer(
              child: _TypePill(label: label, selected: false),
            ),
          ),
      ],
    );
  }
}

/// Полный список типа для выбранного чипа — сеткой на всю ширину колонки.
class _BrowseGrid extends StatelessWidget {
  const _BrowseGrid({required this.items});

  final List<BrowseItem> items;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        const double gap = 16;
        // Около 180: на телефоне это две колонки, а не одна гигантская
        // карточка на всю ширину, на десктопе — до шести.
        final int columns = ((constraints.maxWidth + gap) / 184)
            .floor()
            .clamp(1, 6);
        final double width =
            (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: 24,
          children: <Widget>[
            for (final BrowseItem item in items)
              SizedBox(
                width: width,
                child: _ShelfCard(item: item, width: width),
              ),
          ],
        );
      },
    );
  }
}

/// Заголовок секции: значок на тональной плашке, название и счётчик.
class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    required this.icon,
    required this.supporting,
    this.onSeeAll,
  });

  final String title;
  final IconData icon;
  final String supporting;
  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 12),
      child: Row(
        children: <Widget>[
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: scheme.tertiaryContainer,
              borderRadius: BorderRadius.circular(14),
            ),
            alignment: Alignment.center,
            child: Icon(icon, size: 22, color: scheme.onTertiaryContainer),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Semantics(
                  header: true,
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (supporting.isNotEmpty)
                  Text(
                    supporting,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          if (onSeeAll != null)
            TextButton(onPressed: onSeeAll, child: const Text('Все')),
        ],
      ),
    );
  }
}

/// Плашка типа: «Трек», «Альбом», «Исполнитель», «Плейлист».
class _TypePill extends StatelessWidget {
  const _TypePill({required this.label, required this.selected});

  final String label;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: selected
            ? scheme.primary
            : scheme.surface.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        maxLines: 1,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          fontWeight: FontWeight.w600,
          color: selected ? scheme.onPrimary : scheme.onSurface,
        ),
      ),
    );
  }
}

/// Подпись и тип элемента выдачи — для верхней карточки.
(String, String) _describe(BrowseItem item) {
  String join(List<String?> parts) => parts
      .whereType<String>()
      .where((String part) => part.trim().isNotEmpty)
      .join(' • ');

  switch (item) {
    case TrackItem(:final Track track):
      return (
        track.isVideo ? 'Клип' : 'Трек',
        join(<String?>[
          track.artistLine,
          track.duration > Duration.zero
              ? formatDuration(track.duration)
              : null,
        ]),
      );
    case AlbumItem(:final Album album):
      return (
        'Альбом',
        join(<String?>[
          album.artistLine,
          album.year,
          if (album.trackCount != null && album.trackCount! > 0)
            _count(album.trackCount!, const _Unit('трек', 'трека', 'треков')),
        ]),
      );
    case ArtistItem(:final Artist artist):
      return ('Исполнитель', join(<String?>[artist.subscribers]));
    case PlaylistItem(:final Playlist playlist):
      return (
        'Плейлист',
        join(<String?>[
          playlist.author,
          if (playlist.trackCount != null && playlist.trackCount! > 0)
            _count(
              playlist.trackCount!,
              const _Unit('трек', 'трека', 'треков'),
            ),
        ]),
      );
  }
}

/// Русские формы множественного числа для счётчика секции.
class _Unit {
  const _Unit(this.one, this.few, this.many);

  final String one;
  final String few;
  final String many;
}

String _count(int n, _Unit unit) {
  final int tail = n % 100;
  final int last = n % 10;
  final String word = (tail >= 11 && tail <= 14)
      ? unit.many
      : switch (last) {
          1 => unit.one,
          2 || 3 || 4 => unit.few,
          _ => unit.many,
        };
  return '$n $word';
}

/// Открывает меню элемента у кнопки «…».
void _openMenu(
  BuildContext context,
  WidgetRef ref,
  BrowseItem item,
  Offset position,
) {
  switch (item) {
    case TrackItem(:final Track track):
      unawaited(showTrackMenu(context, track, position: position));
    case AlbumItem(:final Album album):
      unawaited(showAlbumMenu(context, ref, album, position: position));
    case ArtistItem(:final Artist artist):
      unawaited(showArtistMenu(context, ref, artist, position: position));
    case PlaylistItem(:final Playlist playlist):
      // Клип без id страницы не имеет — для него меню трека, как в карточке.
      final String? videoId = playlist.id.isEmpty
          ? videoIdFromThumbnails(playlist.thumbnails)
          : null;
      if (videoId != null) {
        unawaited(
          showTrackMenu(
            context,
            Track(
              id: videoId,
              title: playlist.title,
              thumbnails: playlist.thumbnails,
            ),
            position: position,
          ),
        );
      } else if (playlist.id.isNotEmpty) {
        unawaited(
          showPlaylistMenu(context, ref, playlist, position: position),
        );
      }
  }
}

Offset _anchorOf(BuildContext context) {
  final RenderObject? box = context.findRenderObject();
  if (box is RenderBox && box.hasSize) {
    return box.localToGlobal(box.size.bottomLeft(Offset.zero));
  }
  return Offset.zero;
}
