import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/layout.dart';
import '../../core/theme/material_shapes.dart';
import '../../data/models/models.dart';
import '../../state/auth_controller.dart';
import '../../state/catalog_providers.dart';
import '../../widgets/app_progress.dart';
import '../../widgets/horizontal_list.dart';
import '../../widgets/async_views.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/section_carousel.dart';
import '../../widgets/section_list.dart';
import '../../widgets/staggered_entrance.dart';
import '../common/navigation.dart';
import 'home_sections.dart';
import 'quick_set.dart';

/// Главная страница.
///
/// Форма взята у ArchiveTune 16: тональный градиент под шапкой, ряд чипов,
/// «Слушать снова» каруселью, мозаика «Быстрого набора», затем секции в
/// порядке из спецификации. Все секции — один и тот же [SectionCarousel]:
/// одинаковые карточки, отступы, снап и стрелки. Заголовок страницы не
/// дублирует приветствие: имя пользователя показывается только в аватаре.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<BrowseSection>> base = ref.watch(
      homeSectionsProvider,
    );
    // Догруженные секции и признак «идёт догрузка». Пока контроллер не готов,
    // берём пустое состояние: оно ничего не ломает.
    final HomeFeedState more =
        ref.watch(homeFeedProvider).value ?? const HomeFeedState();

    return Scaffold(
      appBar: AppBar(
        // Логотип вместо слова «Главная»: раздел и так виден в навигации.
        automaticallyImplyLeading: false,
        // Высота шапки — по спецификации (64), а не стандартные 56.
        toolbarHeight: AppLayout.appBarHeight,
        title: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            // Панель иногда отдаёт заголовку совсем узкий слот (когда справа
            // много действий) — тогда бейдж просто скрываем, чтобы не ловить
            // overflow.
            if (constraints.maxWidth < 44) return const SizedBox.shrink();
            final bool showTitle = constraints.maxWidth > 110;
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const ReelMorphBadge(
                  size: 30,
                  inactiveGlyph: ReelGlyph.cookie9Sided,
                  activeGlyph: ReelGlyph.clover4Leaf,
                  child: Icon(Icons.graphic_eq),
                ),
                if (showTitle) ...<Widget>[
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      'mOps',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.4,
                      ),
                    ),
                  ),
                ],
              ],
            );
          },
        ),
        actions: const <Widget>[_HomeActions()],
      ),
      body: Stack(
        children: <Widget>[
          // Градиент лежит под содержимым и не ловит нажатия.
          const Positioned(top: 0, left: 0, right: 0, child: _ToneGradient()),
          base.when(
            data: (List<BrowseSection> data) {
              // Верхние блоки («Слушать снова», «Быстрый выбор») вынимаются из
              // ленты, чтобы не стоять дважды. Остальное — как раньше.
              final HomeTopBlocks top = splitHomeTop(data);
              // К порядку ArchiveTune приводим только первую порцию:
              // догруженные секции идут в порядке ответа. Иначе при подгрузке
              // секция с высоким приоритетом вставилась бы в середину и лента
              // дёрнулась бы у пользователя под руками.
              final List<BrowseSection> sections = <BrowseSection>[
                ...top.sections,
                ...more.sections,
              ];
              return RefreshIndicator(
                onRefresh: () async {
                  ref.invalidate(homeSectionsProvider);
                  await ref.read(homeSectionsProvider.future);
                  // Накопленные порции тоже сбрасываем: лента собирается заново.
                  await ref.read(homeFeedProvider.future);
                },
                child: NotificationListener<ScrollNotification>(
                  // Догружаем, когда до конца остаётся примерно экран.
                  onNotification: (ScrollNotification notification) =>
                      _loadMoreNearEnd(notification, ref, !more.finished),
                  child: SectionListView(
                    sections: sections,
                    // Отступ сверху — внутри экрана, а не у шапки: так шапка
                    // остаётся своей высоты, а лента не прилипает к ней.
                    padding: const EdgeInsets.only(top: 8),
                    header: _HomeHeader(top: top),
                    // Главная — полки, как в ArchiveTune 16: даже трековые
                    // секции идут каруселью, а не длинным списком.
                    tracksAsCarousel: true,
                    // Индикатор догрузки — нижним элементом ленты, как
                    // `home_loading_more` в `HomeContent` (HomeScreen.kt:637-653).
                    footer: more.loadingMore
                        ? const _LoadingMoreFooter()
                        : null,
                    emptyPlaceholder: EmptyState(
                      icon: Icons.music_note_outlined,
                      // Как `HomeStatePane` (HomeScreen.kt:190-197): значок,
                      // сообщение и кнопка повтора — отдельной строки-подписи
                      // в оригинале нет.
                      title: 'Не найдено результатов',
                      action: FilledButton.tonal(
                        onPressed: () => ref.invalidate(homeSectionsProvider),
                        child: const Text('Повторить'),
                      ),
                    ),
                  ),
                ),
              );
            },
            loading: () => const SectionFeedSkeleton(),
            error: (Object error, StackTrace _) => ErrorState(
              message: describeError(error),
              onRetry: () => ref.invalidate(homeSectionsProvider),
            ),
          ),
        ],
      ),
    );
  }
}

/// Догружает ленту, когда до конца остаётся примерно экран.
///
/// Слушаем уведомления прокрутки: вертикальные идут от самой ленты,
/// горизонтальные — от каруселей и строки настроений, их пропускаем.
/// Уведомления о смене размеров сюда не приходят, поэтому при первом
/// построении догрузка сама не запускается — только при прокрутке.
bool _loadMoreNearEnd(
  ScrollNotification notification,
  WidgetRef ref,
  bool hasMore,
) {
  if (!hasMore) return false;

  final ScrollMetrics metrics = notification.metrics;
  final AxisDirection direction = metrics.axisDirection;
  final bool vertical =
      direction == AxisDirection.up || direction == AxisDirection.down;
  if (!vertical) return false;

  if (metrics.extentAfter <= metrics.viewportDimension) {
    ref.read(homeFeedProvider.notifier).loadMore();
  }
  // false — не перехватываем: уведомления нужны и RefreshIndicator.
  return false;
}

/// Индикатор догрузки главной — нижний элемент ленты.
///
/// Как `home_loading_more` в `HomeContent` (`HomeScreen.kt:637-653`): блок на
/// всю ширину с отступом 32 по кругу и центрированным `LoadingIndicator`.
class _LoadingMoreFooter extends StatelessWidget {
  const _LoadingMoreFooter();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.all(32),
      child: Center(child: AppProgress()),
    );
  }
}

/// Тональный градиент фона экрана из спецификации ArchiveTune.
///
/// Высота 520, два радиальных пятна `primaryContainer` и `tertiaryContainer`
/// (AlphaBackdrop в `HomeContent`, HomeScreen.kt:325-353). Градиент задаёт
/// «объём» шапки и гаснет раньше, чем начинаются подписи карточек.
class _ToneGradient extends StatelessWidget {
  const _ToneGradient();

  @override
  Widget build(BuildContext context) {
    return const ReelTonalBackdrop(height: 520);
  }
}

/// Кнопки в шапке: аватар аккаунта, новые релизы, настройки.
///
/// Настройки показываются только в узкой раскладке — на широкой они живут
/// в боковой навигации, и дублировать их не нужно.
class _HomeActions extends ConsumerWidget {
  const _HomeActions();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bool compact = context.isCompactLayout;
    // Следим только за тем, что влияет на вид кнопки: вход и ссылку аватара.
    final (bool signedIn, String? avatarUrl) = ref.watch(
      authControllerProvider.select(
        (AuthState s) => (s.isSignedIn, s.session?.avatarUrl),
      ),
    );

    return Row(
      children: <Widget>[
        _AccountButton(signedIn: signedIn, avatarUrl: avatarUrl),
        if (compact) ...<Widget>[
          const SizedBox(width: 8),
          IconButton.filledTonal(
            tooltip: 'Настройки',
            icon: const Icon(Icons.settings_outlined, size: 20),
            onPressed: () => AppRoutes.settings(context),
          ),
        ],
        const SizedBox(width: 8),
      ],
    );
  }
}

/// Кнопка аккаунта: аватар из сессии, а если его нет — прежняя иконка.
///
/// Аватар тянем через кэш (`CachedNetworkImageProvider`), как и обложки:
/// без него при каждом открытии главной картинка грузилась бы заново.
class _AccountButton extends StatelessWidget {
  const _AccountButton({required this.signedIn, required this.avatarUrl});

  final bool signedIn;
  final String? avatarUrl;

  @override
  Widget build(BuildContext context) {
    final String? url = avatarUrl;
    if (url == null || url.isEmpty) {
      return IconButton.filledTonal(
        tooltip: signedIn ? 'Аккаунт' : 'Войти',
        icon: Icon(
          signedIn ? Icons.account_circle : Icons.login_outlined,
          size: 20,
        ),
        onPressed: () => AppRoutes.account(context),
      );
    }

    return IconButton(
      tooltip: 'Аккаунт',
      onPressed: () => AppRoutes.account(context),
      // Круглая обрезка: у аватара Google своя форма, а в шапке нужен круг.
      icon: ClipOval(
        child: Image(
          image: CachedNetworkImageProvider(url),
          width: 32,
          height: 32,
          fit: BoxFit.cover,
          // Битый аватар не должен оставлять пустое место — показываем иконку.
          errorBuilder: (
            BuildContext context,
            Object error,
            StackTrace? stackTrace,
          ) => const Icon(Icons.account_circle, size: 24),
        ),
      ),
    );
  }
}

/// Верхние блоки главной: чипы категорий, «Слушать снова» и «Быстрый набор».
///
/// Все три блока появляются только при реальных данных: чипы и плитки — из
/// раздела «Настроения и жанры» и секции «Быстрый выбор» YouTube, полка — из
/// секций главной. Чего разбор не отдал, того на экране нет.
class _HomeHeader extends StatelessWidget {
  const _HomeHeader({required this.top});

  final HomeTopBlocks top;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const StaggeredEntrance(index: 0, child: _CategoryChips()),
        if (top.listenAgain != null)
          StaggeredEntrance(
            index: 1,
            child: _ListenAgainCarousel(section: top.listenAgain!),
          ),
        StaggeredEntrance(
          index: 2,
          child: HomeQuickSet(section: top.quickPicks),
        ),
      ],
    );
  }
}

/// Чипы категорий — быстрые фильтры поиска.
///
/// Подписи — реальные названия из раздела «Настроения и жанры» YouTube Music
/// (`CatalogSource.moodCategories`), а не заданный в коде список: чего каталог
/// не вернул, того на экране нет.
class _CategoryChips extends ConsumerWidget {
  const _CategoryChips();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Пока список грузится или не пришёл — ряда нет: подставлять выдуманные
    // подписи нельзя.
    final List<String> categories =
        ref.watch(moodCategoriesProvider).value ?? const <String>[];
    if (categories.isEmpty) return const SizedBox.shrink();

    return HorizontalList(
      // Высота ряда как в `HomeCategoryChips`: `heightIn(min = 68.dp)`,
      // сами чипы — 40 по высоте плитки быстрого набора.
      height: 64,
      padding: const EdgeInsets.fromLTRB(
        AppLayout.feedInset,
        10,
        AppLayout.feedInset,
        10,
      ),
      showScrollbar: false,
      separator: 8,
      itemCount: categories.length,
      itemBuilder: (BuildContext context, int index) {
        final String label = categories[index];
        return Align(
          alignment: Alignment.center,
          child: _CategoryChip(
            label: label,
            onTap: () => _openCategory(context, label),
          ),
        );
      },
    );
  }

  void _openCategory(BuildContext context, String label) {
    // Отдельного экрана для настроений нет, а содержимое категории YouTube
    // открывает по `params` из кнопки раздела — перехода с параметрами в
    // приложении нет. Поэтому чип открывает поиск по названию, как и раньше.
    AppRoutes.searchWithQuery(context, label);
  }
}

/// Полка «Слушать снова» — карточки недавно слушавшегося.
///
/// Секцию берём у YouTube как есть (`splitHomeTop`): локальной истории в
/// проекте пока нет. Заголовок — родной заголовок секции, без переименования.
class _ListenAgainCarousel extends ConsumerWidget {
  const _ListenAgainCarousel({required this.section});

  final BrowseSection section;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SectionCarousel(
      section: section,
      onItemTap: (BrowseItem item) => openBrowseItem(context, ref, item),
      onItemPlay: (BrowseItem item) =>
          playBrowseItem(context, ref, item, playContext: tracksOf(section)),
    );
  }
}

/// Чип категории — невыбранный `FilterChip` из `HomeCategoryChips`
/// (HomeScreenComponents.kt:157-193), но крупнее: 40 вместо 32.
///
/// Высота 40 и скругление 20 совпадают с плитками быстрого набора по «весу»:
/// ряд чипов не выглядит служебной строкой под мозаикой. Фон
/// `surfaceContainerHigh`, подпись `onSurfaceVariant`; ведущего значка нет —
/// чип не фильтрует, а открывает поиск.
class _CategoryChip extends StatefulWidget {
  const _CategoryChip({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  State<_CategoryChip> createState() => _CategoryChipState();
}

class _CategoryChipState extends State<_CategoryChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return MouseRegion(
      onEnter: (PointerEnterEvent _) => setState(() => _hovered = true),
      onExit: (PointerExitEvent _) => setState(() => _hovered = false),
      child: SizedBox(
        height: 40,
        child: Material(
          color: _hovered
              ? scheme.primaryContainer
              : scheme.surfaceContainerHigh,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Center(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: _hovered
                        ? scheme.onPrimaryContainer
                        : scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
