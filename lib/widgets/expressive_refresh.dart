import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/theme/material_shapes.dart';

/// Минимум, который клякса висит на экране: провайдер часто отвечает из
/// кеша мгновенно, и без этого индикатор мигал бы одним кадром.
const Duration _kMinVisible = Duration(milliseconds: 450);

/// Pull-to-refresh в духе ArchiveTune 16.
///
/// Снаружи это обычный [RefreshIndicator]: те же `onRefresh`, `child`,
/// `notificationPredicate` и `edgeOffset`, жест, overscroll и снап считает
/// стандартная обёртка. Меняется только индикатор: под шапкой вместо серого
/// спиннера появляется тональная «клякса», которая морфится из печеньки в
/// клевер и вращается ([ReelMorphShape]).
///
/// Клякса рисуется поверх стандартного индикатора и закрывает его своей
/// тональной подложкой — так виджет не дублирует логику drag/snap из
/// `RefreshIndicator`, но и не показывает два индикатора сразу.
class ExpressiveRefresh extends StatefulWidget {
  const ExpressiveRefresh({
    super.key,
    required this.onRefresh,
    required this.child,
    this.notificationPredicate = defaultScrollNotificationPredicate,
    this.edgeOffset = 0,
  });

  /// То же, что у [RefreshIndicator.onRefresh]: будущее завершается, когда
  /// обновление закончено.
  final Future<void> Function() onRefresh;

  /// Прокручиваемое содержимое.
  final Widget child;

  /// Какой [ScrollNotification] считать «своим» для этого индикатора.
  final ScrollNotificationPredicate notificationPredicate;

  /// Отступ индикатора от верхнего края, как у [RefreshIndicator.edgeOffset].
  final double edgeOffset;

  @override
  State<ExpressiveRefresh> createState() => _ExpressiveRefreshState();
}

class _ExpressiveRefreshState extends State<ExpressiveRefresh>
    with TickerProviderStateMixin {
  /// Появление и исчезновение кляксы.
  late final AnimationController _reveal = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );

  /// Бесконечный цикл морфа и вращения, пока идёт обновление.
  late final AnimationController _loop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );

  /// Сколько обновлений ещё не завершилось: жест можно повторить.
  int _pending = 0;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    // Останавливаем цикл только после полного исчезновения, иначе клякса
    // «дёрнется» посреди анимации ухода.
    _reveal.addStatusListener((AnimationStatus status) {
      if (status == AnimationStatus.dismissed && !_visible) {
        _loop.stop();
      }
    });
  }

  @override
  void dispose() {
    _reveal.dispose();
    _loop.dispose();
    super.dispose();
  }

  void _show() {
    if (_visible) return;
    _visible = true;
    if (!_loop.isAnimating) _loop.repeat();
    _reveal.forward();
  }

  void _hide() {
    if (!_visible) return;
    _visible = false;
    _reveal.reverse();
  }

  Future<void> _handleRefresh() async {
    _pending++;
    _show();
    final DateTime startedAt = DateTime.now();
    try {
      await widget.onRefresh();
    } finally {
      _pending--;
      final Duration elapsed = DateTime.now().difference(startedAt);
      if (elapsed < _kMinVisible) {
        await Future<void>.delayed(_kMinVisible - elapsed);
      }
      if (mounted && _pending == 0) _hide();
    }
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Stack(
      children: <Widget>[
        RefreshIndicator(
          onRefresh: _handleRefresh,
          notificationPredicate: widget.notificationPredicate,
          edgeOffset: widget.edgeOffset,
          // Круг индикатора ставим ровно туда же, где клякса: тогда она
          // закрывает его своей подложкой, а не висит рядом вторым кругом.
          displacement: 12,
          color: scheme.primary,
          backgroundColor: scheme.surfaceContainerHigh,
          strokeWidth: 3,
          child: widget.child,
        ),
        // Слой кляксы: под шапкой, не перехватывает жесты.
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: IgnorePointer(
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: EdgeInsets.only(top: widget.edgeOffset + 12),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: _buildBlob(scheme),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// Тональная подложка с морфящейся фигурой: печенька → клевер, с вращением.
  Widget _buildBlob(ColorScheme scheme) {
    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[_reveal, _loop]),
      builder: (BuildContext context, Widget? child) {
        final double reveal = Curves.easeOutCubic.transform(_reveal.value);
        if (reveal == 0) return const SizedBox.shrink();

        final double t = _loop.value;
        // 0 → 1 → 0: форма «дышит», а не просто крутится.
        final double morph = Curves.easeInOut.transform(1 - (2 * t - 1).abs());

        return Opacity(
          opacity: reveal,
          child: Transform.translate(
            offset: Offset(0, -10 * (1 - reveal)),
            child: Transform.scale(
              scale: 0.86 + 0.14 * reveal,
              child: Container(
                width: 48,
                height: 48,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: scheme.surfaceContainerHigh,
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: scheme.shadow.withValues(alpha: 0.20),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: SizedBox(
                  width: 36,
                  height: 36,
                  child: ReelMorphShape(
                    from: ReelGlyph.cookie9Sided,
                    to: ReelGlyph.clover4Leaf,
                    progress: morph,
                    rotation: t * 2 * math.pi,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: <Color>[scheme.primary, scheme.tertiary],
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
