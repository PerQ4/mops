import 'package:flutter/material.dart';

import '../core/theme/motion.dart';

/// Каскадное появление содержимого — приём ArchiveTune 16.
///
/// Блоки не появляются разом: каждый следующий стартует на [delayStep] позже
/// предыдущего, проявляется и чуть поднимается на [offset] собственной высоты.
/// Задержка ограничена [maxDelay]: иначе нижние секции ждали бы очереди так
/// долго, что прокрутка открывала бы их ещё пустыми.
///
/// Виджет чисто визуальный: размеры и поведение ребёнка он не меняет. После
/// появления анимация остаётся в конечном кадре, поэтому обёртка ничего не
/// стоит и состояние ребёнка не сбрасывает.
class StaggeredEntrance extends StatefulWidget {
  const StaggeredEntrance({
    super.key,
    required this.index,
    required this.child,
    this.delayStep = const Duration(milliseconds: 45),
    this.maxDelay = const Duration(milliseconds: 240),
    this.offset = const Offset(0, 0.06),
  });

  /// Порядковый номер блока в ленте: от него считается задержка старта.
  final int index;

  /// Что показываем.
  final Widget child;

  /// Шаг задержки между соседними блоками.
  final Duration delayStep;

  /// Предел задержки — дальше блок не ждёт.
  final Duration maxDelay;

  /// Откуда блок подъезжает: доля его собственной высоты.
  final Offset offset;

  @override
  State<StaggeredEntrance> createState() => _StaggeredEntranceState();
}

class _StaggeredEntranceState extends State<StaggeredEntrance>
    with SingleTickerProviderStateMixin {
  /// Один контроллер на блок: проявление и подъём идут одновременно.
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: MotionDuration.medium2,
  );

  /// Кривая появления. Та же expressive-кривая, что у переездов: блок чуть
  /// проскакивает цель и мягко возвращается.
  late final Animation<double> _progress = _controller.drive(
    CurveTween(curve: MotionCurve.expressiveSpatial),
  );

  /// Анимации выключены системной настройкой — показываем сразу.
  bool _instant = false;

  @override
  void initState() {
    super.initState();
    final Duration delay = _startDelay();
    // Нулевую задержку откладывать незачем.
    if (delay == Duration.zero) {
      _controller.forward();
      return;
    }
    // Ждём своей очереди. Колбэк может прийти уже после `dispose` — проверяем.
    Future<void>.delayed(delay, () {
      if (!mounted || _instant) return;
      _controller.forward();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bool instant = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (instant == _instant) return;
    _instant = instant;
    // Выключили — сразу ставим конечный кадр: ни задержки, ни проявления.
    if (instant) _controller.value = 1;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Задержка старта: индекс × шаг, но не больше [StaggeredEntrance.maxDelay].
  Duration _startDelay() {
    final int micros = widget.index * widget.delayStep.inMicroseconds;
    final int capped = micros.clamp(0, widget.maxDelay.inMicroseconds).toInt();
    return Duration(microseconds: capped);
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _progress,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: widget.offset,
          end: Offset.zero,
        ).animate(_progress),
        child: widget.child,
      ),
    );
  }
}
