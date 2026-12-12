import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/layout.dart';
import '../../core/theme/material_shapes.dart';
import '../../data/models/models.dart';
import '../../data/sources/catalog_source.dart';
import '../../state/catalog_providers.dart';
import '../../widgets/async_views.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/expressive_refresh.dart';
import '../../widgets/horizontal_list.dart';
import '../../widgets/section_carousel.dart';
import '../../widgets/section_list.dart';
import '../common/navigation.dart';

/// Иконка вкладки раздела «Обзор».
///
/// ArchiveTune рисует вкладки обзора как `SearchDiscoveryTabs`
/// (ui/screens/search/SearchScreen.kt:342-387): значок плюс подпись. Набор
/// разделов в mOps свой, поэтому значки подобраны по смыслу раздела, как
/// `explore_outlined`/`auto_awesome` в оригинале.
IconData _exploreIcon(ExploreSection section) => switch (section) {
  ExploreSection.newReleases => Icons.new_releases_outlined,
  ExploreSection.charts => Icons.trending_up_rounded,
  ExploreSection.moods => Icons.explore_outlined,
  ExploreSection.podcasts => Icons.podcasts_rounded,
};

/// Короткое описание раздела под крупным заголовком.
///
/// Это подпись интерфейса, а не данные источника: она объясняет, что внутри,
/// и не подменяет собой ответ YouTube.
String _exploreLead(ExploreSection section) => switch (section) {
  ExploreSection.newReleases => 'Свежие альбомы и синглы недели',
  ExploreSection.charts => 'Что слушают прямо сейчас',
  ExploreSection.moods => 'Выберите настроение или жанр',
  ExploreSection.podcasts => 'Шоу и эпизоды YouTube Music',
};

/// Раздел «Обзор»: новые релизы, чарты, настроения и жанры.
///
/// Язык тот же, что у главной: крупный заголовок, ряд чипов-фильтров и
/// карусели с плитками. Вкладки переключаются чипами, как `ChipsRow` в
/// ArchiveTune, но свайп по содержимому сохранён: `TabBarView` остался.
class ExploreScreen extends ConsumerStatefulWidget {
  const ExploreScreen({super.key});

  @override
  ConsumerState<ExploreScreen> createState() => _ExploreScreenState();
}

class _ExploreScreenState extends ConsumerState<ExploreScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(
    length: ExploreSection.values.length,
    vsync: this,
  )..addListener(_onTabChanged);

  void _onTabChanged() {
    // Чипы должны следовать за свайпом, а не жить своей жизнью.
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _tabs
      ..removeListener(_onTabChanged)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        toolbarHeight: AppLayout.appBarHeight,
        title: Text(
          'Обзор',
          style: text.headlineSmall?.copyWith(
            fontWeight: FontWeight.w800,
            letterSpacing: -0.6,
          ),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(64),
          child: _ExploreChips(controller: _tabs),
        ),
      ),
      body: Stack(
        children: <Widget>[
          // ArchiveTune 16: мягкая тональная подсветка сверху, чтобы экран
          // не выглядел плоской заливкой.
          const Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: ReelTonalBackdrop(height: 420),
          ),
          TabBarView(
            controller: _tabs,
            children: <Widget>[
              for (final ExploreSection section in ExploreSection.values)
                _ExploreTab(section: section),
            ],
          ),
        ],
      ),
    );
  }
}

/// Ряд чипов-фильтров вместо подчёркнутого `TabBar`.
///
/// Высота 64 как у заголовка секции: чипы стоят на том же ритме, что и
/// заголовки каруселей ниже.
class _ExploreChips extends StatelessWidget {
  const _ExploreChips({required this.controller});

  final TabController controller;

  @override
  Widget build(BuildContext context) {
    final int selected = controller.index;
    return SizedBox(
      height: 64,
      child: HorizontalList(
        height: 64,
        padding: const EdgeInsets.fromLTRB(
          AppLayout.feedInset,
          10,
          AppLayout.feedInset,
          10,
        ),
        showScrollbar: false,
        separator: 8,
        itemCount: ExploreSection.values.length,
        itemBuilder: (BuildContext context, int index) {
          final ExploreSection section = ExploreSection.values[index];
          return Align(
            alignment: Alignment.center,
            child: _ExploreChip(
              label: section.label,
              icon: _exploreIcon(section),
              selected: index == selected,
              onTap: () => controller.animateTo(index),
            ),
          );
        },
      ),
    );
  }
}

class _ExploreChip extends StatefulWidget {
  const _ExploreChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_ExploreChip> createState() => _ExploreChipState();
}

class _ExploreChipState extends State<_ExploreChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Color background = widget.selected
        ? scheme.primary
        : _hovered
        ? scheme.primaryContainer
        : scheme.surfaceContainerHigh;
    final Color foreground = widget.selected
        ? scheme.onPrimary
        : _hovered
        ? scheme.onPrimaryContainer
        : scheme.onSurfaceVariant;

    return MouseRegion(
      onEnter: (PointerEnterEvent _) => setState(() => _hovered = true),
      onExit: (PointerExitEvent _) => setState(() => _hovered = false),
      child: SizedBox(
        height: 44,
        child: Material(
          color: background,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(widget.icon, size: 18, color: foreground),
                  const SizedBox(width: 8),
                  Text(
                    widget.label,
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: foreground,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ExploreTab extends ConsumerWidget {
  const _ExploreTab({required this.section});

  final ExploreSection section;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<BrowseSection>> sections = ref.watch(
      browseSectionProvider(section.browseId),
    );
    final bool moodsTab = section == ExploreSection.moods;
    final List<String> moods = moodsTab
        ? ref.watch(moodCategoriesProvider).value ?? const <String>[]
        : const <String>[];

    return sections.when(
      data: (List<BrowseSection> data) {
        final List<BrowseSection> visible = data
            .where((BrowseSection value) => value.items.isNotEmpty)
            .toList(growable: false);

        final Widget hero = _ExploreHero(section: section);
        final int moodLimit = context.isCompactLayout ? 6 : 12;
        final Widget? tiles = moods.isEmpty
            ? null
            : _ExploreMoodTiles(
                titles: moods.take(moodLimit).toList(growable: false),
              );

        if (visible.isEmpty && tiles == null) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              ContentWidth(
                child: SizedBox(width: double.infinity, child: hero),
              ),
              Expanded(
                child: EmptyState(
                  icon: Icons.category_outlined,
                  title: 'Раздел пуст',
                  subtitle:
                      'YouTube Music не вернул содержимое для этого раздела.',
                  action: FilledButton.tonal(
                    onPressed: () =>
                        ref.invalidate(browseSectionProvider(section.browseId)),
                    child: const Text('Повторить'),
                  ),
                ),
              ),
            ],
          );
        }

        final Widget header = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[hero, ?tiles],
        );

        if (visible.isEmpty) {
          // Настроения есть, а секций нет: показываем хотя бы плитки.
          return ListView(
            padding: const EdgeInsets.only(
              top: 8,
              bottom: AppLayout.floatingDockClearance,
            ),
            children: <Widget>[
              ContentWidth(
                child: SizedBox(width: double.infinity, child: header),
              ),
            ],
          );
        }

        return ExpressiveRefresh(
          onRefresh: () async {
            ref.invalidate(browseSectionProvider(section.browseId));
            await ref.read(browseSectionProvider(section.browseId).future);
          },
          child: SectionListView(
            sections: visible,
            padding: const EdgeInsets.only(top: 8),
            header: header,
            tracksAsCarousel: true,
            emptyPlaceholder: EmptyState(
              icon: Icons.category_outlined,
              title: 'Раздел пуст',
              subtitle: 'YouTube Music не вернул содержимое для этого раздела.',
              action: FilledButton.tonal(
                onPressed: () =>
                    ref.invalidate(browseSectionProvider(section.browseId)),
                child: const Text('Повторить'),
              ),
            ),
          ),
        );
      },
      loading: () => const SectionFeedSkeleton(
        rows: 3,
        showChips: false,
        showQuickTiles: false,
      ),
      error: (Object error, StackTrace _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          ContentWidth(
            child: SizedBox(
              width: double.infinity,
              child: _ExploreHero(section: section),
            ),
          ),
          Expanded(
            child: ErrorState(
              message: describeError(error),
              onRetry: () =>
                  ref.invalidate(browseSectionProvider(section.browseId)),
            ),
          ),
        ],
      ),
    );
  }
}

/// Крупная шапка раздела — как `NavigationTitle` в ArchiveTune 16, но с
/// пояснением: на десктопе экран не должен начинаться сразу с карточек.
class _ExploreHero extends StatelessWidget {
  const _ExploreHero({required this.section});

  final ExploreSection section;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppLayout.feedInset,
        12,
        AppLayout.feedInset,
        4,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            'YouTube Music',
            style: text.labelLarge?.copyWith(
              color: scheme.primary,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            section.label,
            style: text.headlineMedium?.copyWith(
              fontWeight: FontWeight.w800,
              letterSpacing: -0.8,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            _exploreLead(section),
            style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

/// Плитки настроений и жанров на вкладке «Настроения».
///
/// Данные — те же названия из `moodCategories`, что и в чипах главной.
/// Обложек и `browseId` источник не отдаёт, поэтому плитки тональные, а
/// нажатие открывает поиск по названию.
class _ExploreMoodTiles extends StatelessWidget {
  const _ExploreMoodTiles({required this.titles});

  final List<String> titles;

  @override
  Widget build(BuildContext context) {
    if (titles.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: AppLayout.feedSectionGap),
      child: QuickTileGrid(
        tiles: <QuickTile>[
          for (int i = 0; i < titles.length; i++)
            QuickTile(
              title: titles[i],
              icon: Icons.explore_rounded,
              // У настроений нет обложек — для «Обзора» оставляем тональную
              // подложку; «Быстрый набор» этот режим не использует.
              tonal: true,
              onTap: () => AppRoutes.searchWithQuery(context, titles[i]),
            ),
        ],
      ),
    );
  }
}
