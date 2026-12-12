import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/layout.dart';
import '../../core/theme/motion.dart';
import '../../state/player_controller.dart';

// Таймер сна: остановить музыку через N минут или после текущего трека.
//
// Общий файл для двух точек входа — меню плеера и строки в настройках:
// набор вариантов и применение выбора должны совпадать, иначе «5 минут» в
// разных местах означали бы разное. Состояние при этом одно — поле
// `PlayerUiState.sleepTimer` в контроллере, поэтому выбор из настроек сразу
// виден в плеере и наоборот.

/// Варианты отсчёта в минутах — как в ArchiveTune (`playback/SleepTimer.kt`).
const List<int> kSleepTimerMinutes = <int>[5, 10, 15, 30, 45, 60];

/// Диапазон кругового выбора: крайние деления шкалы.
const int _dialMinMinutes = 5;
const int _dialMaxMinutes = 60;

/// Дуга циферблата — 270° с разрывом снизу, как у «циферблата» ArchiveTune.
const double _dialStartAngle = math.pi * 3 / 4;
const double _dialSweepAngle = math.pi * 3 / 2;

/// Подпись состояния таймера для строки настроек, пункта меню и подсказки.
String sleepTimerLabel(int value) {
  if (value == kSleepTimerAfterTrack) return 'После текущего трека';
  if (value > 0) return '$value мин';
  return 'Выключен';
}

/// Открывает лист таймера сна и применяет выбранное.
///
/// Лист живёт дольше одного кадра: пока он открыт, контроллер продолжает
/// отсчёт, а сам лист показывает остаток и кнопки «продлить»/«остановить».
Future<void> showSleepTimerMenu(BuildContext context, WidgetRef ref) {
  return showModalBottomSheet<void>(
    context: context,
    // Содержимое выше стандартной половины экрана: циферблат, состояние и
    // кнопки не должны уезжать под прокрутку на низком окне.
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    // На широком окне лист не растягивается на всю ширину, а читается
    // колонкой по центру — как карточка, а не как полоса у края.
    constraints: const BoxConstraints(maxWidth: 520),
    sheetAnimationStyle: AppMotion.elementMoveEnter.style,
    builder: (BuildContext sheetContext) => const SleepTimerSheet(),
  );
}

/// Содержимое листа таймера сна.
///
/// Отдельный виджет, а не набор замыканий в [showModalBottomSheet]: состояние
/// выбора (минуты, тумблер «после трека») должно переживать пересборку на
/// каждом тике отсчёта, иначе ползунок возвращался бы к состоянию контроллера
/// раз в секунду.
class SleepTimerSheet extends ConsumerStatefulWidget {
  const SleepTimerSheet({super.key});

  /// Ширина колонки содержимого: на листе в 520 px элементы не должны
  /// разъезжаться по краям.
  static const double contentWidth = 400;

  @override
  ConsumerState<SleepTimerSheet> createState() => _SleepTimerSheetState();
}

class _SleepTimerSheetState extends ConsumerState<SleepTimerSheet> {
  /// Выбранные минуты до нажатия «Готово». Отдельно от контроллера: у
  /// включённого таймера там лежит остаток, и перетаскивание ползунка не
  /// должно менять отсчёт до подтверждения.
  late int _minutes;
  late bool _afterTrack;

  /// Менял ли пользователь что-нибудь руками. Нужно, чтобы «Готово» без
  /// правок не перезапускало идущий отсчёт с округлением вверх.
  bool _edited = false;

  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    final PlayerUiState state = ref.read(playerControllerProvider);
    _afterTrack = state.sleepTimer == kSleepTimerAfterTrack;
    _minutes = _initialMinutes(state);
    _startTickerIfNeeded();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  int _initialMinutes(PlayerUiState state) {
    final Duration? remaining =
        ref.read(playerControllerProvider.notifier).sleepTimerRemaining;
    if (remaining != null) {
      return _clampMinutes((remaining.inSeconds / 60).ceil());
    }
    if (state.sleepTimer > 0) return _clampMinutes(state.sleepTimer);
    // Значение по умолчанию: 30 минут — середина шкалы и самый частый выбор.
    return 30;
  }

  int _clampMinutes(int value) =>
      value.clamp(_dialMinMinutes, _dialMaxMinutes).toInt();

  void _startTickerIfNeeded() {
    final bool active =
        ref.read(playerControllerProvider.notifier).sleepTimerRemaining != null;
    if (!active || _ticker != null) return;
    // Раз в секунду, а не раз в минуту: цифры остатка показывают секунды,
    // и подпись должна идти ровно, даже если минутный тик контроллера
    // пришёлся на границу.
    _ticker = Timer.periodic(const Duration(seconds: 1), (Timer _) {
      if (mounted) setState(() {});
    });
  }

  void _selectMinutes(int value) {
    final int next = _clampMinutes(value);
    // Дуга и «после трека» — взаимоисключающие режимы: выбор минут снимает
    // тумблер, иначе «Готово» применило бы только один из них.
    if (next == _minutes && !_afterTrack) return;
    setState(() {
      _minutes = next;
      _afterTrack = false;
      _edited = true;
    });
  }

  void _setAfterTrack(bool value) {
    setState(() {
      _afterTrack = value;
      _edited = true;
    });
  }

  void _apply() {
    final PlayerController controller =
        ref.read(playerControllerProvider.notifier);
    final int current = ref.read(playerControllerProvider).sleepTimer;
    if (_afterTrack) {
      if (current != kSleepTimerAfterTrack) {
        controller.startSleepTimer(kSleepTimerAfterTrack);
      }
    } else if (_edited || current == 0 || current == kSleepTimerAfterTrack) {
      controller.startSleepTimer(_minutes);
    }
    Navigator.of(context).pop();
  }

  void _cancel() {
    ref.read(playerControllerProvider.notifier).clearSleepTimer();
    Navigator.of(context).pop();
  }

  void _extend() {
    ref.read(playerControllerProvider.notifier).extendSleepTimer();
    _startTickerIfNeeded();
    setState(() {});
  }

  void _stop() {
    ref.read(playerControllerProvider.notifier).clearSleepTimer();
    setState(() {
      _afterTrack = false;
      _edited = false;
    });
    // Останавливать тик нужно здесь же: следующий кадр уже без остатка.
    _ticker?.cancel();
    _ticker = null;
  }

  String _statusText(Duration? remaining) {
    if (_afterTrack) return 'Остановит после текущего трека';
    if (remaining != null) return 'Идёт обратный отсчёт';
    return 'Таймер не задан — музыка будет играть';
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    // Пересборка на смену состояния нужна и без чтения значения: остаток и
    // подпись приходят из контроллера, а `ref.listen` ниже только заводит и
    // останавливает секундный тик.
    ref.watch(playerControllerProvider.select((PlayerUiState s) => s.sleepTimer));
    final Duration? remaining =
        ref.read(playerControllerProvider.notifier).sleepTimerRemaining;

    // Тумблер — локальное намерение, а фактическое состояние таймера живёт в
    // контроллере. Если снаружи таймер сняли, тик останавливается сам.
    ref.listen<int>(
      playerControllerProvider.select((PlayerUiState s) => s.sleepTimer),
      (int? previous, int next) {
        _startTickerIfNeeded();
        if (next == 0) {
          _ticker?.cancel();
          _ticker = null;
        }
      },
    );

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          AppLayout.gutter,
          0,
          AppLayout.gutter,
          AppLayout.radiusL,
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: SleepTimerSheet.contentWidth,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _Header(
                  title: 'Таймер сна',
                  status: _statusText(remaining),
                  minutes: _minutes,
                ),
                const SizedBox(height: 12),
                Center(
                  child: _SleepTimerDial(
                    minutes: _minutes,
                    enabled: !_afterTrack,
                    onChanged: _selectMinutes,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _afterTrack
                      ? 'Потяните дугу, чтобы вернуться к отсчёту по минутам'
                      : 'Тяните по дуге, крутите колесо или жмите стрелки',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                if (remaining != null) ...<Widget>[
                  const SizedBox(height: 12),
                  _Countdown(
                    remaining: remaining,
                    onExtend: _extend,
                    onStop: _stop,
                  ),
                ],
                const SizedBox(height: 12),
                _AfterTrackRow(
                  value: _afterTrack,
                  onChanged: _setAfterTrack,
                ),
                const SizedBox(height: 16),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: FilledButton.tonal(
                        onPressed: _cancel,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 52),
                          backgroundColor: scheme.surfaceContainerHighest,
                          foregroundColor: scheme.primary,
                        ),
                        child: const Text('Отмена'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        onPressed: _apply,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 52),
                        ),
                        child: const Text('Готово'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Шапка листа: надзаголовок, название, состояние словами и луна.
class _Header extends StatelessWidget {
  const _Header({
    required this.title,
    required this.status,
    required this.minutes,
  });

  final String title;
  final String status;

  /// 5…60 — для наклона луны: ближе к максимуму она «склоняется» сильнее.
  final int minutes;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final double progress =
        (minutes - _dialMinMinutes) / (_dialMaxMinutes - _dialMinMinutes);

    return Row(
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'ВОСПРОИЗВЕДЕНИЕ',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  letterSpacing: 1.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                status,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHigh,
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: AnimatedRotation(
            // Луна наклоняется по мере роста выбранного времени — тот же
            // приём, что в ArchiveTune, но без отдельного контроллера.
            turns: -0.08 * progress,
            duration: AppMotion.elementMoveSmall.duration,
            curve: AppMotion.elementMoveSmall.curve,
            child: Icon(Icons.bedtime, size: 26, color: scheme.primary),
          ),
        ),
      ],
    );
  }
}

/// Круговой выбор минут: дуга на 270°, деления, ползунок и крупное значение.
class _SleepTimerDial extends StatefulWidget {
  const _SleepTimerDial({
    required this.minutes,
    required this.enabled,
    required this.onChanged,
  });

  final int minutes;

  /// Ложь — выбран режим «после текущего трека»: дуга гаснет, но остаётся
  /// кликабельной, чтобы вернуть выбор минут.
  final bool enabled;
  final ValueChanged<int> onChanged;

  @override
  State<_SleepTimerDial> createState() => _SleepTimerDialState();
}

class _SleepTimerDialState extends State<_SleepTimerDial> {
  final FocusNode _focus = FocusNode(debugLabel: 'SleepTimerDial');
  final GlobalKey _dialKey = GlobalKey();
  bool _dragging = false;
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocusChanged);
    _focus.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (_focused != _focus.hasFocus) {
      setState(() => _focused = _focus.hasFocus);
    }
  }

  void _set(int value) {
    final int next =
        value.clamp(_dialMinMinutes, _dialMaxMinutes).toInt();
    if (next != widget.minutes) widget.onChanged(next);
  }

  /// Переводит точку на дуге в минуты.
  ///
  /// Разрыв снизу не «проскакивает»: точка в нём прижимается к ближнему краю
  /// шкалы, иначе ползунок перепрыгивал бы с 60 на 5 через пустоту.
  void _applyOffset(Offset local, Size size) {
    final Offset center = size.center(Offset.zero);
    final Offset vector = local - center;
    final double radius = _trackRadius(size.width);
    if (vector.distance < radius * 0.35) return;

    double angle = math.atan2(vector.dy, vector.dx);
    const double fullTurn = math.pi * 2;
    while (angle < _dialStartAngle) {
      angle += fullTurn;
    }
    final double endAngle = _dialStartAngle + _dialSweepAngle;
    if (angle > endAngle) {
      final double toEnd = angle - endAngle;
      final double toStart = _dialStartAngle + fullTurn - angle;
      angle = toEnd <= toStart ? endAngle : _dialStartAngle;
    }
    final double fraction =
        ((angle - _dialStartAngle) / _dialSweepAngle).clamp(0.0, 1.0);
    _set((_dialMinMinutes + fraction * (_dialMaxMinutes - _dialMinMinutes))
        .round());
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final int step = HardwareKeyboard.instance.isShiftPressed ? 5 : 1;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowUp:
      case LogicalKeyboardKey.arrowRight:
        _set(widget.minutes + step);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowDown:
      case LogicalKeyboardKey.arrowLeft:
        _set(widget.minutes - step);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.pageUp:
        _set(widget.minutes + 5);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.pageDown:
        _set(widget.minutes - 5);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.home:
        _set(_dialMinMinutes);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.end:
        _set(_dialMaxMinutes);
        return KeyEventResult.handled;
      default:
        return KeyEventResult.ignored;
    }
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) return;
    // Регистрируемся в общем распознавателе: иначе горизонтальная прокрутка
    // листа под колесом «съедала» бы событие и значение не менялось.
    GestureBinding.instance.pointerSignalResolver.register(
      event,
      (PointerSignalEvent resolved) {
        if (resolved is! PointerScrollEvent) return;
        _set(widget.minutes + (resolved.scrollDelta.dy > 0 ? -5 : 5));
      },
    );
  }

  double _trackRadius(double side) => side / 2 - 18;

  /// Пересчитывает значение по глобальной точке: нестандартный распознаватель
  /// ниже отдаёт только её, без локальных координат.
  void _applyGlobal(Offset global) {
    final RenderObject? object = _dialKey.currentContext?.findRenderObject();
    if (object is! RenderBox || !object.hasSize) return;
    _applyOffset(object.globalToLocal(global), object.size);
  }

  void _endDrag() {
    if (mounted) setState(() => _dragging = false);
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final bool enabled = widget.enabled;
    final Color accent = enabled ? scheme.primary : scheme.onSurfaceVariant;
    final TextStyle valueStyle = (theme.textTheme.displayMedium ??
            const TextStyle(fontSize: 45))
        .copyWith(
      fontWeight: FontWeight.w800,
      height: 1,
      letterSpacing: -1,
      color: enabled
          ? scheme.onSurface
          : scheme.onSurface.withValues(alpha: 0.45),
    );

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double available = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : SleepTimerSheet.contentWidth;
        final double side = math.min(available, 280);
        final Size size = Size.square(side);
        final double fraction = (widget.minutes - _dialMinMinutes) /
            (_dialMaxMinutes - _dialMinMinutes);

        return Focus(
          focusNode: _focus,
          onKeyEvent: _onKey,
          child: Semantics(
            container: true,
            excludeSemantics: true,
            label: 'Длительность таймера сна',
            value: '${widget.minutes} мин',
            increasedValue:
                '${(widget.minutes + 1).clamp(_dialMinMinutes, _dialMaxMinutes)} мин',
            decreasedValue:
                '${(widget.minutes - 1).clamp(_dialMinMinutes, _dialMaxMinutes)} мин',
            onIncrease: () => _set(widget.minutes + 1),
            onDecrease: () => _set(widget.minutes - 1),
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: Listener(
                onPointerSignal: _onPointerSignal,
                // Не GestureDetector: вертикальный жест листа конкурировал бы с
                // перетаскиванием по дуге и на «вертикальных» участках шкалы
                // закрывал бы лист вместо смены минут. Немедленный
                // распознаватель забирает жест у листа сразу.
                child: RawGestureDetector(
                  behavior: HitTestBehavior.opaque,
                  gestures: <Type, GestureRecognizerFactory>{
                    ImmediateMultiDragGestureRecognizer:
                        GestureRecognizerFactoryWithHandlers<
                            ImmediateMultiDragGestureRecognizer>(
                      () => ImmediateMultiDragGestureRecognizer(debugOwner: this),
                      (ImmediateMultiDragGestureRecognizer instance) {
                        instance.onStart = (Offset position) {
                          _focus.requestFocus();
                          setState(() => _dragging = true);
                          _applyGlobal(position);
                          return _DialDrag(
                            onUpdate: _applyGlobal,
                            onEnd: _endDrag,
                          );
                        };
                      },
                    ),
                  },
                  child: SizedBox.fromSize(
                    key: _dialKey,
                    size: size,
                    child: Stack(
                      alignment: Alignment.center,
                      children: <Widget>[
                        CustomPaint(
                          size: size,
                          painter: _DialPainter(
                            fraction: fraction,
                            highlighted: _focused || _dragging,
                            track: scheme.surfaceContainerHighest,
                            tick: scheme.onSurfaceVariant,
                            active: accent.withValues(alpha: enabled ? 1 : 0.35),
                            halo: scheme.surfaceContainerLow,
                            thumbCore: scheme.onPrimary,
                            labelStyle: (theme.textTheme.labelSmall ??
                                    const TextStyle(fontSize: 11))
                                .copyWith(
                              color: scheme.onSurfaceVariant
                                  .withValues(alpha: 0.85),
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              fontFeatures: const <FontFeature>[
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            _RollingDigits(
                              text: '${widget.minutes}',
                              style: valueStyle,
                              semanticsLabel: '${widget.minutes} минут',
                            ),
                            Text(
                              'МИН',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: accent,
                                letterSpacing: 3,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Циферблат: дорожка, активная дуга, деления с подписями и ползунок.
class _DialPainter extends CustomPainter {
  const _DialPainter({
    required this.fraction,
    required this.highlighted,
    required this.track,
    required this.tick,
    required this.active,
    required this.halo,
    required this.thumbCore,
    required this.labelStyle,
  });

  final double fraction;
  final bool highlighted;
  final Color track;
  final Color tick;
  final Color active;
  final Color halo;
  final Color thumbCore;
  final TextStyle labelStyle;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset center = size.center(Offset.zero);
    final double radius = size.shortestSide / 2 - 18;
    final Rect arcRect = Rect.fromCircle(center: center, radius: radius);
    const double stroke = 10;

    final Paint trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..color = track;
    canvas.drawArc(arcRect, _dialStartAngle, _dialSweepAngle, false, trackPaint);

    if (fraction > 0) {
      final Paint activePaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..color = active;
      canvas.drawArc(
        arcRect,
        _dialStartAngle,
        _dialSweepAngle * fraction,
        false,
        activePaint,
      );
    }

    // Деления: каждые 5 минут; на вариантах из списка — длиннее и заметнее.
    for (int value = _dialMinMinutes;
        value <= _dialMaxMinutes;
        value += 5) {
      final bool major = kSleepTimerMinutes.contains(value);
      final double angle = _angleFor(value);
      final Offset direction = Offset(math.cos(angle), math.sin(angle));
      final double length = major ? 10 : 6;
      final Paint paint = Paint()
        ..strokeWidth = major ? 2 : 1.5
        ..strokeCap = StrokeCap.round
        ..color = tick.withValues(alpha: major ? 0.7 : 0.35);
      canvas.drawLine(
        center + direction * (radius - length / 2),
        center + direction * (radius + length / 2),
        paint,
      );
    }

    // Подписи только на вариантах: 5, 10, 15, 30, 45, 60.
    for (final int value in kSleepTimerMinutes) {
      final double angle = _angleFor(value);
      final TextPainter painter = TextPainter(
        text: TextSpan(
          text: '$value',
          style: labelStyle,
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final Offset point = center +
          Offset(math.cos(angle), math.sin(angle)) * (radius - 33) -
          Offset(painter.width / 2, painter.height / 2);
      painter.paint(canvas, point);
      painter.dispose();
    }

    // Ползунок: ореол цветом листа перекрывает дорожку под пальцем.
    final double angle = _dialStartAngle + _dialSweepAngle * fraction;
    final Offset thumb =
        center + Offset(math.cos(angle), math.sin(angle)) * radius;
    final double thumbRadius = highlighted ? 12 : 10;
    canvas.drawCircle(
      thumb,
      thumbRadius + 5,
      Paint()..color = halo,
    );
    canvas.drawCircle(thumb, thumbRadius, Paint()..color = active);
    canvas.drawCircle(thumb, 3.5, Paint()..color = thumbCore);

    // Кольцо фокуса — клавиатурный отклик не должен теряться среди дуг.
    if (highlighted) {
      canvas.drawCircle(
        center,
        radius + 16,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = active.withValues(alpha: 0.28),
      );
    }
  }

  double _angleFor(int minutes) {
    final double fraction =
        (minutes - _dialMinMinutes) / (_dialMaxMinutes - _dialMinMinutes);
    return _dialStartAngle + _dialSweepAngle * fraction;
  }

  @override
  bool shouldRepaint(_DialPainter old) =>
      old.fraction != fraction ||
      old.highlighted != highlighted ||
      old.track != track ||
      old.active != active ||
      old.halo != halo ||
      old.tick != tick ||
      old.thumbCore != thumbCore ||
      old.labelStyle != labelStyle;
}

/// Перетаскивание циферблата: точка указателя на каждом шаге.
class _DialDrag implements Drag {
  const _DialDrag({required this.onUpdate, required this.onEnd});

  final ValueChanged<Offset> onUpdate;
  final VoidCallback onEnd;

  @override
  void update(DragUpdateDetails details) => onUpdate(details.globalPosition);

  @override
  void end(DragEndDetails details) => onEnd();

  @override
  void cancel() => onEnd();
}

/// Строка состояния идущего отсчёта с кнопками «продлить» и «остановить».
class _Countdown extends StatelessWidget {
  const _Countdown({
    required this.remaining,
    required this.onExtend,
    required this.onStop,
  });

  final Duration remaining;
  final VoidCallback onExtend;
  final VoidCallback onStop;

  String get _clock {
    final int minutes = remaining.inMinutes;
    final int seconds = remaining.inSeconds % 60;
    return '${minutes.toString().padLeft(2, '0')}:'
        '${seconds.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final TextStyle clockStyle = (theme.textTheme.headlineMedium ??
            const TextStyle(fontSize: 28))
        .copyWith(
      fontWeight: FontWeight.w800,
      height: 1.1,
      letterSpacing: 0,
      color: scheme.onSurface,
    );

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(AppLayout.radiusL),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'ОСТАЛОСЬ',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        letterSpacing: 1.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    _RollingDigits(
                      text: _clock,
                      style: clockStyle,
                      semanticsLabel: 'Осталось $_clock',
                    ),
                  ],
                ),
              ),
              Icon(Icons.bedtime_outlined, color: scheme.primary),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: FilledButton.tonal(
                  onPressed: onExtend,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 40),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  child: const Text(
                    'Продлить на 5 минут',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: onStop,
                style: TextButton.styleFrom(foregroundColor: scheme.error),
                child: const Text('Остановить'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Переключатель «После текущего трека».
class _AfterTrackRow extends StatelessWidget {
  const _AfterTrackRow({required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final BorderRadius radius = BorderRadius.circular(AppLayout.radiusL);

    return Material(
      color: scheme.surfaceContainerHigh,
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => onChanged(!value),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: <Widget>[
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Icon(
                  Icons.music_note,
                  size: 20,
                  color: value ? scheme.primary : scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'После текущего трека',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      'Остановить по окончании песни',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Switch(value: value, onChanged: onChanged),
            ],
          ),
        ),
      ),
    );
  }
}

/// Строка цифр с «перекатом»: каждая цифра меняется сдвигом вверх/вниз.
class _RollingDigits extends StatelessWidget {
  const _RollingDigits({
    required this.text,
    required this.style,
    this.semanticsLabel,
  });

  final String text;
  final TextStyle style;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final double digitWidth = _digitWidth(context, style);
    final List<Widget> glyphs = <Widget>[];
    for (int index = 0; index < text.length; index++) {
      final String glyph = text[index];
      if (_isDigit(glyph)) {
        glyphs.add(
          _RollingDigit(
            // Ключ по позиции, а не по символу: элемент переживает смену
            // цифры, иначе `AnimatedSwitcher` нечего было бы анимировать.
            key: ValueKey<int>(index),
            glyph: glyph,
            width: digitWidth,
            style: style,
          ),
        );
      } else {
        glyphs.add(Text(glyph, style: style));
      }
    }

    return Semantics(
      label: semanticsLabel,
      excludeSemantics: true,
      child: Row(mainAxisSize: MainAxisSize.min, children: glyphs),
    );
  }

  static bool _isDigit(String glyph) {
    final int code = glyph.codeUnitAt(0);
    return code >= 0x30 && code <= 0x39;
  }

  /// Ширина самой широкой цифры: одинаковая у всех разрядов, поэтому при
  /// смене 1 → 8 счётчик не «дышит» по ширине.
  static double _digitWidth(BuildContext context, TextStyle style) {
    final TextScaler scaler = MediaQuery.textScalerOf(context);
    double widest = 0;
    for (int digit = 0; digit <= 9; digit++) {
      final TextPainter painter = TextPainter(
        text: TextSpan(text: '$digit', style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout();
      if (painter.width > widest) widest = painter.width;
      painter.dispose();
    }
    return widest.ceilToDouble();
  }
}

/// Одна цифра: старый символ уезжает, новый приезжает с противоположной
/// стороны — вверх при росте значения и вниз при уменьшении.
class _RollingDigit extends StatefulWidget {
  const _RollingDigit({
    super.key,
    required this.glyph,
    required this.width,
    required this.style,
  });

  final String glyph;
  final double width;
  final TextStyle style;

  @override
  State<_RollingDigit> createState() => _RollingDigitState();
}

class _RollingDigitState extends State<_RollingDigit> {
  /// Направление последней смены: растёт ли разряд.
  bool _rising = true;

  @override
  void didUpdateWidget(covariant _RollingDigit oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.glyph != widget.glyph) {
      _rising = widget.glyph.codeUnitAt(0) >= oldWidget.glyph.codeUnitAt(0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final MotionTransition motion = AppMotion.elementMoveSmall;
    return SizedBox(
      width: widget.width,
      child: ClipRect(
        child: AnimatedSwitcher(
          duration: motion.duration,
          reverseDuration: motion.reverseDuration,
          switchInCurve: motion.curve,
          switchOutCurve: motion.reverseCurve ?? motion.curve,
          transitionBuilder: (Widget child, Animation<double> animation) {
            final bool incoming =
                child.key == ValueKey<String>(widget.glyph);
            final double direction = _rising ? 1 : -1;
            return SlideTransition(
              position: Tween<Offset>(
                begin: Offset(0, incoming ? direction : -direction),
                end: Offset.zero,
              ).animate(animation),
              child: FadeTransition(opacity: animation, child: child),
            );
          },
          child: Text(
            widget.glyph,
            key: ValueKey<String>(widget.glyph),
            style: widget.style,
            maxLines: 1,
            textAlign: TextAlign.center,
          ),
        ),
      ),
    );
  }
}
