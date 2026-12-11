import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/layout.dart';
import '../../data/models/models.dart';
import '../../state/catalog_providers.dart';
import '../../widgets/section_carousel.dart';
import '../../widgets/section_list.dart';
import '../common/navigation.dart';

/// «Быстрый набор» — мозаика плиток под шапкой главной.
///
/// Форма взята у `SpeedDialSection` и жанровых плиток ArchiveTune 16
/// (`HomeScreenComponents.kt:747-1098`, `MoodAndGenresScreen.kt:177-285`):
/// плитки двух-трёх высот, обложка или тональный градиент, подпись снизу.
///
/// Данные только те, что уже умеет источник: элементы секции «Быстрый выбор»
/// (в них есть обложка и переход в подборку) и названия настроений/жанров из
/// `moodCategories`. У настроений источник не отдаёт ни обложки, ни
/// `browseId`, поэтому такая плитка рисуется тональным градиентом и ведёт в
/// поиск по названию — как прежние чипы. Ничего не выдумываем: нет обоих
/// наборов — блок не показывается вовсе.
class HomeQuickSet extends ConsumerWidget {
  const HomeQuickSet({super.key, this.section});

  /// Секция «Быстрый выбор» из ленты (уже вынута `splitHomeTop`).
  final BrowseSection? section;

  /// Сколько элементов подборки и настроений брать максимум.
  static const int _maxItems = 6;
  static const int _maxMoods = 8;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bool compact = context.isCompactLayout;
    final List<String> moods =
        ref.watch(moodCategoriesProvider).value ?? const <String>[];
    final List<BrowseItem> items = section?.items ?? const <BrowseItem>[];

    final List<QuickTile> tiles = _buildTiles(
      context,
      ref,
      items,
      moods,
      compact: compact,
    );
    if (tiles.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(bottom: AppLayout.feedSectionGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SectionHeader(
            title: 'Быстрый набор',
            label: moods.isEmpty ? null : 'Настроения и жанры',
          ),
          QuickTileGrid(tiles: tiles),
        ],
      ),
    );
  }

  /// Складывает плитки: сначала две крупные из подборки, затем настроения,
  /// затем остаток подборки мелкими — так мозаика начинается с «обложек», а
  /// не с одинаковых текстовых прямоугольников.
  ///
  /// На телефоне набор короче: иначе мозаика занимала бы весь первый экран
  /// и до музыки пришлось бы прокручивать два раза.
  List<QuickTile> _buildTiles(
    BuildContext context,
    WidgetRef ref,
    List<BrowseItem> items,
    List<String> moods, {
    required bool compact,
  }) {
    final List<QuickTile> tiles = <QuickTile>[];
    int index = 0;
    final int maxItems = compact ? 3 : _maxItems;
    final int maxMoods = compact ? 4 : _maxMoods;

    for (; index < items.length && index < 2; index++) {
      tiles.add(_itemTile(context, ref, items[index], QuickTileSize.tall));
    }

    for (int i = 0; i < moods.length && i < maxMoods; i++) {
      final String title = moods[i];
      tiles.add(
        QuickTile(
          title: title,
          icon: Icons.explore_rounded,
          size: i % 5 == 0
              ? QuickTileSize.tall
              : (i.isEven ? QuickTileSize.medium : QuickTileSize.short),
          onTap: () => unawaited(AppRoutes.searchWithQuery(context, title)),
        ),
      );
    }

    for (; index < items.length && index < maxItems; index++) {
      tiles.add(
        _itemTile(
          context,
          ref,
          items[index],
          index.isEven ? QuickTileSize.medium : QuickTileSize.short,
        ),
      );
    }

    return tiles;
  }

  QuickTile _itemTile(
    BuildContext context,
    WidgetRef ref,
    BrowseItem item,
    QuickTileSize size,
  ) {
    return QuickTile(
      title: item.title,
      subtitle: _itemSubtitle(item),
      imageUrl: item.thumbnails.sized(512),
      icon: _itemIcon(item),
      size: size,
      onTap: () => unawaited(openBrowseItem(context, ref, item)),
    );
  }

  static String? _itemSubtitle(BrowseItem item) => switch (item) {
    TrackItem(:final Track track) => track.artistLine,
    AlbumItem(:final Album album) =>
      album.artistLine.isEmpty ? null : album.artistLine,
    PlaylistItem(:final Playlist playlist) => playlist.author,
    ArtistItem() => 'Исполнитель',
  };

  static IconData _itemIcon(BrowseItem item) => switch (item) {
    TrackItem() => Icons.play_arrow_rounded,
    AlbumItem() => Icons.album_rounded,
    ArtistItem() => Icons.person_rounded,
    PlaylistItem() => Icons.queue_music_rounded,
  };
}
