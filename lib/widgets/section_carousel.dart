import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme/layout.dart';
import '../core/theme/motion.dart';
import '../data/models/models.dart';
import 'artwork.dart';
import 'media_card.dart';
import 'track_menu.dart';

/// Высота карточки карусели: обложка, одна строка названия и две строки
/// подписи.
///
/// Считается от масштаба текста, а не берётся фиксированной: при системном
/// увеличении шрифта подпись не должна обрезаться. Отсюда и единая высота у
/// всех каруселей — лента не «дышит» при переходе от секции к секции.
double sectionCardHeight(BuildContext context, double cardWidth) {
  final double scale = MediaQuery.textScalerOf(context).scale(1.0);
  return cardWidth + 16 + 64 * scale;
}

/// Заголовок секции — порт `HomeSectionHeader` из ArchiveTune 16.1
/// (`HomeScreenComponents.kt:197-254`): надпись-ярлык акцентным цветом,
/// крупное название `headlineSmall` и действия справа.
///
/// Заголовок не рисует сам себя «внутри» ленты: он вынесен отдельным виджетом,
/// чтобы карусели, плитки и скелетоны стояли на одном ритме и одном кегле.
class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.label,
    this.onTap,
    this.actions = const <Widget>[],
    this.padding = const EdgeInsets.fromLTRB(AppLayout.feedInset, 8, 12, 8),
  });

  final String title;

  /// Вторая, мелкая строка над названием (`label` в оригинале).
  final String? label;
  final VoidCallback? onTap;
  final List<Widget> actions;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final ColorScheme scheme = Theme.of(context).colorScheme;

    final Widget caption = Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (label != null && label!.isNotEmpty)
          Text(
            label!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: text.labelLarge?.copyWith(
              color: scheme.primary,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.4,
            ),
          ),
        Text(
          title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: text.headlineSmall?.copyWith(
            fontWeight: FontWeight.w800,
            letterSpacing: -0.6,
            color: scheme.onSurface,
          ),
        ),
      ],
    );

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: AppLayout.feedHeaderHeight),
      child: Padding(
        padding: padding,
        child: Row(
          children: <Widget>[
            Expanded(
              child: Semantics(
                header: true,
                child: onTap == null
                    ? caption
                    : InkWell(
                        onTap: onTap,
                        borderRadius: BorderRadius.circular(AppLayout.radiusS),
                        child: caption,
                      ),
              ),
            ),
            for (final Widget action in actions) ...<Widget>[
              const SizedBox(width: 8),
              action,
            ],
          ],
        ),
      ),
    );
  }
}

/// Кнопка «слушать всё» в заголовке секции.
///
/// Тональная, а не текстовая: в ArchiveTune 16 действие заголовка — круглая
/// `FilledTonalIconButton`. Подпись оставляем, потому что у нас это не
/// «открыть раздел», а запуск очереди, и догадаться по одной иконке нельзя.
class SectionPlayButton extends StatelessWidget {
  const SectionPlayButton({
    super.key,
    required this.onPressed,
    this.label = 'Слушать все',
    this.icon = Icons.play_arrow_rounded,
  });

  final VoidCallback onPressed;
  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final bool compact = context.isCompactLayout;
    if (compact) {
      return IconButton.filledTonal(
        tooltip: label,
        onPressed: onPressed,
        icon: Icon(icon, size: 20),
      );
    }
    return FilledButton.tonalIcon(
      onPressed: onPressed,
      icon: Icon(icon, size: 18),
      label: Text(label),
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: 16),
      ),
    );
  }
}

/// Секция-карусель: заголовок и горизонтальная лента карточек одного размера.
///
/// Единственная карусель приложения: главная, обзор и поиск строят ленты
/// только через неё. Лента прилипает к шагу карточки, на десктопе показывает
/// стрелки при наведении, а карточки получают hover-состояние.
class SectionCarousel extends StatelessWidget {
  const SectionCarousel({
    super.key,
    required this.section,
    required this.onItemTap,
    this.onItemPlay,
    this.onPlayAll,
    this.playAllLabel = 'Слушать все',
    this.actions = const <Widget>[],
  });

  final BrowseSection section;

  /// Открыть страницу элемента — нажатие на подпись.
  final void Function(BrowseItem item) onItemTap;

  /// Запустить элемент — нажатие на обложку. `null` — обложка открывает
  /// страницу, как и подпись.
  final void Function(BrowseItem item)? onItemPlay;

  /// Запуск всей секции (только у секций из треков).
  final VoidCallback? onPlayAll;
  final String playAllLabel;

  /// Дополнительные действия заголовка — например, «Показать все».
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    if (section.items.isEmpty) return const SizedBox.shrink();

    final double cardWidth = AppLayout.isCompact(context.layoutWidth)
        ? AppLayout.carouselCardWidthCompact
        : AppLayout.carouselCardWidth;

    return Padding(
      // Низ, а не верх: у последней секции не остаётся висящей пустоты.
      padding: const EdgeInsets.only(bottom: AppLayout.feedSectionGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SectionHeader(
            title: section.title,
            label: section.subtitle,
            actions: <Widget>[
              ...actions,
              if (onPlayAll != null)
                SectionPlayButton(onPressed: onPlayAll!, label: playAllLabel),
            ],
          ),
          CarouselShelf(
            itemWidth: cardWidth,
            height: sectionCardHeight(context, cardWidth),
            itemCount: section.items.length,
            itemBuilder: (BuildContext context, int index) {
              final BrowseItem item = section.items[index];
              final Widget card = BrowseItemCard(
                item: item,
                width: cardWidth,
                // У исполнителя обложка открывает страницу, а не играет.
                onPlay: item is ArtistItem || onItemPlay == null
                    ? null
                    : (BrowseItem value) => onItemPlay!(value),
                onTap: onItemTap,
              );
              // Долгое нажатие по карточке трека — то же меню, что в списке.
              if (item is TrackItem) {
                return GestureDetector(
                  onLongPress: () =>
                      unawaited(showTrackMenu(context, item.track)),
                  child: card,
                );
              }
              return card;
            },
          ),
        ],
      ),
    );
  }
}

/// Горизонтальная лента с прилипанием к шагу карточки.
///
/// Умеет то, чего не хватало прежним лентам: снап после жеста и колеса,
/// страничные стрелки на десктопе и появление стрелок только при наведении.
/// Вертикальное колесо намеренно не перехватывается — страница под лентой
/// должна листаться.
class CarouselShelf extends StatefulWidget {
  const CarouselShelf({
    super.key,
    required this.itemWidth,
    required this.height,
    required this.itemCount,
    required this.itemBuilder,
    this.gap = AppLayout.carouselCardGap,
    this.padding = const EdgeInsets.symmetric(horizontal: AppLayout.feedInset),
    this.showArrows = true,
  });

  final double itemWidth;

  /// Высота ленты: карточки одной высоты, поэтому лента не прыгает.
  final double height;
  final int itemCount;
  final Widget Function(BuildContext context, int index) itemBuilder;
  final double gap;
  final EdgeInsets padding;
  final bool showArrows;

  @override
  State<CarouselShelf> createState() => _CarouselShelfState();
}

class _CarouselShelfState extends State<CarouselShelf> {
  /// Полпикселя: край считается достигнутым при дробной прокрутке.
  static const double _edge = 0.5;

  final ScrollController _controller = ScrollController();

  bool _hovered = false;
  bool _scrollable = false;
  bool _canBack = false;
  bool _canForward = false;

  double get _step => widget.itemWidth + widget.gap;

  bool get _desktop {
    final bool touchFirst =
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    return !touchFirst &&
        !AppLayout.isCompact(MediaQuery.sizeOf(context).width);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _setHovered(bool value) {
    if (_hovered == value) return;
    setState(() => _hovered = value);
  }

  void _updateMetrics(ScrollMetrics metrics) {
    final bool scrollable = metrics.maxScrollExtent > _edge;
    final bool back =
        scrollable && metrics.pixels > metrics.minScrollExtent + _edge;
    final bool forward =
        scrollable && metrics.pixels < metrics.maxScrollExtent - _edge;
    if (scrollable == _scrollable &&
        back == _canBack &&
        forward == _canForward) {
      return;
    }
    setState(() {
      _scrollable = scrollable;
      _canBack = back;
      _canForward = forward;
    });
  }

  /// Текущее состояние прокрутки прямо из позиции, а не из последней
  /// нотификации: к моменту наведения контроллер уже привязан, и стрелка не
  /// должна ждать первого события прокрутки.
  ({bool scrollable, bool back, bool forward}) _liveMetrics() {
    if (!_controller.hasClients) {
      return (scrollable: false, back: false, forward: false);
    }
    final ScrollPosition position = _controller.position;
    final bool scrollable = position.maxScrollExtent > _edge;
    return (
      scrollable: scrollable,
      back: scrollable && position.pixels > position.minScrollExtent + _edge,
      forward: scrollable && position.pixels < position.maxScrollExtent - _edge,
    );
  }

  bool _onMetrics(ScrollMetricsNotification notification) {
    _updateMetrics(notification.metrics);
    return false;
  }

  bool _onScroll(ScrollNotification notification) {
    _updateMetrics(notification.metrics);
    return false;
  }

  /// Листает на страницу — столько карточек, сколько видно целиком.
  void _page(bool forward) {
    if (!_controller.hasClients) return;
    final ScrollPosition position = _controller.position;
    final int perPage = math.max(
      1,
      (position.viewportDimension / _step).floor(),
    );
    final double delta = perPage * _step * (forward ? 1 : -1);
    final double target = (position.pixels + delta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    final MotionTransition motion = AppMotion.elementMove;
    _controller.animateTo(
      target,
      duration: motion.duration,
      curve: motion.curve,
    );
  }

  /// Shift+колесо и горизонтальное колесо листают ленту.
  ///
  /// Обычное вертикальное колесо не трогаем: событие должно дойти до страницы,
  /// иначе она «застревает» над каруселью.
  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    if (!_controller.hasClients) return;
    final bool horizontal =
        event.scrollDelta.dx.abs() > event.scrollDelta.dy.abs();
    if (!horizontal && !HardwareKeyboard.instance.isShiftPressed) return;

    final double delta = horizontal
        ? (event.scrollDelta.dx != 0
              ? event.scrollDelta.dx
              : event.scrollDelta.dy)
        : event.scrollDelta.dy;
    if (delta == 0) return;

    final ScrollPosition position = _controller.position;
    final bool canScroll = delta > 0
        ? position.pixels < position.maxScrollExtent - _edge
        : position.pixels > position.minScrollExtent + _edge;
    // У края событие не забираем: пусть страница листается дальше.
    if (!canScroll) return;

    GestureBinding.instance.pointerSignalResolver.register(event, (
      PointerSignalEvent event,
    ) {
      if (!_controller.hasClients) return;
      _controller.position.pointerScroll(delta);
    });
  }

  @override
  Widget build(BuildContext context) {
    final bool desktop = _desktop;

    return SizedBox(
      height: widget.height,
      child: MouseRegion(
        onExit: (PointerExitEvent _) => _setHovered(false),
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerHover: (PointerHoverEvent _) => _setHovered(true),
          onPointerSignal: _handlePointerSignal,
          child: Stack(
            children: <Widget>[
              NotificationListener<ScrollMetricsNotification>(
                onNotification: _onMetrics,
                child: NotificationListener<ScrollNotification>(
                  onNotification: _onScroll,
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(context).copyWith(
                      dragDevices: <PointerDeviceKind>{
                        PointerDeviceKind.touch,
                        PointerDeviceKind.mouse,
                        PointerDeviceKind.trackpad,
                        PointerDeviceKind.stylus,
                      },
                    ),
                    child: ListView.separated(
                      controller: _controller,
                      scrollDirection: Axis.horizontal,
                      physics: _SnapStepPhysics(step: _step),
                      padding: widget.padding,
                      itemCount: widget.itemCount,
                      separatorBuilder: (BuildContext context, int _) =>
                          SizedBox(width: widget.gap),
                      itemBuilder: widget.itemBuilder,
                    ),
                  ),
                ),
              ),
              if (desktop && widget.showArrows) ...<Widget>[
                _arrow(context, forward: false),
                _arrow(context, forward: true),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _arrow(BuildContext context, {required bool forward}) {
    final ({bool scrollable, bool back, bool forward}) metrics = _liveMetrics();
    final bool visible =
        _hovered &&
        metrics.scrollable &&
        (forward ? metrics.forward : metrics.back);
    final MotionTransition fade = AppMotion.hoverFade;
    return Positioned(
      left: forward ? null : 6,
      right: forward ? 6 : null,
      // Стрелка стоит по центру обложки, а не всей карточки: подпись под
      // обложкой остаётся открытой.
      top: math.max(0, (widget.itemWidth - AppLayout.carouselArrowSize) / 2),
      child: IgnorePointer(
        ignoring: !visible,
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: fade.duration,
          curve: fade.curve,
          child: _ShelfArrow(forward: forward, onTap: () => _page(forward)),
        ),
      ),
    );
  }
}

/// Физика ленты: любое движение заканчивается на границе карточки.
///
/// Это `PageScrollPhysics` для шага карточки, а не окна. Работает и для жеста,
/// и для колеса (`pointerScroll` тоже уходит в ballistic-симуляцию), поэтому
/// отдельный таймер-снап не нужен. При броске в сторону сдвигаемся на полшага
/// перед округлением — иначе сильный флинг возвращался бы назад.
class _SnapStepPhysics extends ScrollPhysics {
  const _SnapStepPhysics({required this.step, super.parent});

  final double step;

  @override
  _SnapStepPhysics applyTo(ScrollPhysics? ancestor) =>
      _SnapStepPhysics(step: step, parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    // За границами и без размеров содержимого отдаём решение родителю.
    if (position.outOfRange || !position.hasContentDimensions) {
      return super.createBallisticSimulation(position, velocity);
    }

    double page = position.pixels / step;
    final Tolerance limit = toleranceFor(position);
    if (velocity > limit.velocity) {
      page += 0.5;
    } else if (velocity < -limit.velocity) {
      page -= 0.5;
    }
    final double target = (page.roundToDouble() * step).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );

    if ((target - position.pixels).abs() < 0.5 &&
        velocity.abs() < limit.velocity) {
      return null;
    }

    return ScrollSpringSimulation(
      SpringDescription.withDampingRatio(mass: 1, stiffness: 320, ratio: 0.9),
      position.pixels,
      target,
      velocity,
      tolerance: limit,
    );
  }
}

/// Круглая стрелка ленты.
class _ShelfArrow extends StatelessWidget {
  const _ShelfArrow({required this.forward, required this.onTap});

  final bool forward;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: scheme.shadow.withValues(alpha: 0.22),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Material(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.94),
        elevation: 1,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: IconButton(
          tooltip: forward ? 'Прокрутить вправо' : 'Прокрутить влево',
          onPressed: onTap,
          iconSize: 22,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(
            width: AppLayout.carouselArrowSize,
            height: AppLayout.carouselArrowSize,
          ),
          icon: Icon(
            forward ? Icons.chevron_right_rounded : Icons.chevron_left_rounded,
            color: scheme.onSurface,
          ),
        ),
      ),
    );
  }
}

/// Данные квадратной плитки: обложка, название и действие.
///
/// Плитка повторяет `SpeedDialGridItem`: квадрат, обложка на всю площадь,
/// нижний скрим, одна строка названия. Справа — шеврон перехода (альбом) или
/// кнопка Play (трек).
@immutable
class QuickTile {
  const QuickTile({
    required this.title,
    required this.onTap,
    this.imageUrl,
    this.imageFallbacks = const <String>[],
    this.icon = Icons.music_note_rounded,
    this.tonal = false,
    this.showChevron = false,
    this.onPlay,
    this.onSecondaryTap,
  });

  final String title;
  final String? imageUrl;

  /// Запасные ссылки обложки (например, меньший класс превью YouTube).
  final List<String> imageFallbacks;
  final IconData icon;

  /// Тональная подложка вместо обложки — только для настроений в «Обзоре»,
  /// у которых источник не отдаёт картинку. В «Быстром наборе» не используется:
  /// там без обложки показывается обычная заглушка на `surfaceContainerHigh`.
  final bool tonal;

  /// Шеврон «перейти» справа от названия — у альбома.
  final bool showChevron;

  /// Запуск по круглой кнопке; `null` — кнопка не показывается.
  final VoidCallback? onPlay;

  /// Правая кнопка мыши — контекстное меню (у трека).
  final void Function(Offset globalPosition)? onSecondaryTap;

  final VoidCallback onTap;
}

/// Квадратная сетка плиток: колонки по ширине, только полные ряды, без дыр.
///
/// Как `SpeedDialSection` в ArchiveTune: плитка 1:1, зазор 12, до шести
/// колонок. Рядов не больше двух на десктопе и четырёх на узком окне. Лишние
/// плитки отбрасываются, чтобы последний ряд был полным: у квадратной сетки
/// низ тогда всегда на одной линии.
class QuickTileGrid extends StatelessWidget {
  const QuickTileGrid({
    super.key,
    required this.tiles,
    this.padding = const EdgeInsets.symmetric(horizontal: AppLayout.feedInset),
  });

  final List<QuickTile> tiles;
  final EdgeInsets padding;

  /// Геометрия квадратной сетки под доступную ширину.
  ///
  /// [count] — сколько плиток есть; по нему подбирается число полных рядов
  /// (и, если данных совсем мало, число колонок). `null` — скелетон, он
  /// рисует полную сетку.
  static ({int columns, int rows, double tileWidth}) _geometry(
    double available,
    int maxRows, {
    int? count,
  }) {
    const double gap = AppLayout.quickTileGap;
    final int natural = math.max(
      2,
      math.min(
        6,
        ((available + gap) / (AppLayout.quickTileMinColumn + gap)).floor(),
      ),
    );
    int columns = natural;
    if (count != null && count < columns) {
      columns = math.max(2, count);
    }
    final int rows = count == null
        ? maxRows
        : math.min(maxRows, math.max(1, count ~/ columns));
    final double tileWidth = math.max(
      0,
      math.min(
        (available - gap * (columns - 1)) / columns,
        AppLayout.quickTileMaxColumn,
      ),
    );
    return (columns: columns, rows: rows, tileWidth: tileWidth);
  }

  @override
  Widget build(BuildContext context) {
    if (tiles.isEmpty) return const SizedBox.shrink();

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double available = math.max(
          0,
          constraints.maxWidth - padding.horizontal,
        );
        if (available <= 0) return const SizedBox.shrink();
        const double gap = AppLayout.quickTileGap;

        // Одна плитка — просто один квадрат, без пустых колонок рядом.
        if (tiles.length == 1) {
          final double side = math.min(available, AppLayout.quickTileMaxColumn);
          return Padding(
            padding: padding,
            child: SizedBox.square(
              dimension: side,
              child: QuickTileCard(tile: tiles.first, width: side),
            ),
          );
        }

        final bool compact = context.isCompactLayout || available < 620;
        final ({int columns, int rows, double tileWidth}) geometry = _geometry(
          available,
          compact ? 4 : 2,
          count: tiles.length,
        );
        final int shown = math.min(
          tiles.length,
          geometry.columns * geometry.rows,
        );
        final List<QuickTile> used = tiles.take(shown).toList(growable: false);

        return Padding(
          padding: padding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              for (int row = 0; row < geometry.rows; row++) ...<Widget>[
                if (row > 0) const SizedBox(height: gap),
                Row(
                  children: <Widget>[
                    for (
                      int column = 0;
                      column < geometry.columns;
                      column++
                    ) ...<Widget>[
                      if (column > 0) const SizedBox(width: gap),
                      SizedBox.square(
                        dimension: geometry.tileWidth,
                        child: row * geometry.columns + column < shown
                            ? QuickTileCard(
                                tile: used[row * geometry.columns + column],
                                width: geometry.tileWidth,
                              )
                            : null,
                      ),
                    ],
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// Квадратная плитка «Быстрого набора»: обложка на всю площадь, нижний скрим,
/// одна строка названия и действие справа (шеврон или Play).
class QuickTileCard extends StatefulWidget {
  const QuickTileCard({super.key, required this.tile, required this.width});

  final QuickTile tile;

  /// Сторона квадрата.
  final double width;

  @override
  State<QuickTileCard> createState() => _QuickTileCardState();
}

class _QuickTileCardState extends State<QuickTileCard> {
  bool _hovered = false;

  void _setHovered(bool value) {
    if (_hovered == value) return;
    setState(() => _hovered = value);
  }

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final QuickTile tile = widget.tile;
    final double side = widget.width;
    final bool hasImage = tile.imageUrl != null && tile.imageUrl!.isNotEmpty;
    final MotionTransition motion = AppMotion.elementMove;

    // Тональная подложка — только для настроений в «Обзоре», где обложки нет
    // по данным. В «Быстром наборе» при отсутствии картинки будет обычная
    // заглушка на surfaceContainerHigh, без цветного градиента.
    final int tone = tile.title.hashCode.abs() % 3;
    final Color accent = switch (tone) {
      0 => scheme.primary,
      1 => scheme.tertiary,
      _ => scheme.secondary,
    };
    final List<Color> tones = <Color>[
      Color.lerp(accent, scheme.surface, 0.35)!,
      Color.lerp(accent, scheme.scrim, 0.55)!,
    ];

    return MouseRegion(
      onEnter: (PointerEnterEvent _) => _setHovered(true),
      onExit: (PointerExitEvent _) => _setHovered(false),
      child: AnimatedScale(
        scale: _hovered ? 1.018 : 1,
        duration: motion.duration,
        curve: motion.curve,
        child: AnimatedContainer(
          duration: motion.duration,
          curve: motion.curve,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppLayout.radiusL),
            boxShadow: <BoxShadow>[
              if (_hovered)
                BoxShadow(
                  color: scheme.shadow.withValues(alpha: 0.24),
                  blurRadius: 22,
                  offset: const Offset(0, 8),
                ),
            ],
          ),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            // Правая кнопка — меню трека; у альбома колбэка нет.
            onSecondaryTapUp: tile.onSecondaryTap == null
                ? null
                : (TapUpDetails details) =>
                      tile.onSecondaryTap!(details.globalPosition),
            child: Material(
              color: scheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(AppLayout.radiusL),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: tile.onTap,
                child: SizedBox.square(
                  dimension: side,
                  child: Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      if (hasImage)
                        Artwork(
                          url: tile.imageUrl,
                          fallbacks: tile.imageFallbacks,
                          width: side,
                          height: side,
                          fit: BoxFit.cover,
                          radius: BorderRadius.zero,
                        )
                      else if (tile.tonal)
                        DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: tones,
                            ),
                          ),
                        )
                      else
                        // Нет обложки — нейтральная заглушка, не цветная.
                        Center(
                          child: Icon(
                            tile.icon,
                            size: 40,
                            color: scheme.onSurfaceVariant.withValues(
                              alpha: 0.55,
                            ),
                          ),
                        ),
                      // Крупный глиф — только у тональной плитки настроений.
                      if (!hasImage && tile.tonal)
                        Positioned(
                          right: -6,
                          bottom: -10,
                          child: Icon(
                            tile.icon,
                            size: 82,
                            color: Colors.white.withValues(alpha: 0.16),
                          ),
                        ),
                      // Нижний скрим фиксированной высоты, как 86 dp в
                      // `SpeedDialGridItem`: подпись читается на любой обложке.
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        height: AppLayout.quickTileScrimHeight,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: <Color>[
                                Colors.transparent,
                                Colors.black.withValues(alpha: 0.30),
                                Colors.black.withValues(alpha: 0.62),
                              ],
                            ),
                          ),
                        ),
                      ),
                      // Рамка на наведении — общая с карточками карусели.
                      if (_hovered)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(
                                  AppLayout.radiusL,
                                ),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.4),
                                  width: 1.5,
                                ),
                              ),
                            ),
                          ),
                        ),
                      Positioned(
                        left: 12,
                        right: 10,
                        bottom: 10,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: <Widget>[
                            Expanded(
                              child: Text(
                                tile.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: text.labelLarge?.copyWith(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            if (tile.onPlay != null) ...<Widget>[
                              const SizedBox(width: 6),
                              // Кнопка Play у трека — в правом нижнем углу,
                              // появляется на наведении. Слот занимает место
                              // всегда, чтобы название не прыгало.
                              SizedBox(
                                width: 34,
                                height: 34,
                                child: IgnorePointer(
                                  ignoring: !_hovered,
                                  child: AnimatedOpacity(
                                    opacity: _hovered ? 1 : 0,
                                    duration: AppMotion.hoverFade.duration,
                                    curve: AppMotion.hoverFade.curve,
                                    child: _QuickPlayBadge(
                                      onTap: tile.onPlay!,
                                      size: 34,
                                    ),
                                  ),
                                ),
                              ),
                            ] else if (tile.showChevron) ...<Widget>[
                              const SizedBox(width: 4),
                              Icon(
                                Icons.navigate_next_rounded,
                                size: 24,
                                color: Colors.white.withValues(alpha: 0.92),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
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

/// Круглая кнопка Play на плите трека — как `OverlayPlayButton` у карточек:
/// тональный круг, значок по центру, тень для отрыва от обложки.
class _QuickPlayBadge extends StatelessWidget {
  const _QuickPlayBadge({required this.onTap, required this.size});

  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: scheme.shadow.withValues(alpha: 0.35),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Material(
        color: scheme.primaryContainer,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(
              Icons.play_arrow_rounded,
              size: size * 0.58,
              color: scheme.onPrimaryContainer,
            ),
          ),
        ),
      ),
    );
  }
}

/// Скелетон ленты — тот же ритм, что у настоящих секций.
///
/// Раньше главная на загрузке показывала один кружок по центру, и при
/// появлении данных всё «прыгало». Здесь заранее заняты заголовки, ряд чипов,
/// квадратная сетка и карточки: экран загружается без сдвига.
class SectionFeedSkeleton extends StatelessWidget {
  const SectionFeedSkeleton({
    super.key,
    this.rows = 3,
    this.showChips = true,
    this.showQuickTiles = true,
  });

  final int rows;
  final bool showChips;
  final bool showQuickTiles;

  @override
  Widget build(BuildContext context) {
    final double cardWidth = AppLayout.isCompact(context.layoutWidth)
        ? AppLayout.carouselCardWidthCompact
        : AppLayout.carouselCardWidth;

    return ContentWidth(
      child: ListView(
        padding: const EdgeInsets.only(
          top: 12,
          bottom: AppLayout.floatingDockClearance,
        ),
        children: <Widget>[
          if (showChips) const _SkeletonChips(),
          if (showQuickTiles) const _SkeletonQuickTiles(),
          for (int i = 0; i < rows; i++)
            _SkeletonCarousel(row: i, cardWidth: cardWidth),
        ],
      ),
    );
  }
}

class _Bone extends StatelessWidget {
  const _Bone({
    required this.width,
    required this.height,
    this.radius = 8,
    this.opacity = 0.55,
  });

  final double width;
  final double height;
  final double radius;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest
            .withValues(alpha: opacity),
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}

class _SkeletonChips extends StatelessWidget {
  const _SkeletonChips();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppLayout.feedInset,
        8,
        AppLayout.feedInset,
        8,
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: const <Widget>[
          _Bone(width: 76, height: 34, radius: 17),
          _Bone(width: 64, height: 34, radius: 17),
          _Bone(width: 96, height: 34, radius: 17),
          _Bone(width: 72, height: 34, radius: 17),
          _Bone(width: 88, height: 34, radius: 17),
        ],
      ),
    );
  }
}

class _SkeletonQuickTiles extends StatelessWidget {
  const _SkeletonQuickTiles();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: AppLayout.feedSectionGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const Padding(
            padding: EdgeInsets.fromLTRB(AppLayout.feedInset, 8, 12, 12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: _Bone(width: 190, height: 26, radius: 8, opacity: 0.7),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppLayout.feedInset,
            ),
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                // Та же квадратная сетка, что у настоящего блока: при
                // загрузке плитки не «дёрнутся» в другую геометрию.
                const double gap = AppLayout.quickTileGap;
                final double available = constraints.maxWidth;
                final bool compact = context.isCompactLayout || available < 620;
                final ({int columns, int rows, double tileWidth}) geometry =
                    QuickTileGrid._geometry(available, compact ? 4 : 2);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    for (int row = 0; row < geometry.rows; row++) ...<Widget>[
                      if (row > 0) const SizedBox(height: gap),
                      Row(
                        children: <Widget>[
                          for (
                            int column = 0;
                            column < geometry.columns;
                            column++
                          ) ...<Widget>[
                            if (column > 0) const SizedBox(width: gap),
                            _Bone(
                              width: geometry.tileWidth,
                              height: geometry.tileWidth,
                              radius: AppLayout.radiusL,
                            ),
                          ],
                        ],
                      ),
                    ],
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _SkeletonCarousel extends StatelessWidget {
  const _SkeletonCarousel({required this.row, required this.cardWidth});

  final int row;
  final double cardWidth;

  @override
  Widget build(BuildContext context) {
    final double height = sectionCardHeight(context, cardWidth);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppLayout.feedSectionGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Padding(
            padding: EdgeInsets.fromLTRB(AppLayout.feedInset, 8, 12, 12),
            child: _Bone(width: 210, height: 26, radius: 8, opacity: 0.7),
          ),
          SizedBox(
            height: height,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(
                horizontal: AppLayout.feedInset,
              ),
              itemCount: 6,
              separatorBuilder: (BuildContext context, int _) =>
                  const SizedBox(width: AppLayout.carouselCardGap),
              itemBuilder: (BuildContext context, int index) {
                return SizedBox(
                  width: cardWidth,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      _Bone(
                        width: cardWidth,
                        height: cardWidth,
                        radius: AppLayout.gridThumbnailRadius,
                      ),
                      const SizedBox(height: 10),
                      _Bone(
                        width: cardWidth * (index.isEven ? 0.86 : 0.64),
                        height: 14,
                        opacity: 0.45,
                      ),
                      const SizedBox(height: 6),
                      _Bone(width: cardWidth * 0.5, height: 11, opacity: 0.35),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
