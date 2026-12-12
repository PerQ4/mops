import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/local/app_settings.dart';
import '../../core/theme/motion.dart';
import '../../data/models/models.dart';
import '../../data/sources/romanization.dart';
import '../../state/catalog_providers.dart';
import '../../state/lyrics_edits.dart';
import '../../state/player_controller.dart';
import '../../state/providers.dart';
import '../../widgets/app_progress.dart';
import '../../widgets/async_views.dart';
import '../../widgets/empty_state.dart';
import 'lyrics_actions.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Константы — перенесены из ArchiveTune (`ui/component/LyricsV2.kt`,
// `ui/component/LyricsEnhanced.kt`, `ui/component/Lyrics.kt`).
// Значения в комментариях указывают исходник, чтобы при сверке было видно,
// что именно и откуда взято.
// ─────────────────────────────────────────────────────────────────────────────

/// Задержка строчного LRC: строка подсвечивается чуть раньше метки
/// (`LyricsV2.kt:129 LRC_LEAD_MS = 300`).
const int _lrcLeadMs = 300;

/// Для пословной синхронизации задержки нет (`LyricsV2.kt:132`).
const int _wordSyncLeadMs = 0;

/// Сколько ждать после ручной прокрутки, прежде чем вернуться к автопрокрутке
/// (`LyricsV2.kt:135 MANUAL_SCROLL_TIMEOUT_MS = 3000`).
const int _manualScrollTimeoutMs = 3000;

/// Якорь активной строки: она встаёт на 35% высоты от верха
/// (`LyricsV2.kt:293 targetOffset = viewportHeight * 0.35`).
const double _viewportAnchor = 0.35;

/// Прозрачность непоющегося слова/строки (`LyricsV2.kt:203 inactiveAlpha`).
const double _inactiveAlpha = 0.35;

/// Прозрачность строк, пока пользователь листает вручную
/// (`LyricsV2.kt:559-565`). В классическом режиме ею же пользуется нота.
const List<double> _manualAlphaTable = <double>[1, 0.72, 0.56, 0.40, 0.28];

/// То же для ноты-вставки: дальше третьей ступени она гаснет до
/// `_inactiveAlpha`, а не до 0.10 как текст. Совсем погасшая нота теряла бы
/// смысл — по ней видно, что в этом месте песни пауза, а не конец текста.
const List<double> _interludeAlphaTable = <double>[
  1,
  0.52,
  0.30,
  0.18,
  _inactiveAlpha,
];

/// Сторона квадрата с нотой (`LyricsV2.kt`, instrumental-строка: 48 dp).
const double _interludeNoteSize = 48;

/// Горизонтальные отступы области прокрутки текста.
///
/// Их же вычитаем из ширины, когда проверяем, влезет ли выросшая активная
/// строка: она рисуется масштабом и выходит за свой бокс вправо.
const double _lyricsPadding = 24;

/// С какой ширины Enhanced показывает отдельную панель активной строки.
///
/// Порог — 840 dp из Material: уже этого рядом с колонкой текста не остаётся
/// места, и панель превращалась бы в две узкие полосы.
const double _enhancedBreakpoint = 840;

/// Сколько строк помещается на экране телефона — эталон оригинала.
///
/// В ArchiveTune затухание задано ступенями 1/2/3 именно потому, что на
/// телефоне видно около семи строк: четвёртая уже за краем. На большом окне
/// строк видно втрое больше, и те же ступени гасили бы почти весь текст —
/// поэтому расстояние делим на отношение числа видимых строк к семи.
const double _phoneVisibleLines = 7;

/// Значение из таблицы по дробному индексу.
///
/// Нужно, чтобы ступени оригинала растягивались на экранах, где видно больше
/// строк, и в точности совпадали с оригиналом на телефоне (там индекс
/// получается целым).
double tableValue(List<double> table, double index) {
  if (index <= 0) return table.first;
  final int low = index.floor();
  if (low >= table.length - 1) return table.last;
  final double t = index - low;
  return table[low] + (table[low + 1] - table[low]) * t;
}

// Длительности и кривые анимаций строк (`LyricsV2.kt:600-617`) вынесены в
// словарь движений — `AppMotion.lyricsLineScale` и соседние: так их можно
// выключить одной настройкой, а не править здесь по одной.

/// Сглаживание позиции между обновлениями движка
/// (`LyricsEnhanced.kt:118-121`): за кадр позиция доезжает сама, а к движку
/// подтягивается малыми шагами, иначе подсветка слов «дёргалась» бы на каждом
/// обновлении позиции.
const double _smoothMaxForwardDriftMs = 250;
const double _smoothMaxBackwardDriftMs = 250;
const double _smoothDriftCorrection = 0.08;
const double _smoothMaxCorrectionPerFrameMs = 2;

/// Пружина плавной автопрокрутки: `spring(dampingRatio = NoBouncy,
/// stiffness = StiffnessLow)` из `Lyrics.kt:713-726`. В Compose StiffnessLow —
/// это 200, демпфирование без отскока — критическое (2·√k).
final SpringDescription _autoScrollSpring = SpringDescription(
  mass: 1,
  stiffness: 200,
  damping: 2 * math.sqrt(200),
);

/// Пружина заливки ноты: `spring(stiffness = StiffnessHigh,
/// dampingRatio = NoBouncy)` из `LyricsV2.kt`. В Compose StiffnessHigh — это
/// 10000, демпфирование без отскока — критическое (2·√k).
final SpringDescription _interludeFillSpring = SpringDescription(
  mass: 1,
  stiffness: 10000,
  damping: 2 * math.sqrt(10000),
);

/// Прокрутка без полосы.
///
/// На десктопе Material сам добавляет `Scrollbar` к каждой вертикальной
/// прокрутке, и в тексте песни он висел серой полосой посреди строк — там,
/// где никакого ползунка быть не должно (текст листается колесом или пальцем).
/// Оставляем прокрутку и инерцию, но убираем полосу.
class _LyricsScrollBehavior extends MaterialScrollBehavior {
  const _LyricsScrollBehavior();

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) =>
      child;
}

/// Профиль анимации текста (задача 3.2).
///
/// Один стиль отвечает сразу за появление активной строки и за подсветку слов:
/// так поведение не распадается на две несогласованные настройки. Длительности
/// и кривые приходят из `AppMotion`, поэтому «Отключить анимации» превращает
/// любой стиль в мгновенный без отдельной ветки в виджете.
@immutable
class LyricsAnimationProfile {
  const LyricsAnimationProfile({
    required this.enter,
    required this.exit,
    required this.fromScale,
    required this.wordBounce,
    required this.wordGlow,
  });

  /// Появление активной строки.
  final MotionTransition enter;

  /// Уход строки из активного состояния.
  final MotionTransition exit;

  /// Масштаб, с которого активная строка «дорастает» до единицы.
  final double fromScale;

  /// Множитель подскока слова: 1 — как в исходном виде, 0 — без движения.
  final double wordBounce;

  /// Множитель свечения поющегося слова.
  final double wordGlow;

  /// Профиль для выбранного стиля.
  ///
  /// «Плавное» повторяет прежнее поведение (прозрачность, лёгкий масштаб и
  /// подскок слова), поэтому классический вид по умолчанию не меняется.
  static LyricsAnimationProfile of(LyricsAnimationStyle style) {
    switch (style) {
      case LyricsAnimationStyle.none:
        return LyricsAnimationProfile(
          enter: AppMotion.lyricsLineFadeIn.instant,
          exit: AppMotion.lyricsLineFadeOut.instant,
          fromScale: 1,
          wordBounce: 0,
          wordGlow: 0,
        );
      case LyricsAnimationStyle.fade:
        return LyricsAnimationProfile(
          enter: AppMotion.lyricsLineFadeIn,
          exit: AppMotion.lyricsLineFadeOut,
          fromScale: 0.95,
          wordBounce: 1,
          wordGlow: 1,
        );
      case LyricsAnimationStyle.spring:
        return LyricsAnimationProfile(
          enter: AppMotion.lyricsLineSpring,
          exit: AppMotion.lyricsLineFadeOut,
          fromScale: 0.82,
          wordBounce: 1.5,
          wordGlow: 1.2,
        );
      case LyricsAnimationStyle.scale:
        return LyricsAnimationProfile(
          enter: AppMotion.lyricsLineGrow,
          exit: AppMotion.lyricsLineFadeOut,
          fromScale: 0.72,
          wordBounce: 4,
          wordGlow: 0.5,
        );
    }
  }
}

/// Раскладка одной строки текста: кегль, визуальный множитель, прозрачность.
///
/// Кегль здесь один на все строки и от активности не зависит — поэтому габарит
/// строки постоянен, а смена активной строки не двигает список. Крупнее или
/// мельче строка выглядит только за счёт [scale]: `Transform.scale` рисует, но
/// раскладку не трогает.
@immutable
class LyricsLineLayout {
  const LyricsLineLayout({
    required this.fontSize,
    required this.scale,
    required this.alpha,
    required this.blur,
    required this.lineSpacing,
  });

  /// Кегль, которым строка меряется (и рисуется до масштаба).
  final double fontSize;

  /// Визуальный множитель поверх [fontSize]. Раскладку не меняет.
  final double scale;

  /// Прозрачность строки.
  final double alpha;

  /// Размытие строки, в точках sigma.
  final double blur;

  /// Межстрочный интервал — общий со строкой.
  final double lineSpacing;

  /// Высота строки в раскладке: по ней стоят соседи.
  double get height => fontSize * lineSpacing;

  /// Кегль, который видит человек.
  double get visualSize => fontSize * scale;
}

/// Оформление строк по режиму отображения (задача 3.1).
///
/// Таблицы задают, насколько строка «уходит в глубину» с расстоянием. В
/// классическом режиме остаются прежние значения; V2 сильнее гасит соседей и
/// делает активную строку крупнее; Enhanced — промежуточный вариант для
/// списка рядом с отдельной панелью активной строки.
///
/// Кегль раскладки у всех строк одинаковый: он не зависит ни от активности,
/// ни от расстояния. Поэтому подсветка строки не меняет габарит списка — этим
/// и лечится «скачущий» текст.
@immutable
class LyricsLook {
  const LyricsLook({
    required this.mode,
    required this.animation,
    required this.blurEnabled,
    required this.lineSpacing,
    required this.activeScale,
    this.inactiveOpacity = 1,
    this.align = LyricsTextAlign.left,
  });

  final LyricsMode mode;
  final LyricsAnimationStyle animation;
  final bool blurEnabled;
  final double lineSpacing;

  /// Во сколько раз активная строка крупнее базового кегля.
  final double activeScale;

  /// Множитель прозрачности неактивных строк (1 — как в выбранном виде).
  final double inactiveOpacity;

  /// Выравнивание строк.
  final LyricsTextAlign align;

  /// Строки стоят по центру колонки.
  bool get isCentered => align == LyricsTextAlign.center;

  /// Точка, вокруг которой строка растёт: по центру колонки или от левого
  /// края. При левом выравнивании текст «вырастает» вправо, не сдвигая начало.
  Alignment get scaleAlignment =>
      isCentered ? Alignment.center : Alignment.centerLeft;

  LyricsAnimationProfile get profile {
    final LyricsAnimationProfile base = LyricsAnimationProfile.of(animation);
    // «Отключить анимации» гасит и декоративный подскок слова: сама заливка
    // караоке остаётся позиционной, но движение вокруг неё исчезает.
    if (!AppMotion.animationsDisabled) return base;
    return LyricsAnimationProfile(
      enter: base.enter.instant,
      exit: base.exit.instant,
      fromScale: 1,
      wordBounce: 0,
      wordGlow: 0,
    );
  }

  bool get isClassic => mode == LyricsMode.classic;
  bool get isEnhanced => mode == LyricsMode.enhanced;

  static const List<double> _classicAlpha = <double>[1, 0.52, 0.30, 0.18, 0.10];
  static const List<double> _classicManualAlpha = <double>[
    1,
    0.72,
    0.56,
    0.40,
    0.28,
  ];
  static const List<double> _v2Alpha = <double>[1, 0.42, 0.24, 0.12, 0.06];
  static const List<double> _v2ManualAlpha = <double>[
    1,
    0.68,
    0.52,
    0.38,
    0.26,
  ];
  static const List<double> _enhancedAlpha = <double>[
    1,
    0.48,
    0.30,
    0.16,
    0.08,
  ];
  static const List<double> _enhancedManualAlpha = <double>[
    1,
    0.70,
    0.55,
    0.40,
    0.28,
  ];

  static const List<double> _classicBlur = <double>[0, 2, 5, 12];
  static const List<double> _v2Blur = <double>[0, 3, 8, 16];
  static const List<double> _enhancedBlur = <double>[0, 2.5, 6, 12];

  static const List<double> _v2Size = <double>[1.30, 0.84, 0.76, 0.70, 0.66];
  static const List<double> _enhancedSize = <double>[
    1.14,
    0.88,
    0.82,
    0.76,
    0.72,
  ];

  /// Прозрачность строки по расстоянию до активной.
  double alpha(
    int distance,
    double step, {
    required bool manual,
    required bool active,
  }) {
    if (active) return 1;
    final List<double> table;
    if (isClassic) {
      table = manual ? _classicManualAlpha : _classicAlpha;
    } else if (isEnhanced) {
      table = manual ? _enhancedManualAlpha : _enhancedAlpha;
    } else {
      table = manual ? _v2ManualAlpha : _v2Alpha;
    }
    // Настройка ослабляет только соседей: активная строка всегда полная.
    return (tableValue(table, distance / step) * inactiveOpacity).clamp(
      0.0,
      1.0,
    );
  }

  /// Размытие строки по расстоянию. Выключенная настройка размытия и ручная
  /// прокрутка дают ноль: человек читает то, за чем листал.
  double blur(
    int distance,
    double step, {
    required bool manual,
    required bool active,
    required bool visible,
  }) {
    if (!blurEnabled || active || !visible || manual) return 0;
    final List<double> table =
        isClassic ? _classicBlur : (isEnhanced ? _enhancedBlur : _v2Blur);
    return tableValue(table, distance / step);
  }

  /// Размер строки относительно базового кегля — только для отрисовки.
  ///
  /// У активной строки это [activeScale]; соседние берут таблицу вида и от
  /// настройки не зависят: «не хочу крупную строку» не должно заодно
  /// уменьшать остальные. Классический режим не меняет кегль по расстоянию.
  double sizeScale(int distance, double step) {
    if (isClassic) return distance == 0 ? activeScale : 1;
    final List<double> table = isEnhanced ? _enhancedSize : _v2Size;
    final double index = distance / step;
    if (index <= 0) return activeScale;
    // На экране, где видно много строк, первая соседка попадает между
    // активной и первой ступенью таблицы — ведём к ней долей пути, иначе
    // соседка оказалась бы крупнее активной строки.
    if (index < 1) {
      return activeScale + (tableValue(table, 1) - activeScale) * index;
    }
    return tableValue(table, index);
  }

  /// Масштаб неактивной строки в покое: в классическом режиме строки чуть
  /// меньше активной — так было до появления режимов.
  double get restingScale => isClassic ? 0.95 : 1;

  FontWeight weight(bool active) {
    if (active) return FontWeight.w800;
    return isClassic ? FontWeight.w600 : FontWeight.w500;
  }

  /// Вся раскладка строки одним значением — чтобы габарит считался в одном
  /// месте, а не собирался из четырёх вызовов в виджете.
  LyricsLineLayout layoutFor({
    required double baseSize,
    required int distance,
    required double step,
    required bool active,
    required bool manual,
    required bool visible,
  }) {
    return LyricsLineLayout(
      fontSize: baseSize,
      scale: sizeScale(distance, step),
      alpha: alpha(distance, step, manual: manual, active: active),
      blur: blur(
        distance,
        step,
        manual: manual,
        active: active,
        visible: visible,
      ),
      lineSpacing: lineSpacing,
    );
  }
}

/// Текст песни: синхронизированный (с автопрокруткой) или обычный.
class LyricsView extends ConsumerStatefulWidget {
  const LyricsView({
    super.key,
    required this.videoId,
    this.compact = false,
    this.edgePadding = _lyricsPadding,
  });

  final String videoId;

  /// Компактный режим — для показа поверх обложки.
  final bool compact;

  /// Боковой отступ текста.
  ///
  /// В правой панели его нет: там текст живёт вместо очереди, места и так
  /// мало, и отступ сдвигал строки вправо относительно названия и обложки.
  final double edgePadding;

  @override
  ConsumerState<LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends ConsumerState<LyricsView> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();

  bool _searchOpen = false;

  /// Номер выбранного совпадения в списке найденных строк.
  int _matchCursor = 0;

  /// Счётчик переходов: по нему дочерний список понимает, что нужно
  /// прокрутить к строке совпадения, даже если та же строка выбрана снова.
  int _jumpSeq = 0;

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  String get _query => _searchController.text.trim();

  void _toggleSearch() {
    setState(() {
      _searchOpen = !_searchOpen;
      if (!_searchOpen) {
        _searchController.clear();
        _matchCursor = 0;
      }
    });
    if (_searchOpen) {
      // Поле появляется только после перестройки — фокус просим кадром позже.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFocus.requestFocus();
      });
    }
  }

  void _onQueryChanged(String _) {
    // Сбрасываем выбор на первом совпадении и просим список прокрутиться.
    setState(() {
      _matchCursor = 0;
      _jumpSeq++;
    });
  }

  void _step(int delta, List<int> matches) {
    if (matches.isEmpty) return;
    setState(() {
      _matchCursor = (_matchCursor + delta) % matches.length;
      if (_matchCursor < 0) _matchCursor += matches.length;
      _jumpSeq++;
    });
  }

  @override
  Widget build(BuildContext context) {
    // Метаданные берём у играющего трека: внешняя база (LRCLIB) ищет текст
    // по названию и исполнителю, а не по id YouTube. Ручной поиск для трека
    // важнее — если пользователь ввёл свои данные, ищем по ним.
    final Track? current = ref.watch(currentTrackProvider);
    final LyricsRequest? manual = ref.watch(
      manualLyricsRequestsProvider.select(
        (Map<String, LyricsRequest> m) => m[widget.videoId],
      ),
    );
    final LyricsRequest request = manual ??
        ((current != null && current.id == widget.videoId)
            ? LyricsRequest.fromTrack(current)
            : LyricsRequest(videoId: widget.videoId));

    // Источник: ручной выбор для этого трека важнее настройки.
    final LyricsSource selected =
        ref.watch(lyricsSourceOverrideProvider)[request.videoId] ??
            ref.watch(
              settingsControllerProvider
                  .select((AppSettings s) => s.lyricsSource),
            );

    // Порядок источников из настроек: внутри одного типа синхронизации он
    // решает, какой источник приоритетнее.
    final List<LyricsSource> order = ref.watch(
      settingsControllerProvider.select(
        (AppSettings s) => s.lyricsProviderOrder,
      ),
    );

    final AsyncValue<LyricsSearchState> searchAsync = ref.watch(
      lyricsProvider(request),
    );
    final LyricsSearchState state =
        searchAsync.value ?? const LyricsSearchState();

    // Правка текста и оффсет привязаны к треку, поэтому читаем их по его id.
    final String? edit = ref.watch(
      lyricsEditsProvider.select((Map<String, String> m) => m[widget.videoId]),
    );
    final int offsetMs = ref.watch(
      lyricsOffsetProvider.select(
        (Map<String, int> m) => m[widget.videoId] ?? 0,
      ),
    );

    // Выбранный вручную вариант текста: он авторитетнее и источника, и
    // «Авто» — это ровно тот текст, который пользователь нажал в списке.
    final LyricsPick? pick = ref.watch(
      lyricsPickProvider.select(
        (Map<String, LyricsPick> m) => m[request.videoId],
      ),
    );

    // Что показываем: в «Авто» — лучший по механизму приоритета (сначала тип
    // синхронизации, затем порядок источников), иначе — ровно выбранную базу.
    // Пустота выбранной базы остаётся пустотой, подмены нет. Ручная правка
    // ложится поверх найденного текста.
    final Lyrics? data = _applyEdit(
      _resolve(state, selected, order, pick),
      edit,
    );
    final LyricsCandidate? shown = pick != null
        ? state.candidateById(pick.id)
        : selected == LyricsSource.auto
            ? state.bestByOrder(order)
            : state.candidateFor(selected);

    // Подсветку и переходы считаем по уже загруженному тексту: держать это в
    // состоянии было бы рассинхронизацией, а строк в песне немного.
    final List<String> lineTexts = _lineTexts(data);
    final List<int> matches = _findMatches(lineTexts, _query);
    final int cursor =
        matches.isEmpty ? -1 : _matchCursor.clamp(0, matches.length - 1);
    final _LyricsSearch search = _LyricsSearch(
      query: _query,
      currentLine: cursor >= 0 ? matches[cursor] : -1,
      jumpSeq: _jumpSeq,
    );

    // Романизацию спрашиваем только при включённых переключателях: выключенные
    // не должны тянуть сеть. Язык определяется по строкам в сервисе, результат —
    // соответствие «строка → латиница».
    final RomanizationOptions romanization = ref.watch(
      settingsControllerProvider.select(
        (AppSettings s) => RomanizationOptions(
          japanese: s.romanizeJapanese,
          korean: s.romanizeKorean,
          chinese: s.romanizeChinese,
          hindi: s.romanizeHindi,
          other: s.romanizeOther,
        ),
      ),
    );
    Map<int, String> romanized = const <int, String>{};
    if (romanization.isEnabled && lineTexts.isNotEmpty) {
      romanized = ref
              .watch(
                romanizationProvider(
                  RomanizationQuery(
                    videoId: widget.videoId,
                    options: romanization,
                    lines: lineTexts,
                  ),
                ),
              )
              .value ??
          const <int, String>{};
    }

    return Column(
      children: <Widget>[
        _LyricsToolbar(
          edgePadding: widget.edgePadding,
          request: request,
          // Показываем настоящий источник строк: в «Авто» это лучший вариант,
          // а не слово «Авто»; выбранный вручную источник тоже виден.
          actualSource: pick?.source.label ?? shown?.source.label,
          searchOpen: _searchOpen,
          onToggleSearch: _toggleSearch,
          // Кнопки оффсета нужны только там, где есть времена: у обычного
          // текста сдвигать нечего. В компактном слоте (поверх обложки) для
          // них нет ширины — поиск и меню важнее.
          showOffset: data?.isSynced ?? false,
          compact: widget.compact,
        ),
        if (_searchOpen)
          _LyricsSearchBar(
            edgePadding: widget.edgePadding,
            controller: _searchController,
            focusNode: _searchFocus,
            matchCount: matches.length,
            current: cursor,
            onChanged: _onQueryChanged,
            onPrevious: () => _step(-1, matches),
            onNext: () => _step(1, matches),
            onClose: _toggleSearch,
          ),
        Expanded(
          child: searchAsync.when(
            data: (LyricsSearchState value) {
              final Lyrics? resolved = _applyEdit(
                _resolve(value, selected, order, pick),
                edit,
              );
              // Поиск ещё идёт и показывать нечего — честное ожидание вместо
              // пустого экрана: вариант может появиться в любой момент.
              if (resolved == null && value.loading) {
                return const Center(child: AppProgress());
              }
              final Lyrics lyricsValue = resolved ?? Lyrics.none;
              if (lyricsValue.isEmpty) {
                return EmptyState(
                  icon: Icons.lyrics_outlined,
                  title: 'Текста нет',
                  subtitle: selected == LyricsSource.subtitles
                      ? 'У этого видео нет субтитров. Выберите другой источник.'
                      : 'Для этого трека текст не нашёлся ни в YouTube Music, '
                          'ни в открытой базе. Попробуйте субтитры.',
                  action: widget.compact
                      ? null
                      : TextButton.icon(
                          icon: const Icon(Icons.travel_explore, size: 18),
                          label: const Text('Найти в другом источнике'),
                          // Сразу открываем поиск, а не меню: у найденного
                          // текста уже есть список источников, лишний шаг ни к
                          // чему.
                          onPressed: () => showLyricsSearchDialog(
                            context,
                            request,
                            startInInput: false,
                          ),
                        ),
                );
              }
              if (lyricsValue.isSynced) {
                return _SyncedLyrics(
                  lines: lyricsValue.timed!,
                  search: search,
                  offsetMs: offsetMs,
                  romanized: romanized,
                  edgePadding: widget.edgePadding,
                );
              }
              // Обычный текст: подсветки и автопрокрутки нет — их честно
              // показывает подпись, иначе казалось бы, что плеер «сломался».
              return _PlainLyrics(
                text: lyricsValue.plain ?? '',
                source: lyricsValue.source,
                search: search,
                romanized: romanized,
                edgePadding: widget.edgePadding,
                onFindSource: () => showLyricsSearchDialog(
                  context,
                  request,
                  startInInput: false,
                ),
              );
            },
            loading: () => const Center(child: AppProgress()),
            error: (Object error, StackTrace _) =>
                ErrorState(message: describeError(error), compact: true),
          ),
        ),
      ],
    );
  }

  /// Текст, который нужно показать для текущего выбора источника.
  ///
  /// В «Авто» показываем лучший по приоритету вариант (тип синхронизации,
  /// затем порядок источников), при явном выборе — только результат выбранной
  /// базы (её отсутствие не подменяем чужой выдачей — так честнее и понятнее,
  /// почему текста нет).
  Lyrics? _resolve(
    LyricsSearchState state,
    LyricsSource selected,
    List<LyricsSource> order,
    LyricsPick? pick,
  ) {
    // Выбранный вручную вариант показываем как есть: он не зависит от того,
    // что успел ответить повторный поиск.
    if (pick != null) return pick.lyrics;
    if (selected == LyricsSource.auto) return state.bestByOrder(order)?.lyrics;
    return state.candidateFor(selected)?.lyrics;
  }

  /// Кладёт ручную правку поверх найденного текста.
  ///
  /// Времена сохраняем по индексу строки, когда число строк совпало: тогда
  /// подсветка и автопрокрутка продолжают работать. Пословную разметку при
  /// этом отбрасываем — она привязана к старым словам и после правки врала бы.
  /// Если строки не совпали — показываем как обычный текст без времён: лучше
  /// без синхронизации, чем с выдуманной.
  Lyrics? _applyEdit(Lyrics? base, String? edit) {
    if (edit == null) return base;
    final List<String> edited = edit.split('\n');
    final List<TimedLyric>? timed = base?.timed;
    if (timed != null && timed.length == edited.length) {
      return Lyrics(
        timed: <TimedLyric>[
          for (int i = 0; i < edited.length; i++)
            TimedLyric(time: timed[i].time, text: edited[i]),
        ],
        plain: edit,
        source: base?.source,
        match: base?.match,
      );
    }
    return Lyrics(plain: edit, source: base?.source, match: base?.match);
  }

  /// Тексты строк для подсветки поиска — из синхронизации или из обычного
  /// текста, разбитого по строкам.
  List<String> _lineTexts(Lyrics? data) {
    if (data == null || data.isEmpty) return const <String>[];
    final List<TimedLyric>? timed = data.timed;
    if (data.isSynced && timed != null) {
      return timed.map((TimedLyric l) => l.text).toList(growable: false);
    }
    return (data.plain ?? '').split('\n');
  }

  List<int> _findMatches(List<String> lines, String query) {
    if (query.isEmpty) return const <int>[];
    final String needle = query.toLowerCase();
    final List<int> result = <int>[];
    for (int i = 0; i < lines.length; i++) {
      if (lines[i].toLowerCase().contains(needle)) result.add(i);
    }
    return result;
  }
}

/// Состояние поиска, спускаемое в списки текста.
@immutable
class _LyricsSearch {
  const _LyricsSearch({
    required this.query,
    required this.currentLine,
    required this.jumpSeq,
  });

  final String query;

  /// Строка текущего совпадения (-1, если совпадений нет).
  final int currentLine;

  /// Меняется при каждом переходе — сигнал списку прокрутиться.
  final int jumpSeq;

  bool get isActive => query.isNotEmpty;
}

/// Шапка текста: откуда он, поиск и кнопка меню.
///
/// Нужна во всех поверхностях: и на полном экране, и в правой панели, и в
/// островке — поэтому живёт внутри самого [LyricsView], а не в шапке плеера.
class _LyricsToolbar extends ConsumerWidget {
  const _LyricsToolbar({
    required this.request,
    required this.searchOpen,
    required this.onToggleSearch,
    this.actualSource,
    this.showOffset = false,
    this.compact = false,
    this.edgePadding = _lyricsPadding,
  });

  /// Боковой отступ шапки (см. [LyricsView.edgePadding]).
  final double edgePadding;

  final LyricsRequest request;
  final bool searchOpen;
  final VoidCallback onToggleSearch;

  /// Источник, из которого пришёл текст (может отличаться от выбранного:
  /// основной источник подтягивает синхронизацию из LRCLIB).
  final String? actualSource;

  /// Показывать ли кнопки сдвига синхронизации (есть ли времена).
  final bool showOffset;

  /// Узкий слот: кнопки сдвига не помещаются в строку и скрываются.
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final LyricsSource selected =
        ref.watch(lyricsSourceOverrideProvider)[request.videoId] ??
            ref.watch(
              settingsControllerProvider
                  .select((AppSettings s) => s.lyricsSource),
            );
    final String label = actualSource ?? selected.label;

    return Padding(
      // Отступ шапки текста — как у экрана текста в ArchiveTune
      // (`LyricsScreen`, горизонталь 24, вертикаль 8).
      padding: EdgeInsets.fromLTRB(edgePadding, 8, 4, 0),
      child: Row(
        children: <Widget>[
          Icon(Icons.lyrics_outlined, size: 16, color: scheme.onSurfaceVariant),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context)
                  .textTheme
                  .labelMedium
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
          IconButton(
            tooltip: searchOpen ? 'Закрыть поиск' : 'Поиск по тексту',
            iconSize: 20,
            icon: Icon(searchOpen ? Icons.search_off : Icons.search),
            onPressed: onToggleSearch,
          ),
          if (showOffset && !compact) _OffsetControls(videoId: request.videoId),
          LyricsMenuButton(request: request, iconSize: 20),
        ],
      ),
    );
  }
}

/// Кнопки сдвига синхронизации текста: «−0.5 с», «+0.5 с» и сброс.
///
/// Оффсет хранится на трек (см. `lyrics_edits.dart`) и применяется сразу:
/// перезапрашивать текст не нужно. Текущее значение показываем только когда оно
/// не ноль — в обычном состоянии шапка не должна пестреть лишними цифрами.
class _OffsetControls extends ConsumerWidget {
  const _OffsetControls({required this.videoId});

  final String videoId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final int offset = ref.watch(
      lyricsOffsetProvider.select((Map<String, int> m) => m[videoId] ?? 0),
    );
    final LyricsOffsets notifier = ref.read(lyricsOffsetProvider.notifier);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        _offsetButton(
          context,
          '−0.5 с',
          'Текст раньше на 0.5 с',
          () => notifier.nudge(videoId, -kLyricsOffsetStepMs),
        ),
        _offsetButton(
          context,
          '+0.5 с',
          'Текст позже на 0.5 с',
          () => notifier.nudge(videoId, kLyricsOffsetStepMs),
        ),
        if (offset != 0) ...<Widget>[
          Text(
            _offsetLabel(offset),
            style: Theme.of(context)
                .textTheme
                .labelMedium
                ?.copyWith(color: scheme.primary, fontWeight: FontWeight.w700),
          ),
          IconButton(
            tooltip: 'Сбросить сдвиг',
            iconSize: 18,
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.restart_alt),
            onPressed: () => notifier.reset(videoId),
          ),
        ],
      ],
    );
  }

  /// Компактная кнопка: в шапке уже есть поиск и меню, и обычный `TextButton`
  /// растянул бы строку.
  Widget _offsetButton(
    BuildContext context,
    String label,
    String tooltip,
    VoidCallback onPressed,
  ) {
    return Tooltip(
      message: tooltip,
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          minimumSize: Size.zero,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          textStyle: Theme.of(context).textTheme.labelMedium,
        ),
        child: Text(label),
      ),
    );
  }

  String _offsetLabel(int offsetMs) {
    final double seconds = offsetMs / 1000;
    final String sign = seconds > 0 ? '+' : '−';
    return '$sign${seconds.abs().toStringAsFixed(1)} с';
  }
}

/// Строка поиска по тексту: запрос, счётчик совпадений и переходы.
class _LyricsSearchBar extends StatelessWidget {
  const _LyricsSearchBar({
    required this.controller,
    required this.focusNode,
    required this.matchCount,
    required this.current,
    required this.onChanged,
    required this.onPrevious,
    required this.onNext,
    required this.onClose,
    this.edgePadding = _lyricsPadding,
  });

  /// Боковой отступ строки поиска (см. [LyricsView.edgePadding]).
  final double edgePadding;

  final TextEditingController controller;
  final FocusNode focusNode;
  final int matchCount;
  final int current;
  final ValueChanged<String> onChanged;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool empty = controller.text.isEmpty;
    final bool hasMatches = matchCount > 0;
    final String counter = empty
        ? ''
        : (hasMatches ? '${current + 1}/$matchCount' : 'Нет совпадений');

    return Padding(
      padding: EdgeInsets.fromLTRB(edgePadding, 4, 8, 0),
      child: Row(
        children: <Widget>[
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              onChanged: onChanged,
              textInputAction: TextInputAction.search,
              style: Theme.of(context).textTheme.bodyMedium,
              decoration: InputDecoration(
                isDense: true,
                hintText: 'Поиск по тексту',
                prefixIcon: const Icon(Icons.search, size: 18),
                prefixIconConstraints: const BoxConstraints(
                  minWidth: 40,
                  minHeight: 36,
                ),
                suffixIcon: empty
                    ? null
                    : IconButton(
                        tooltip: 'Очистить',
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () {
                          controller.clear();
                          onChanged('');
                        },
                      ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: scheme.outlineVariant),
                ),
              ),
            ),
          ),
          if (counter.isNotEmpty) ...<Widget>[
            const SizedBox(width: 8),
            Text(
              counter,
              style: Theme.of(context)
                  .textTheme
                  .labelMedium
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
          IconButton(
            tooltip: 'Предыдущее совпадение',
            iconSize: 20,
            onPressed: hasMatches ? onPrevious : null,
            icon: const Icon(Icons.keyboard_arrow_up),
          ),
          IconButton(
            tooltip: 'Следующее совпадение',
            iconSize: 20,
            onPressed: hasMatches ? onNext : null,
            icon: const Icon(Icons.keyboard_arrow_down),
          ),
          IconButton(
            tooltip: 'Закрыть поиск',
            iconSize: 20,
            onPressed: onClose,
            icon: const Icon(Icons.close),
          ),
        ],
      ),
    );
  }
}

/// Разбивает строку на участки и подсвечивает найденный запрос.
List<InlineSpan> _highlightSpans(
  String text,
  String query, {
  required TextStyle matchStyle,
}) {
  if (query.isEmpty) return <InlineSpan>[TextSpan(text: text)];

  final String lower = text.toLowerCase();
  final String needle = query.toLowerCase();
  final List<InlineSpan> spans = <InlineSpan>[];
  int start = 0;
  while (true) {
    final int index = lower.indexOf(needle, start);
    if (index < 0) {
      if (start < text.length) {
        spans.add(TextSpan(text: text.substring(start)));
      }
      break;
    }
    if (index > start) {
      spans.add(TextSpan(text: text.substring(start, index)));
    }
    spans.add(
      TextSpan(
        text: text.substring(index, index + needle.length),
        style: matchStyle,
      ),
    );
    start = index + needle.length;
  }
  return spans;
}

/// Обычный текст: прокручиваемый блок без выделения строк, но с подсветкой
/// найденного запроса и переходом к совпадению.
class _PlainLyrics extends ConsumerStatefulWidget {
  const _PlainLyrics({
    required this.text,
    required this.source,
    required this.search,
    required this.onFindSource,
    this.romanized = const <int, String>{},
    this.edgePadding = _lyricsPadding,
  });

  final String text;
  final String? source;
  final _LyricsSearch search;
  final VoidCallback onFindSource;

  /// Боковой отступ текста (см. [LyricsView.edgePadding]).
  final double edgePadding;

  /// Романизация по номерам строк (латиница под оригиналом).
  final Map<int, String> romanized;

  @override
  ConsumerState<_PlainLyrics> createState() => _PlainLyricsState();
}

class _PlainLyricsState extends ConsumerState<_PlainLyrics> {
  late List<GlobalKey> _keys = _buildKeys();

  List<GlobalKey> _buildKeys() {
    final int count = widget.text.isEmpty ? 0 : widget.text.split('\n').length;
    return List<GlobalKey>.generate(count, (_) => GlobalKey());
  }

  @override
  void didUpdateWidget(covariant _PlainLyrics oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      _keys = _buildKeys();
    }
    if (oldWidget.search.jumpSeq != widget.search.jumpSeq) {
      _scrollToCurrentMatch();
    }
  }

  void _scrollToCurrentMatch() {
    final int line = widget.search.currentLine;
    if (line < 0 || line >= _keys.length) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final BuildContext? lineContext = _keys[line].currentContext;
      if (lineContext == null) return;
      Scrollable.ensureVisible(
        lineContext,
        duration: AppMotion.lyricsScroll.duration,
        curve: AppMotion.lyricsScroll.curve,
        alignment: _viewportAnchor,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final TextTheme theme = Theme.of(context).textTheme;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final double scale = ref.watch(
      settingsControllerProvider.select((AppSettings s) => s.lyricsTextScale),
    );
    final double baseSize = (theme.titleMedium?.fontSize ?? 16) * scale;
    final TextStyle baseStyle = (theme.titleMedium ?? const TextStyle())
        .copyWith(height: 1.7, fontSize: baseSize);
    final TextStyle matchStyle = baseStyle.copyWith(
      backgroundColor: scheme.primary.withValues(alpha: 0.28),
      color: scheme.onSurface,
      fontWeight: FontWeight.w700,
    );
    final TextStyle currentStyle = baseStyle.copyWith(
      backgroundColor: scheme.primary,
      color: scheme.onPrimary,
      fontWeight: FontWeight.w700,
    );

    final List<String> lines = widget.text.split('\n');
    return ScrollConfiguration(
      behavior: const _LyricsScrollBehavior(),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          widget.edgePadding,
          16,
          widget.edgePadding,
          48,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            // Честно предупреждаем: у этого текста нет времён, поэтому плеер
            // не подсвечивает строки и не прокручивает их.
            const SizedBox(height: 16),
            for (int i = 0; i < lines.length; i++)
              Padding(
                key: i < _keys.length ? _keys[i] : null,
                padding: const EdgeInsets.only(bottom: 2),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text.rich(
                      TextSpan(
                        children: _highlightSpans(
                          lines[i],
                          widget.search.query,
                          matchStyle: widget.search.currentLine == i
                              ? currentStyle
                              : matchStyle,
                        ),
                      ),
                      style: baseStyle,
                    ),
                    // Романизация идёт строкой под оригиналом и не заменяет
                    // его: нужны оба текста.
                    if (widget.romanized[i] != null)
                      Text(
                        widget.romanized[i]!,
                        style: baseStyle.copyWith(
                          fontSize: baseSize * 0.7,
                          color: scheme.onSurfaceVariant,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Пословная разметка с выведенным концом слова: TTML его отдаёт не всегда,
/// поэтому недостающее берём из начала следующего слова или из конца строки.
class _WordTiming {
  const _WordTiming({
    required this.text,
    required this.startMs,
    required this.endMs,
  });

  final String text;
  final int startMs;
  final int endMs;
}

/// Разбивает пословную разметку строки на участки с выведенным концом.
///
/// Отдельная функция, а не метод состояния: те же времена нужны панели
/// Enhanced, которая строится вне списка строк.
List<_WordTiming> _wordTimingsFor(TimedLyric line, int lineEndMs) {
  final List<TimedWord>? words = line.words;
  if (words == null || words.isEmpty) return const <_WordTiming>[];
  return List<_WordTiming>.generate(words.length, (int i) {
    final int start = words[i].time.inMilliseconds;
    int end = words[i].end?.inMilliseconds ??
        (i + 1 < words.length ? words[i + 1].time.inMilliseconds : lineEndMs);
    if (end <= start) end = start + 1;
    return _WordTiming(text: words[i].text, startMs: start, endMs: end);
  });
}

/// Пословные времена для строки без разметки: делим текст по пробелам, а время
/// строки распределяем пропорционально длине слов. Так «караоке» работает и на
/// обычном LRC, где известно только начало строки.
List<_WordTiming> _proportionalWordTimings(TimedLyric line, int lineEndMs) {
  final List<String> parts = line.text
      .split(RegExp(r'\s+'))
      .where((String word) => word.isNotEmpty)
      .toList(growable: false);
  if (parts.isEmpty) return const <_WordTiming>[];

  final int startMs = line.time.inMilliseconds;
  final int spanMs = math.max(400, lineEndMs - startMs);
  final int totalChars = parts.fold<int>(
    0,
    (int sum, String word) => sum + math.max(1, word.length),
  );

  final List<_WordTiming> result = <_WordTiming>[];
  int passedChars = 0;
  for (int i = 0; i < parts.length; i++) {
    final int wordStart = startMs + (spanMs * passedChars / totalChars).round();
    passedChars += math.max(1, parts[i].length);
    final int wordEnd = startMs + (spanMs * passedChars / totalChars).round();
    result.add(
      _WordTiming(
        text: parts[i],
        startMs: wordStart,
        endMs: math.max(wordStart + 1, wordEnd),
      ),
    );
  }
  return result;
}

/// Строка списка отображения: настоящая строка текста либо инструментальная
/// вставка.
///
/// Вставка живёт в списке как обычная строка — так же, как `isInstrumental`
/// у ArchiveTune (`lyrics/LyricsUtils.kt`, `insertInstrumentalBreaks`): она
/// прокручивается, подсвечивается и тускнеет по расстоянию наравне с текстом,
/// а не рисуется поверх него.
@immutable
class _DisplayLine {
  const _DisplayLine({
    required this.startMs,
    required this.endMs,
    this.lineIndex = -1,
  });

  /// Когда строка становится активной.
  final int startMs;

  /// Когда она «заканчивается»: у вставки это начало следующей строки — по
  /// нему считается доля заливки ноты; у настоящей строки — конец пропевания.
  final int endMs;

  /// Номер строки в `widget.lines`; `-1` — это вставка.
  final int lineIndex;

  bool get isInstrumental => lineIndex < 0;
}

/// Синхронизированный текст: плавная автопрокрутка, подсветка активной строки
/// и пословное «караоке», как в `LyricsV2` (ArchiveTune).
class _SyncedLyrics extends ConsumerStatefulWidget {
  const _SyncedLyrics({
    required this.lines,
    required this.search,
    this.offsetMs = 0,
    this.romanized = const <int, String>{},
    this.edgePadding = _lyricsPadding,
  });

  final List<TimedLyric> lines;
  final _LyricsSearch search;

  /// Боковой отступ текста (см. [LyricsView.edgePadding]).
  final double edgePadding;

  /// Сдвиг синхронизации в миллисекундах — на трек, хранится на диске.
  /// Положительное значение задерживает подсветку.
  final int offsetMs;

  /// Романизация по номерам строк (латиница под оригиналом).
  final Map<int, String> romanized;

  @override
  ConsumerState<_SyncedLyrics> createState() => _SyncedLyricsState();
}

class _SyncedLyricsState extends ConsumerState<_SyncedLyrics>
    with TickerProviderStateMixin {
  /// Ключ на каждую строку списка отображения — по нему считаем позицию для
  /// автопрокрутки.
  late List<GlobalKey> _keys = _buildKeys();

  /// Список отображения: настоящие строки плюс строки-вставки, в порядке
  /// времени. Пересчитываем при построении: строк немного, а времена могут
  /// смениться вместе с источником текста.
  late List<_DisplayLine> _display = _buildDisplayLines();

  final ScrollController _controller = ScrollController();

  /// Ключ самой прокручиваемой области: по нему берём её границы в тех же
  /// координатах, что и у строк, — так и считаем, что сейчас видно.
  final GlobalKey _viewportKey = GlobalKey();

  /// Диапазон строк, попадающих на экран. Нужен, чтобы размывать только
  /// видимое: `ImageFilter` дорогой, а строки за краем всё равно не видны.
  int _firstVisible = 0;
  int _lastVisible = 0;

  /// Высота строки: по ней считаем, сколько строк помещается на экране.
  double _lineHeight = 40;

  /// Отношение числа видимых строк к эталонным семи (`_phoneVisibleLines`).
  /// Единица — экран как на телефоне, где снят оригинал.
  double _lineStep = 1;

  /// Сглаженная позиция в миллисекундах — по ней рисуется «караоке».
  final ValueNotifier<int> _positionMs = ValueNotifier<int>(0);

  /// Номер активной строки СПИСКА ОТОБРАЖЕНИЯ (с учётом вставок) — список
  /// перестраивается только при её смене, а не на каждом тике позиции.
  final ValueNotifier<int> _activeIndex = ValueNotifier<int>(-1);

  /// С какого момента вступление считается паузой — и с какого момента
  /// начинает действовать строка-вставка вступления. Как
  /// `INSTRUMENTAL_INTRO_START_MS` у ArchiveTune.
  static const int _introStartMs = 1000;

  /// С какой паузы между строками считать её инструментальной вставкой.
  static const int _interludeMinGapMs = 5000;

  /// Сколько «звучит» строка без пословной разметки: точнее база не знает,
  /// а 4 с — тот же запас, что у конца последней строки.
  static const int _lineSungTailMs = 4000;

  Ticker? _ticker;
  Duration _lastTick = Duration.zero;
  double _smoothMs = 0;
  int _engineMs = 0;
  bool _playing = false;

  /// Скорость воспроизведения — за кадр позиция идёт на `delta * speed`
  /// (`LyricsEnhanced.kt:258-260`).
  double _speed = 1;

  /// Ручная прокрутка: пока true, автопрокрутка молчит и видна кнопка возврата.
  bool _manualScrolling = false;

  /// Автопрокрутка разрешена настройкой: выключенная — список стоит там, куда
  /// его поставил человек, и кнопки «Продолжить» не появляется.
  bool _autoScroll = true;
  Timer? _manualTimer;

  /// Индекс, к которому прокручивали в прошлый раз — для двухшагового перехода
  /// при далёком скачке (как `LyricsV2.kt:295-302`).
  int _lastScrolledIndex = -1;

  AnimationController? _scrollAnimation;

  bool get _wordSynced => widget.lines.any((TimedLyric line) => line.hasWords);

  int get _leadMs => _wordSynced ? _wordSyncLeadMs : _lrcLeadMs;

  @override
  void initState() {
    super.initState();
    final PlayerUiState state = ref.read(playerControllerProvider);
    _engineMs = state.playback.position.inMilliseconds;
    _playing = state.isPlaying;
    _speed = state.playback.speed;
    _smoothMs = _engineMs.toDouble();

    _scrollAnimation = AnimationController.unbounded(vsync: this)
      ..addListener(() {
        if (!_controller.hasClients) return;
        _controller.jumpTo(_clampOffset(_scrollAnimation!.value));
      });
    _ticker = createTicker(_onTick)..start();
    _controller.addListener(_scheduleVisibleUpdate);
  }

  @override
  void dispose() {
    _ticker?.dispose();
    _controller.removeListener(_scheduleVisibleUpdate);
    _manualTimer?.cancel();
    _scrollAnimation?.dispose();
    _controller.dispose();
    _positionMs.dispose();
    _activeIndex.dispose();
    super.dispose();
  }

  List<GlobalKey> _buildKeys() =>
      List<GlobalKey>.generate(_display.length, (_) => GlobalKey());

  /// Пересобирает список отображения и, если строк стало другое число, ключи.
  void _refreshDisplay() {
    _display = _buildDisplayLines();
    if (_keys.length != _display.length) _keys = _buildKeys();
  }

  /// Строит список отображения: к настоящим строкам добавляет строки-вставки
  /// там, где перед строкой есть тишина.
  List<_DisplayLine> _buildDisplayLines() {
    final List<TimedLyric> lines = widget.lines;
    final List<_DisplayLine> result = <_DisplayLine>[];
    for (int i = 0; i < lines.length; i++) {
      final int start = lines[i].time.inMilliseconds;
      // Вставка идёт ПЕРЕД строкой и заканчивается её началом — так заливка
      // ноты доходит до края ровно к первой ноте следующей строки.
      final int? gapStart = _gapStartBefore(i);
      if (gapStart != null) {
        result.add(_DisplayLine(startMs: gapStart, endMs: start));
      }
      result.add(
        _DisplayLine(startMs: start, endMs: _sungEndMs(i), lineIndex: i),
      );
    }
    return result;
  }

  /// Индекс в списке отображения для настоящей строки текста.
  ///
  /// Нужен переходам поиска: они приходят в координатах строк текста, а
  /// прокрутка идёт по строкам отображения (со вставками между ними).
  int _displayIndexForLine(int line) {
    for (int i = 0; i < _display.length; i++) {
      if (_display[i].lineIndex == line) return i;
    }
    return -1;
  }

  /// Пересчитывает видимый диапазон после кадра.
  ///
  /// Во время самой прокрутки трогать разметку нельзя — только после кадра,
  /// иначе получим «setState во время построения».
  void _scheduleVisibleUpdate() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateVisible());
  }

  void _updateVisible() {
    if (!mounted) return;
    final RenderBox? viewport =
        _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (viewport == null || !viewport.attached) return;

    final double top = viewport.localToGlobal(Offset.zero).dy;
    final double bottom = top + viewport.size.height;

    int first = -1;
    int last = -1;
    for (int i = 0; i < _keys.length; i++) {
      final RenderObject? object = _keys[i].currentContext?.findRenderObject();
      if (object is! RenderBox || !object.attached) continue;
      final double lineTop = object.localToGlobal(Offset.zero).dy;
      final double lineBottom = lineTop + object.size.height;
      // Строка попадает на экран, если её полоса пересекается с областью.
      if (lineBottom < top || lineTop > bottom) continue;
      if (first == -1) first = i;
      last = i;
    }
    if (first == -1) return;
    // Запас в одну строку сверху и снизу: при быстрой прокрутке строка
    // появляется раньше, чем успевает размыться, и «вспыхивала» бы резкой.
    first -= 1;
    last += 1;

    // Насколько этот экран «длиннее» телефонного. Ограничиваем сверху
    // четвёркой: дальше разница всё равно не читается, а затухание стало бы
    // совсем плоским.
    final double step =
        (viewport.size.height / _lineHeight / _phoneVisibleLines).clamp(
      1.0,
      4.0,
    );

    if (first == _firstVisible && last == _lastVisible && step == _lineStep) {
      return;
    }
    setState(() {
      _firstVisible = first;
      _lastVisible = last;
      _lineStep = step;
    });
  }

  @override
  void didUpdateWidget(covariant _SyncedLyrics oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Текст мог прийти от другого источника — список отображения пересобираем
    // до всего остального, чтобы индексы ниже были по нему.
    _refreshDisplay();
    if (oldWidget.lines.length != widget.lines.length) {
      _activeIndex.value = -1;
      _lastScrolledIndex = -1;
    }
    if (oldWidget.search.jumpSeq != widget.search.jumpSeq &&
        widget.search.currentLine >= 0) {
      // Совпадение пришло номером настоящей строки — переводим в строку
      // отображения, иначе вставки сдвинули бы прокрутку.
      final int display = _displayIndexForLine(widget.search.currentLine);
      if (display >= 0) _scheduleScroll(display);
    }
  }

  double _clampOffset(double value) {
    if (!_controller.hasClients) return value;
    final ScrollPosition position = _controller.position;
    return value.clamp(position.minScrollExtent, position.maxScrollExtent);
  }

  int _indexForPosition(int positionMs) {
    int index = -1;
    for (int i = 0; i < _display.length; i++) {
      if (_display[i].startMs <= positionMs) {
        index = i;
      } else {
        break;
      }
    }
    return index;
  }

  void _onTick(Duration elapsed) {
    final double deltaMs = _lastTick == Duration.zero
        ? 0
        : (elapsed - _lastTick).inMicroseconds / 1000.0;
    _lastTick = elapsed;

    if (!_playing) {
      _smoothMs = _engineMs.toDouble();
    } else {
      // Позиция движка приходит рывками; между ними ведём время сами и
      // подтягиваемся к движку — иначе «караоке» шло бы ступеньками.
      final double projected = _smoothMs + deltaMs * _speed;
      final double drift = _engineMs - projected;
      if (drift > _smoothMaxForwardDriftMs ||
          drift < -_smoothMaxBackwardDriftMs) {
        _smoothMs = _engineMs.toDouble();
      } else {
        final double correction = (drift * _smoothDriftCorrection).clamp(
          -_smoothMaxCorrectionPerFrameMs,
          _smoothMaxCorrectionPerFrameMs,
        );
        _smoothMs = projected + correction;
      }
    }

    // Оффсет применяем к самой позиции: по ней же рисуется «караоке», поэтому
    // сдвиг виден сразу, без перезапроса текста.
    final int rounded = _smoothMs.round() - widget.offsetMs;
    if (_positionMs.value != rounded) _positionMs.value = rounded;

    final int index = _indexForPosition(rounded + _leadMs);
    if (index != _activeIndex.value) {
      _activeIndex.value = index;
    }

    // Прокручиваем при смене строки, а также один раз после первой раскладки
    // (`_lastScrolledIndex` обновляется только после удачной прокрутки).
    // Вставка — такая же строка списка, поэтому к ней ведёт как к обычной.
    if (_canAutoScroll && index >= 0 && _lastScrolledIndex != index) {
      _scheduleScroll(index);
    }
  }

  /// Автопрокрутка молчит, пока пользователь листает сам и пока идёт поиск:
  /// иначе список уводило бы от найденных строк. Выключенная настройкой она
  /// молчит всегда — тогда текст листают только руками.
  bool get _canAutoScroll =>
      _autoScroll &&
      _controller.hasClients &&
      !_manualScrolling &&
      !widget.search.isActive;

  void _scheduleScroll(int index) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scrollTo(index);
    });
  }

  double? _offsetFor(int index) {
    if (index < 0 || index >= _keys.length) return null;
    final BuildContext? lineContext = _keys[index].currentContext;
    if (lineContext == null) return null;
    final RenderObject? renderObject = lineContext.findRenderObject();
    if (renderObject == null) return null;
    final RenderAbstractViewport viewport = RenderAbstractViewport.of(
      renderObject,
    );
    return viewport.getOffsetToReveal(renderObject, _viewportAnchor).offset;
  }

  void _scrollTo(int index) {
    final double? target = _offsetFor(index);
    if (target == null) return;

    // Далёкий скачок: сначала мгновенно переносим список на пару строк выше,
    // чтобы пружина не тянулась через сотни строк.
    if (_lastScrolledIndex >= 0 && (index - _lastScrolledIndex).abs() > 15) {
      final double? snap = _offsetFor((index - 2).clamp(0, _keys.length - 1));
      if (snap != null) _controller.jumpTo(_clampOffset(snap));
    }
    _animateTo(target);
    _lastScrolledIndex = index;
  }

  void _animateTo(double target) {
    if (!_controller.hasClients) return;
    final double from = _controller.offset;
    if ((target - from).abs() < 0.5) return;
    _scrollAnimation!
      ..stop()
      ..value = from
      ..animateWith(SpringSimulation(_autoScrollSpring, from, target, 0));
  }

  bool _onScrollNotification(ScrollNotification notification) {
    // Прокрутка пальцем/колесом — это ручной ввод. Наши собственные прыжки
    // (jumpTo) не шлют эти уведомления, поэтому автопрокрутку не выключают.
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      _markManual();
    } else if (notification is ScrollEndNotification &&
        notification.dragDetails != null) {
      _markManual();
    }
    return false;
  }

  void _markManual() {
    _scrollAnimation?.stop();
    _manualTimer?.cancel();
    if (!_manualScrolling) setState(() => _manualScrolling = true);
    // Возвращаемся к активной строке через 3 с после последнего касания —
    // ровно как `MANUAL_SCROLL_TIMEOUT_MS` в `LyricsV2.kt`. При выключенной
    // автопрокрутке только снимаем приглушение: список остаётся там, куда его
    // поставил человек.
    _manualTimer = Timer(
      const Duration(milliseconds: _manualScrollTimeoutMs),
      () {
        if (!mounted) return;
        setState(() => _manualScrolling = false);
        if (_autoScroll) _scrollTo(_activeIndex.value);
      },
    );
  }

  void _resumeAutoScroll() {
    _manualTimer?.cancel();
    setState(() => _manualScrolling = false);
    _scrollTo(_activeIndex.value);
  }

  /// Конец строки: начало следующей, а для последней — запас в 4 с
  /// (`LyricsV2.kt`/`LyricsEnhanced.kt` тоже берут `entry.time + 4000`).
  int _lineEndMs(int index) {
    final int start = widget.lines[index].time.inMilliseconds;
    if (index + 1 < widget.lines.length) {
      final int next = widget.lines[index + 1].time.inMilliseconds;
      if (next > start) return next;
    }
    return start + 4000;
  }

  /// Начало паузы перед строкой [index], если тишина достаточно длинная,
  /// иначе `null` — тогда строки-вставки перед ней не будет.
  ///
  /// Тишиной считаем две вещи: вступление, когда текст начинается позже, чем
  /// через секунду после старта трека, и паузу не короче пяти секунд между
  /// пропеванием предыдущей строки и началом следующей. Конец пропевания
  /// берём из `_sungEndMs`: у пословного текста это конец последнего слова,
  /// у построчного — начало плюс запас, точнее база не знает.
  int? _gapStartBefore(int index) {
    if (index == 0) {
      final int firstStart = widget.lines.first.time.inMilliseconds;
      // Вставка вступления начинается не с нуля, а с `_introStartMs`: в первую
      // секунду плеер ещё может отдавать нулевую позицию, и «Проигрыш» мигал бы.
      return firstStart > _introStartMs ? _introStartMs : null;
    }
    final int sungEnd = _sungEndMs(index - 1);
    final int start = widget.lines[index].time.inMilliseconds;
    if (start - sungEnd < _interludeMinGapMs) return null;
    return sungEnd;
  }

  /// Конец пропевания строки.
  int _sungEndMs(int index) {
    final int start = widget.lines[index].time.inMilliseconds;
    final List<TimedWord>? words = widget.lines[index].words;
    if (words == null || words.isEmpty) return start + _lineSungTailMs;

    int end = start;
    for (final TimedWord word in words) {
      final int wordEnd = word.end?.inMilliseconds ?? word.time.inMilliseconds;
      if (wordEnd > end) end = wordEnd;
    }
    return end;
  }

  /// Времена слов для строки: настоящие из TTML/QRC, а без разметки —
  /// выведенные из времени строки, чтобы подсветка шла по словам всегда.
  List<_WordTiming> _wordTimings(int index) {
    final TimedLyric line = widget.lines[index];
    if (line.hasWords) return _wordTimingsFor(line, _lineEndMs(index));
    // Время строки не растягиваем за её конец: иначе слова продолжали бы
    // наливаться, когда уже поётся следующая строка.
    final int end = math.min(_sungEndMs(index), _lineEndMs(index));
    return _proportionalWordTimings(line, end);
  }

  @override
  Widget build(BuildContext context) {
    // Позицию и признак воспроизведения слушаем, но не перестраиваемся на
    // каждое обновление: список трогаем только при смене активной строки.
    ref.listen<int>(
      playerControllerProvider.select(
        (PlayerUiState s) => s.playback.position.inMilliseconds,
      ),
      (int? _, int next) => _engineMs = next,
    );
    ref.listen<bool>(
      playerControllerProvider.select((PlayerUiState s) => s.isPlaying),
      (bool? _, bool next) {
        _playing = next;
        if (!next) _smoothMs = _engineMs.toDouble();
      },
    );
    ref.listen<double>(
      playerControllerProvider.select((PlayerUiState s) => s.playback.speed),
      (double? _, double next) => _speed = next,
    );

    final TextTheme theme = Theme.of(context).textTheme;
    // Весь домен текста одним watch: строки зависят и от вида, и от размера,
    // и от новых настроек, а отдельные select'ы на каждую всё равно
    // перестраивали бы виджет вместе.
    final LyricsSettings lyrics = ref.watch(
      settingsControllerProvider.select((AppSettings s) => s.lyrics),
    );
    final double baseSize =
        (theme.titleLarge?.fontSize ?? 22) * lyrics.lyricsTextScale;
    final LyricsLook look = LyricsLook(
      mode: lyrics.lyricsMode,
      animation: lyrics.lyricsAnimationStyle,
      blurEnabled: lyrics.lyricsLineBlur,
      lineSpacing: lyrics.lyricsLineSpacing,
      activeScale: lyrics.effectiveActiveLineScale,
      inactiveOpacity: lyrics.lyricsInactiveOpacity,
      align: lyrics.lyricsTextAlign,
    );
    // Высота строки в раскладке: базовый кегль плюс отступы строки (10 сверху
    // и 10 снизу, см. `_LyricLine`). Крупную активную строку здесь не
    // учитываем — она нарисована масштабом и места в раскладке не занимает.
    _lineHeight = baseSize * look.lineSpacing + 20;
    _autoScroll = lyrics.lyricsAutoScroll;

    // Список отображения пересобираем перед раскладкой: он задаёт и число
    // ключей, и индексы для прокрутки.
    _refreshDisplay();

    // Видимый диапазон пересчитываем и после построения: при первом показе и
    // при смене активной строки прокрутка не срабатывает, а без пересчёта
    // размытие оставалось бы только на первой строке — то есть работало бы
    // «криво». Сам пересчёт ничего не делает, если диапазон не изменился,
    // поэтому лишних перестроек не будет.
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateVisible());

    final Widget list = LayoutBuilder(
      builder: (BuildContext context, BoxConstraints outer) {
        // Колонка не шире настройки и не шире того места, где активная строка
        // влезет даже выросши. Строка растёт масштабом от левого края, и без
        // этого запаса её конец уходил бы за край области и обрезался.
        final double room =
            math.max(0, outer.maxWidth - 2 * widget.edgePadding);
        final double growth = math.max(1, look.activeScale);
        final double configured =
            lyrics.lyricsColumnWidth.maxWidth ?? double.infinity;
        final double columnWidth = math.max(
          1,
          math.min(configured, room / growth),
        );

        return ValueListenableBuilder<int>(
          valueListenable: _activeIndex,
          builder: (BuildContext context, int active, Widget? _) {
            return ScrollConfiguration(
              behavior: const _LyricsScrollBehavior(),
              child: SingleChildScrollView(
                key: _viewportKey,
                controller: _controller,
                padding: EdgeInsets.fromLTRB(
                  widget.edgePadding,
                  72,
                  widget.edgePadding,
                  160,
                ),
                child: Align(
                  // В узком слоте (текст вместо очереди) колонку прижимаем к
                  // левому краю: по центру она оставляла отступ слева, хотя
                  // места в панели и так мало.
                  alignment: widget.edgePadding == 0
                      ? Alignment.centerLeft
                      : Alignment.center,
                  // Ширину колонки ограничиваем: строка во весь экран — это уже
                  // не текст, а полоса, и читать её неудобно. В оригинале такой
                  // ширины просто не бывает — там телефон.
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: columnWidth),
                    child: Column(
                      // Выравнивание — настройка: по центру колонки или от
                      // левого края. Габарит строк от этого не зависит.
                      crossAxisAlignment: look.isCentered
                          ? CrossAxisAlignment.center
                          : CrossAxisAlignment.start,
                      children: <Widget>[
                        // Один список на всё: настоящие строки и строки-вставки. Так
                        // вставка прокручивается, подсвечивается и тускнеет наравне
                        // с текстом — ровно как `isInstrumental` в ArchiveTune.
                        for (int i = 0; i < _display.length; i++)
                          if (_display[i].isInstrumental)
                            _InterludeLine(
                              key: _keys[i],
                              first: i == 0,
                              active: i == active,
                              startMs: _display[i].startMs,
                              endMs: _display[i].endMs,
                              distance: (i - active).abs(),
                              manualScrolling: _manualScrolling,
                              blurVisible:
                                  i >= _firstVisible && i <= _lastVisible,
                              step: _lineStep,
                              positionMs: _positionMs,
                              look: look,
                              // Пауза в тексте сдвинута оффсетом так же, как строки:
                              // чтобы попасть в её начало, сдвигаем и цель перемотки.
                              onSeek: () => ref
                                  .read(playerControllerProvider.notifier)
                                  .seek(
                                    Duration(
                                      milliseconds:
                                          _display[i].startMs + widget.offsetMs,
                                    ),
                                  ),
                            )
                          else
                            _LyricLine(
                              key: _keys[i],
                              first: i == 0,
                              // Клик по строке — переход к ней (как `LyricsClickKey` в
                              // ArchiveTune). Оффсет текста учитываем так же, как в
                              // подсветке: строка становится активной на `время + оффсет`.
                              onTap: () => ref
                                  .read(playerControllerProvider.notifier)
                                  .seek(
                                    Duration(
                                      milliseconds: widget
                                              .lines[_display[i].lineIndex]
                                              .time
                                              .inMilliseconds +
                                          widget.offsetMs,
                                    ),
                                  ),
                              index: _display[i].lineIndex,
                              line: widget.lines[_display[i].lineIndex],
                              active: i == active,
                              // До первой строки активной нет (active == -1): тогда
                              // расстояние считаем от «минус первой», чтобы строки не
                              // гасли все разом, а читались как близкие/дальние.
                              distance: (i - active).abs(),
                              manualScrolling: _manualScrolling,
                              blurVisible:
                                  i >= _firstVisible && i <= _lastVisible,
                              step: _lineStep,
                              positionMs: _positionMs,
                              words: _wordTimings(_display[i].lineIndex),
                              baseSize: baseSize,
                              look: look,
                              search: widget.search,
                              romanized:
                                  widget.romanized[_display[i].lineIndex],
                            ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );

    // Enhanced — единственный режим с другой раскладкой: на широком экране
    // активная строка уезжает в отдельную панель, список остаётся справа.
    // На узком окне он честно работает как V2: отдельной панели там негде
    // развернуться.
    final Widget content = LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        if (!look.isEnhanced || constraints.maxWidth < _enhancedBreakpoint) {
          return list;
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Expanded(
              flex: 4,
              child: _EnhancedFocus(
                lines: widget.lines,
                display: _display,
                activeIndex: _activeIndex,
                positionMs: _positionMs,
                romanized: widget.romanized,
                baseSize: baseSize,
                look: look,
                search: widget.search,
                wordsFor: _wordTimings,
              ),
            ),
            VerticalDivider(
              width: 1,
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
            Expanded(flex: 6, child: list),
          ],
        );
      },
    );

    return Listener(
      // Колесо мыши не даёт drag-уведомлений — ловим его отдельно.
      onPointerSignal: (PointerSignalEvent event) {
        if (event is PointerScrollEvent) _markManual();
      },
      child: NotificationListener<ScrollNotification>(
        onNotification: _onScrollNotification,
        child: Stack(
          children: <Widget>[
            content,
            if (_manualScrolling && _autoScroll && !widget.search.isActive)
              Positioned(
                left: 0,
                right: 0,
                bottom: 16,
                child: Center(
                  child: FilledButton.tonal(
                    onPressed: _resumeAutoScroll,
                    child: const Text('Продолжить'),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Одна строка текста: оформляется по расстоянию до активной, активная с
/// пословной разметкой рисуется «караоке».
class _LyricLine extends StatelessWidget {
  const _LyricLine({
    super.key,
    required this.first,
    required this.index,
    required this.line,
    required this.active,
    required this.distance,
    required this.manualScrolling,
    required this.blurVisible,
    required this.step,
    required this.positionMs,
    required this.words,
    required this.baseSize,
    required this.look,
    required this.search,
    this.romanized,
    this.onTap,
  });

  /// Переход к строке по клику (`LyricsClickKey` в ArchiveTune). `null` —
  /// переход выключен настройкой.
  final VoidCallback? onTap;

  /// Первая строка списка отображения — у неё нет верхнего отступа.
  final bool first;

  /// Номер строки в тексте песни. Нужен подсветке поиска: она работает в
  /// координатах настоящих строк, а не списка отображения со вставками.
  final int index;
  final TimedLyric line;
  final bool active;
  final int distance;
  final bool manualScrolling;

  /// Видна ли строка на экране прямо сейчас.
  final bool blurVisible;

  /// Во сколько раз «дальше» строка на этом экране по сравнению с телефоном.
  /// Единица — как в оригинале.
  final double step;
  final ValueNotifier<int> positionMs;
  final List<_WordTiming> words;
  final double baseSize;

  /// Режим и стиль анимации — общие для всех строк списка.
  final LyricsLook look;
  final _LyricsSearch search;

  /// Латиница под строкой; `null` — романизации нет.
  final String? romanized;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    // Между строками — `lineSpacing * 8`, где lineSpacing по умолчанию 1.3
    // (`LyricsV2.kt:677-679`).
    final EdgeInsets padding = EdgeInsets.only(top: first ? 0 : 10, bottom: 10);
    // Вся раскладка строки — из одного расчёта: кегль там не зависит от
    // активности и расстояния, поэтому смена активной строки не меняет
    // габарит и список стоит на месте.
    final LyricsLineLayout layout = look.layoutFor(
      baseSize: baseSize,
      distance: distance,
      step: step,
      active: active,
      manual: manualScrolling,
      visible: blurVisible,
    );
    final double targetAlpha = layout.alpha;
    final double targetBlur = layout.blur;
    final double fontSize = layout.fontSize;
    final LyricsAnimationProfile profile = look.profile;
    // Стиль «Нет» не должен оставлять даже размытие: оно тоже движение.
    final Duration blurDuration = profile.enter.duration == Duration.zero
        ? Duration.zero
        : AppMotion.lyricsLineBlur.duration;

    Widget buildContent(double alpha, double blur) {
      Widget content = active && words.isNotEmpty && !search.isActive
          ? _karaoke(scheme)
          : _staticText(scheme, alpha, fontSize);
      if (blur > 0.1) {
        content = ImageFiltered(
          imageFilter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
          child: content,
        );
      }
      return content;
    }

    final Widget body = Padding(
      padding: padding,
      // Строка перерисовывается отдельно от соседей: при появлении активной
      // строки и подсветке слов перерисовывается только её слой.
      child: RepaintBoundary(
        child: TweenAnimationBuilder<double>(
          // Прозрачность: активная строка загорается быстрее, чем гаснет
          // (`LyricsV2.kt:609-617`). Стиль задаёт только длительность и кривую.
          tween: Tween<double>(begin: targetAlpha, end: targetAlpha),
          duration: active ? profile.enter.duration : profile.exit.duration,
          curve: active ? profile.enter.curve : profile.exit.curve,
          builder: (BuildContext context, double alpha, Widget? _) {
            return TweenAnimationBuilder<double>(
              // Размытие: 300 мс (`LyricsV2.kt:591-599`).
              tween: Tween<double>(begin: targetBlur, end: targetBlur),
              duration: blurDuration,
              curve: AppMotion.lyricsLineBlur.curve,
              builder: (BuildContext context, double blur, Widget? _) {
                // Масштаб нужен только в момент появления: ключ по `active`
                // перезапускает твин при входе в активное состояние, а при
                // уходе строка не «сжимается» обратно.
                return TweenAnimationBuilder<double>(
                  key: ValueKey<bool>(active),
                  tween: Tween<double>(
                    begin: active ? profile.fromScale : look.restingScale,
                    end: active ? 1 : look.restingScale,
                  ),
                  duration: profile.enter.duration,
                  curve: profile.enter.curve,
                  child: buildContent(alpha, blur),
                  builder:
                      (BuildContext context, double scaleValue, Widget? child) {
                    // Романизация идёт отдельной строкой под оригиналом: мельче
                    // и приглушённее, чтобы латиница оставалась подсказкой, а не
                    // заменяла текст песни. Внутри масштаба — чтобы её высота
                    // тоже не зависела от того, активна строка или нет.
                    final Widget content = romanized == null
                        ? child!
                        : Column(
                            crossAxisAlignment: look.isCentered
                                ? CrossAxisAlignment.center
                                : CrossAxisAlignment.start,
                            children: <Widget>[
                              child!,
                              Text(
                                romanized!,
                                textAlign: look.isCentered
                                    ? TextAlign.center
                                    : TextAlign.start,
                                style: TextStyle(
                                  height: look.lineSpacing,
                                  fontSize: fontSize * 0.7,
                                  fontWeight: FontWeight.w500,
                                  color: scheme.onSurface.withValues(
                                    alpha: alpha * 0.7,
                                  ),
                                ),
                              ),
                            ],
                          );
                    // Размер строки — только отрисовка: `Transform.scale` не
                    // трогает раскладку, поэтому крупная активная строка не
                    // раздвигает соседей.
                    return Transform.scale(
                      scale: scaleValue * layout.scale,
                      alignment: look.scaleAlignment,
                      child: content,
                    );
                  },
                );
              },
            );
          },
        ),
      ),
    );

    if (onTap == null) return body;
    return GestureDetector(
      // Клик по строке — переход к ней. `opaque`, чтобы нажатие ловилось и в
      // отступах строки, а не только по буквам.
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: body,
    );
  }

  /// Обычная строка: цвет по прозрачности строки, запрос поиска подсвечен.
  Widget _staticText(ColorScheme scheme, double alpha, double fontSize) {
    final TextAlign textAlign =
        look.isCentered ? TextAlign.center : TextAlign.start;
    final TextStyle baseStyle = TextStyle(
      height: look.lineSpacing,
      fontSize: fontSize,
      fontWeight: look.weight(active),
      color: scheme.onSurface.withValues(alpha: alpha),
    );
    if (!search.isActive) {
      return Text(line.text, style: baseStyle, textAlign: textAlign);
    }

    final TextStyle matchStyle = baseStyle.copyWith(
      backgroundColor: scheme.primary.withValues(alpha: 0.28),
      color: scheme.onSurface,
      fontWeight: FontWeight.w700,
    );
    final TextStyle currentStyle = baseStyle.copyWith(
      backgroundColor: scheme.primary,
      color: scheme.onPrimary,
      fontWeight: FontWeight.w700,
    );
    return Text.rich(
      TextSpan(
        children: _highlightSpans(
          line.text,
          search.query,
          matchStyle: search.currentLine == index ? currentStyle : matchStyle,
        ),
      ),
      style: baseStyle,
      textAlign: textAlign,
    );
  }

  /// Активная строка: слова наливаются по мере пения. Времена слов приходят
  /// из разметки, а без неё — из времени строки (`_proportionalWordTimings`).
  Widget _karaoke(ColorScheme scheme) {
    return _KaraokeLine(
      words: words,
      positionMs: positionMs,
      baseStyle: TextStyle(
        height: look.lineSpacing,
        fontSize: baseSize,
        fontWeight: look.weight(true),
      ),
      dimColor: scheme.onSurfaceVariant,
      fullColor: scheme.primary,
      textAlign: look.isCentered ? TextAlign.center : TextAlign.start,
      glowFactor: look.profile.wordGlow,
    );
  }
}

/// Строка-вставка инструментального проигрыша: нота, которая заливается
/// снизу вверх по ходу паузы (`LyricsV2.kt`, instrumental-строка).
///
/// Она живёт в общем списке строк, поэтому её видно, к ней ведёт автопрокрутка
/// и она гаснет по расстоянию вместе с текстом. Никаких подписей и цифр нет:
/// приглушённая нота — это фон, полный цвет — уже проигранная часть паузы,
/// так что по одной фигуре видно и «здесь пауза», и «сколько ещё ждать».
class _InterludeLine extends StatelessWidget {
  const _InterludeLine({
    super.key,
    required this.first,
    required this.active,
    required this.startMs,
    required this.endMs,
    required this.distance,
    required this.manualScrolling,
    required this.blurVisible,
    required this.step,
    required this.positionMs,
    required this.look,
    required this.onSeek,
  });

  /// Первая строка списка — у неё нет верхнего отступа.
  final bool first;

  /// Пауза идёт прямо сейчас: строка подсвечена, как активная.
  final bool active;

  /// Начало и конец паузы — по ним считается доля заливки.
  final int startMs;
  final int endMs;

  final int distance;
  final bool manualScrolling;

  /// Видна ли строка на экране прямо сейчас.
  final bool blurVisible;

  /// Во сколько раз «дальше» строка на этом экране по сравнению с телефоном.
  final double step;
  final ValueNotifier<int> positionMs;

  /// Режим и стиль анимации — те же, что у строк текста.
  final LyricsLook look;

  /// Клик по ноте — перемотка на начало паузы.
  final VoidCallback onSeek;

  /// Прозрачность ноты по расстоянию: как у строк, но с таблицей вставки.
  double get _alpha {
    if (active) return 1;
    if (look.isClassic) {
      return (tableValue(
                manualScrolling ? _manualAlphaTable : _interludeAlphaTable,
                distance / step,
              ) *
              look.inactiveOpacity)
          .clamp(0.0, 1.0);
    }
    // В новых режимах нота гаснет вместе со строками, но не ниже порога:
    // совсем погасшая нота теряла бы смысл — по ней видно, что здесь пауза.
    return math.max(
      _inactiveAlpha,
      look.alpha(distance, step, manual: manualScrolling, active: false),
    );
  }

  /// Доля заливки: до паузы 0, после 1. Считаем по позиции, а не по таймеру,
  /// чтобы при перемотке она сразу оказалась верной.
  double _fillFraction(int positionMs) {
    if (endMs <= startMs) return positionMs >= endMs ? 1 : 0;
    return ((positionMs - startMs) / (endMs - startMs)).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    // Отступы как у обычной строки — иначе список прыгал бы на месте вставки.
    final EdgeInsets padding = EdgeInsets.only(top: first ? 0 : 10, bottom: 10);
    final double targetAlpha = _alpha;
    final double targetBlur = look.blur(
      distance,
      step,
      manual: manualScrolling,
      active: active,
      visible: blurVisible,
    );
    final LyricsAnimationProfile profile = look.profile;
    final Duration blurDuration = profile.enter.duration == Duration.zero
        ? Duration.zero
        : AppMotion.lyricsLineBlur.duration;

    return Padding(
      padding: padding,
      child: RepaintBoundary(
        child: TweenAnimationBuilder<double>(
          // Прозрачность: активная строка загорается быстрее, чем гаснет
          // (`LyricsV2.kt:609-617`). Стиль задаёт длительность и кривую.
          tween: Tween<double>(begin: targetAlpha, end: targetAlpha),
          duration: active ? profile.enter.duration : profile.exit.duration,
          curve: active ? profile.enter.curve : profile.exit.curve,
          builder: (BuildContext context, double alpha, Widget? _) {
            return TweenAnimationBuilder<double>(
              // Размытие: 300 мс (`LyricsV2.kt:591-599`).
              tween: Tween<double>(begin: targetBlur, end: targetBlur),
              duration: blurDuration,
              curve: AppMotion.lyricsLineBlur.curve,
              builder: (BuildContext context, double blur, Widget? _) {
                final Widget note = ValueListenableBuilder<int>(
                  valueListenable: positionMs,
                  builder: (BuildContext context, int pos, Widget? _) =>
                      _FillNote(
                    fraction: _fillFraction(pos),
                    dimColor: scheme.onSurface.withValues(
                      alpha: _inactiveAlpha,
                    ),
                    fullColor: scheme.onSurface,
                    onTap: onSeek,
                  ),
                );
                final Widget filtered = blur > 0.1
                    ? ImageFiltered(
                        imageFilter: ui.ImageFilter.blur(
                          sigmaX: blur,
                          sigmaY: blur,
                        ),
                        child: note,
                      )
                    : note;
                return TweenAnimationBuilder<double>(
                  key: ValueKey<bool>(active),
                  tween: Tween<double>(
                    begin: active ? profile.fromScale : look.restingScale,
                    end: active ? 1 : look.restingScale,
                  ),
                  duration: profile.enter.duration,
                  curve: profile.enter.curve,
                  builder:
                      (BuildContext context, double scaleValue, Widget? child) {
                    return Opacity(
                      opacity: alpha.clamp(0.0, 1.0),
                      child: Transform.scale(
                        scale: scaleValue,
                        alignment: Alignment.centerLeft,
                        child: child,
                      ),
                    );
                  },
                  child: filtered,
                );
              },
            );
          },
        ),
      ),
    );
  }
}

/// Панель активной строки для режима Enhanced.
///
/// На широком экране текст песни делится на две части: слева — то, что поётся
/// сейчас, крупно и с прогрессом строки, справа — весь список для контекста и
/// поиска. Панель не прокручивается и живёт вне списка, поэтому автопрокрутка,
/// клик по строке и оффсет продолжают работать как раньше.
class _EnhancedFocus extends StatelessWidget {
  const _EnhancedFocus({
    required this.lines,
    required this.display,
    required this.activeIndex,
    required this.positionMs,
    required this.romanized,
    required this.baseSize,
    required this.look,
    required this.search,
    required this.wordsFor,
  });

  final List<TimedLyric> lines;
  final List<_DisplayLine> display;
  final ValueNotifier<int> activeIndex;
  final ValueNotifier<int> positionMs;
  final Map<int, String> romanized;
  final double baseSize;
  final LyricsLook look;
  final _LyricsSearch search;
  final List<_WordTiming> Function(int lineIndex) wordsFor;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final LyricsAnimationProfile profile = look.profile;
    final double fontSize = baseSize * 1.85;

    return ValueListenableBuilder<int>(
      valueListenable: activeIndex,
      builder: (BuildContext context, int active, Widget? _) {
        final bool valid = active >= 0 && active < display.length;
        final _DisplayLine? current = valid ? display[active] : null;
        final TimedLyric? line = current != null && !current.isInstrumental
            ? lines[current.lineIndex]
            : null;
        final String? latin = current != null && !current.isInstrumental
            ? romanized[current.lineIndex]
            : null;
        final _DisplayLine? next =
            valid && active + 1 < display.length ? display[active + 1] : null;
        final String? nextText = next != null && !next.isInstrumental
            ? lines[next.lineIndex].text
            : null;

        final Widget activePart;
        if (current != null && current.isInstrumental) {
          activePart = Row(
            children: <Widget>[
              Icon(Icons.music_note, size: fontSize, color: scheme.onSurface),
              const SizedBox(width: 12),
              Text(
                'Проигрыш',
                style: TextStyle(
                  height: look.lineSpacing,
                  fontSize: fontSize * 0.6,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurface.withValues(alpha: 0.7),
                ),
              ),
            ],
          );
        } else if (line != null) {
          activePart = _text(scheme, line, current!.lineIndex, fontSize);
        } else {
          // До первой строки панель не пустует: она показывает, что текст
          // начнётся, а не что он сломался.
          activePart = Text(
            'Текст начнётся с первым куплетом',
            style: TextStyle(
              height: look.lineSpacing,
              fontSize: fontSize * 0.45,
              color: scheme.onSurfaceVariant,
            ),
          );
        }

        final Widget animated = TweenAnimationBuilder<double>(
          // Ключ по номеру строки: панель «въезжает» один раз на строку и
          // дальше стоит неподвижно — вечной анимации здесь нет.
          key: ValueKey<int>(active),
          tween: Tween<double>(begin: profile.fromScale, end: 1),
          duration: profile.enter.duration,
          curve: profile.enter.curve,
          builder: (BuildContext context, double value, Widget? child) {
            return Opacity(
              opacity: (0.5 + 0.5 * value).clamp(0.0, 1.0),
              child: Transform.scale(
                scale: value,
                alignment: Alignment.centerLeft,
                child: child,
              ),
            );
          },
          child: activePart,
        );

        return RepaintBoundary(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(32, 40, 32, 32),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (current != null) ...<Widget>[
                  Text(
                    'СЕЙЧАС',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          letterSpacing: 1.4,
                          color: scheme.onSurfaceVariant,
                        ),
                  ),
                  const SizedBox(height: 12),
                ],
                animated,
                if (latin != null) ...<Widget>[
                  const SizedBox(height: 8),
                  Text(
                    latin,
                    style: TextStyle(
                      height: look.lineSpacing,
                      fontSize: fontSize * 0.42,
                      fontWeight: FontWeight.w500,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
                if (current != null) ...<Widget>[
                  const SizedBox(height: 20),
                  _FocusProgress(
                    startMs: current.startMs,
                    endMs: current.endMs,
                    positionMs: positionMs,
                    color: scheme.primary,
                  ),
                  if (nextText != null) ...<Widget>[
                    const SizedBox(height: 20),
                    Text(
                      nextText,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        height: look.lineSpacing,
                        fontSize: fontSize * 0.34,
                        fontWeight: FontWeight.w500,
                        color: scheme.onSurface.withValues(alpha: 0.45),
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  /// Крупная активная строка: «караоке» по словам, а во время поиска —
  /// обычный текст с подсветкой совпадения.
  Widget _text(
    ColorScheme scheme,
    TimedLyric line,
    int lineIndex,
    double fontSize,
  ) {
    final List<_WordTiming> words = wordsFor(lineIndex);
    if (words.isNotEmpty && !search.isActive) {
      return _KaraokeLine(
        words: words,
        positionMs: positionMs,
        baseStyle: TextStyle(
          height: look.lineSpacing,
          fontSize: fontSize,
          fontWeight: FontWeight.w800,
        ),
        dimColor: scheme.onSurfaceVariant,
        fullColor: scheme.primary,
        glowFactor: look.profile.wordGlow,
      );
    }

    final TextStyle baseStyle = TextStyle(
      height: look.lineSpacing,
      fontSize: fontSize,
      fontWeight: FontWeight.w800,
      color: scheme.onSurface,
    );
    if (!search.isActive) return Text(line.text, style: baseStyle);
    final TextStyle matchStyle = baseStyle.copyWith(
      backgroundColor: scheme.primary.withValues(alpha: 0.28),
      color: scheme.onSurface,
    );
    return Text.rich(
      TextSpan(
        children: _highlightSpans(
          line.text,
          search.query,
          matchStyle: matchStyle,
        ),
      ),
      style: baseStyle,
    );
  }
}

/// Тонкая полоса прогресса текущей строки: заполняется от её начала до конца.
class _FocusProgress extends StatelessWidget {
  const _FocusProgress({
    required this.startMs,
    required this.endMs,
    required this.positionMs,
    required this.color,
  });

  final int startMs;
  final int endMs;
  final ValueNotifier<int> positionMs;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: ValueListenableBuilder<int>(
        valueListenable: positionMs,
        builder: (BuildContext context, int pos, Widget? _) {
          final double value = endMs <= startMs
              ? (pos >= endMs ? 1 : 0)
              : ((pos - startMs) / (endMs - startMs)).clamp(0.0, 1.0);
          return ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: value,
              minHeight: 3,
              color: color,
              backgroundColor: color.withValues(alpha: 0.16),
            ),
          );
        },
      ),
    );
  }
}

/// Нота, залитая снизу вверх на [fraction]: фон — приглушённый глиф, заливка —
/// тот же глиф полным цветом, обрезанный по уровню.
class _FillNote extends StatefulWidget {
  const _FillNote({
    required this.fraction,
    required this.dimColor,
    required this.fullColor,
    required this.onTap,
  });

  /// Доля заливки снизу вверх, 0…1.
  final double fraction;
  final Color dimColor;
  final Color fullColor;
  final VoidCallback onTap;

  @override
  State<_FillNote> createState() => _FillNoteState();
}

class _FillNoteState extends State<_FillNote>
    with SingleTickerProviderStateMixin {
  /// Пружина, а не линейная анимация: при перемотке доля догоняет новую
  /// позицию мягко, без рывка, и сразу перестаёт дёргаться.
  late final AnimationController _fill = AnimationController.unbounded(
    vsync: this,
    value: widget.fraction,
  );

  @override
  void didUpdateWidget(covariant _FillNote oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.fraction != oldWidget.fraction) {
      // Перезапуск пружины с текущей скоростью: так доля едет непрерывно,
      // хотя цель обновляется каждый кадр.
      _fill.animateWith(
        SpringSimulation(
          _interludeFillSpring,
          _fill.value,
          widget.fraction,
          _fill.velocity,
        ),
      );
    }
  }

  @override
  void dispose() {
    _fill.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: widget.onTap,
      child: SizedBox(
        width: _interludeNoteSize,
        height: _interludeNoteSize,
        child: AnimatedBuilder(
          animation: _fill,
          builder: (BuildContext context, Widget? _) => CustomPaint(
            painter: _NoteFillPainter(
              fraction: _fill.value.clamp(0.0, 1.0),
              dimColor: widget.dimColor,
              fullColor: widget.fullColor,
            ),
          ),
        ),
      ),
    );
  }
}

/// Рисует ноту: целиком приглушённым цветом и залитую часть полным.
class _NoteFillPainter extends CustomPainter {
  const _NoteFillPainter({
    required this.fraction,
    required this.dimColor,
    required this.fullColor,
  });

  final double fraction;
  final Color dimColor;
  final Color fullColor;

  @override
  void paint(Canvas canvas, Size size) {
    // Фон — вся нота: пока пауза не началась, видна только она, и уже понятно,
    // что здесь будет проигрыш.
    _paintGlyph(canvas, size, dimColor);
    if (fraction <= 0) return;
    // Заливка — та же нота полным цветом, обрезанная снизу: залитая часть
    // растёт снизу вверх, как уровень.
    canvas.save();
    canvas.clipRect(
      Rect.fromLTRB(0, size.height * (1 - fraction), size.width, size.height),
    );
    _paintGlyph(canvas, size, fullColor);
    canvas.restore();
  }

  void _paintGlyph(Canvas canvas, Size size, Color color) {
    final TextPainter painter = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(Icons.music_note.codePoint),
        style: TextStyle(
          fontSize: size.width,
          fontFamily: Icons.music_note.fontFamily,
          package: Icons.music_note.fontPackage,
          color: color,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    // Центрируем глиф: иначе нота прижалась бы к левому верхнему углу.
    painter.paint(
      canvas,
      Offset(
        (size.width - painter.width) / 2,
        (size.height - painter.height) / 2,
      ),
    );
  }

  @override
  bool shouldRepaint(covariant _NoteFillPainter oldDelegate) =>
      oldDelegate.fraction != fraction ||
      oldDelegate.dimColor != dimColor ||
      oldDelegate.fullColor != fullColor;
}

/// Строка «караоке»: каждое слово — отдельный участок [TextSpan], цвет которого
/// ведёт от приглушённого к primary по прогрессу слова. Поэтому строка
/// наливается слово за словом, а не целиком. Позиция приходит из общего
/// источника — свой таймер с опросом не нужен.
class _KaraokeLine extends StatelessWidget {
  const _KaraokeLine({
    required this.words,
    required this.positionMs,
    required this.baseStyle,
    required this.dimColor,
    required this.fullColor,
    this.textAlign = TextAlign.start,
    this.glowFactor = 1,
  });

  final List<_WordTiming> words;
  final ValueNotifier<int> positionMs;

  /// Базовый стиль строки: кегль, межстрочный интервал, начертание.
  final TextStyle baseStyle;

  /// Цвет ещё не пропетого слова.
  final Color dimColor;

  /// Цвет пропетого слова.
  final Color fullColor;

  final TextAlign textAlign;

  /// Множитель свечения поющегося слова из профиля анимации.
  final double glowFactor;

  @override
  Widget build(BuildContext context) {
    // Анимации выключены — подсветка без интерполяции: слово загорается сразу
    // на своей метке. Учитываем и системную настройку, и настройку приложения.
    final bool smooth = !MediaQuery.disableAnimationsOf(context) &&
        !AppMotion.animationsDisabled;

    return RepaintBoundary(
      child: ValueListenableBuilder<int>(
        valueListenable: positionMs,
        builder: (BuildContext context, int pos, Widget? _) {
          return Text.rich(
            TextSpan(children: _spans(pos, smooth)),
            style: baseStyle.copyWith(color: dimColor),
            textAlign: textAlign,
          );
        },
      ),
    );
  }

  /// Участки строки: слово и отделяющий его пробел.
  List<InlineSpan> _spans(int pos, bool smooth) {
    return List<InlineSpan>.generate(words.length, (int i) {
      final _WordTiming word = words[i];
      final double progress = _progress(word, pos);
      final bool singing = progress > 0 && progress < 1;

      // Пружина: expressive-кривая даёт «отдачу», но за цель цвет не уводим.
      final double eased = smooth
          ? MotionCurve.expressiveSpatial.transform(progress).clamp(0.0, 1.0)
          : (progress > 0 ? 1 : 0);

      // Свечение только у поющегося слова, максимум к половине слова
      // (`LyricsV2.kt:1223-1228`).
      final double glow =
          smooth && singing ? math.min(1, progress * 2) * glowFactor : 0;

      final bool last = i == words.length - 1;
      return TextSpan(
        // Пробел после слова сохраняем — иначе слова слиплись бы.
        text: last ? word.text : '${word.text} ',
        style: TextStyle(
          color: Color.lerp(dimColor, fullColor, eased),
          // Активное слово чуть жирнее — видно, какое поётся сейчас.
          fontWeight: singing ? FontWeight.w700 : null,
          shadows: glow > 0
              ? <Shadow>[
                  Shadow(
                    color: fullColor.withValues(alpha: glow * 0.45),
                    blurRadius: math.max(1, glow * 12),
                  ),
                ]
              : null,
        ),
      );
    });
  }

  /// Прогресс слова 0…1 по текущей позиции.
  double _progress(_WordTiming word, int pos) {
    if (pos <= word.startMs) return 0;
    if (pos >= word.endMs) return 1;
    final int duration = math.max(1, word.endMs - word.startMs);
    return ((pos - word.startMs) / duration).clamp(0.0, 1.0);
  }
}
