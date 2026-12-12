import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/theme/motion.dart';

/// Отклик на нажатие, как в ArchiveTune 16: плитка «проседает» и её скругление
/// слегка уменьшается, а при отпускании форма пружинит обратно.
///
/// Жест обрабатывается здесь же ([onTap], [onLongPress]), поэтому второй
/// `InkWell` в обёртке не нужен — обработчик не дублируется. [child] на кадрах
/// анимации не пересобирается: он передан в `AnimatedBuilder` как `child`.
class PressMorph extends StatefulWidget {
  const PressMorph({
    super.key,
    required this.child,
    required this.borderRadius,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.97,
    this.pressedRadiusDelta = -4,
    this.enabled = true,
  });

  final Widget child;

  /// Радиус скругления в покое.
  final double borderRadius;

  /// Нажатие по плитке.
  final VoidCallback? onTap;

  /// Долгое нажатие; без него жест не отличается от обычного.
  final VoidCallback? onLongPress;

  /// Масштаб в нажатом состоянии.
  final double pressedScale;

  /// Насколько уменьшается радиус под пальцем (по умолчанию −4).
  final double pressedRadiusDelta;

  /// Выключенная плитка не реагирует на нажатия и не меняет форму.
  final bool enabled;

  @override
  State<PressMorph> createState() => _PressMorphState();
}

class _PressMorphState extends State<PressMorph>
    with SingleTickerProviderStateMixin {
  /// Вниз — быстро, как у нажатий в словаре движений.
  static const Duration _pressDuration = Duration(milliseconds: 140);

  /// Возврат длиннее и с отдачей: форма «пружинит» на место.
  static const Duration _releaseDuration = Duration(milliseconds: 220);

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _pressDuration,
    reverseDuration: _releaseDuration,
  );

  /// Та же expressive-пружина, что у нажатий в [AppMotion].
  late final Animation<double> _morph = _controller.drive(
    CurveTween(curve: MotionCurve.expressiveSpatial),
  );

  /// Анимации выключены системой или настройкой приложения.
  bool _instant = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Читаем здесь, а не в обработчике: так зависимости от `MediaQuery`
    // остаются в рамках `build`-фазы.
    _instant =
        AppMotion.animationsDisabled ||
        (MediaQuery.maybeDisableAnimationsOf(context) ?? false);
  }

  @override
  void didUpdateWidget(covariant PressMorph oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Плитку выключили во время нажатия — форму надо вернуть.
    if (oldWidget.enabled && !widget.enabled) _release();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Нажали: сжимаемся.
  void _press() {
    if (!widget.enabled) return;
    if (_instant) {
      _controller.value = 1;
      return;
    }
    _controller.forward();
  }

  /// Отпустили или жест отменили: пружиним обратно.
  void _release() {
    if (_instant) {
      _controller.value = 0;
      return;
    }
    _controller.reverse();
  }

  @override
  Widget build(BuildContext context) {
    final bool enabled = widget.enabled;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: enabled ? (TapDownDetails _) => _press() : null,
      onTapUp: enabled ? (TapUpDetails _) => _release() : null,
      onTapCancel: enabled ? _release : null,
      onTap: enabled ? widget.onTap : null,
      onLongPress: enabled ? widget.onLongPress : null,
      child: AnimatedBuilder(
        animation: _morph,
        child: widget.child,
        builder: (BuildContext context, Widget? child) {
          // Кривая с перелётом даёт t чуть больше 1 — это и есть отдача.
          final double t = _morph.value;
          final double radius = math.max(
            0.0,
            widget.borderRadius + widget.pressedRadiusDelta * t,
          );
          return Transform.scale(
            scale: 1 + (widget.pressedScale - 1) * t,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(radius),
              child: child,
            ),
          );
        },
      ),
    );
  }
}
