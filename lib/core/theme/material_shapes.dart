import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

/// Формы Material 3 Expressive, как в ArchiveTune 16.
///
/// В Compose-версии это `MaterialShapes.Cookie9Sided`, `Clover4Leaf`, `Sunny`,
/// `Puffy`. Во Flutter таких примитивов нет, поэтому контур строится полярной
/// функцией радиуса: одна и та же формула даёт «печеньку», «клевер», «солнце»
/// и «пух», а морф между ними — линейная интерполяция радиусов по углу.
enum ReelGlyph {
  circle('Круг'),
  cookie9Sided('Печенька'),
  clover4Leaf('Клевер'),
  sunny('Солнце'),
  puffy('Пух'),
  burst('Вспышка');

  const ReelGlyph(this.label);

  final String label;
}

/// Относительный радиус формы в точке [angle] (0..2π).
double reelGlyphRadius(ReelGlyph glyph, double angle) {
  switch (glyph) {
    case ReelGlyph.circle:
      return 1;
    case ReelGlyph.cookie9Sided:
      return 1 + 0.035 * math.cos(9 * angle) - 0.012 * math.cos(18 * angle);
    case ReelGlyph.clover4Leaf:
      final double c = math.cos(2 * angle).abs();
      return 0.82 + 0.30 * math.pow(c, 1.2).toDouble();
    case ReelGlyph.sunny:
      return 0.90 + 0.14 * math.pow(math.cos(6 * angle).abs(), 0.6).toDouble();
    case ReelGlyph.puffy:
      return 0.94 + 0.09 * math.cos(6 * angle) + 0.03 * math.cos(12 * angle);
    case ReelGlyph.burst:
      return 0.80 + 0.30 * math.pow(math.cos(4 * angle).abs(), 2.4).toDouble();
  }
}

/// Путь формы, вписанной в [rect].
Path reelGlyphPath(
  ReelGlyph glyph,
  Rect rect, {
  int samples = 240,
  double? rotation,
  double? radiusScale,
}) {
  final double cx = rect.center.dx;
  final double cy = rect.center.dy;
  final double rx = rect.width / 2;
  final double ry = rect.height / 2;
  final double spin = rotation ?? 0;
  final double scale = radiusScale ?? 1;
  final Path path = Path();
  for (int i = 0; i <= samples; i++) {
    final double t = (i % samples) / samples * math.pi * 2;
    final double r = reelGlyphRadius(glyph, t) * scale;
    final double x = cx + math.cos(t + spin) * rx * r;
    final double y = cy + math.sin(t + spin) * ry * r;
    if (i == 0) {
      path.moveTo(x, y);
    } else {
      path.lineTo(x, y);
    }
  }
  path.close();
  return path;
}

/// Плавный морф двух форм: `t=0` — [from], `t=1` — [to].
class ReelMorphShape extends StatelessWidget {
  const ReelMorphShape({
    super.key,
    required this.from,
    required this.to,
    required this.progress,
    this.color,
    this.gradient,
    this.rotation = 0,
    this.samples = 240,
  });

  final ReelGlyph from;
  final ReelGlyph to;

  /// 0..1, обычно из анимации.
  final double progress;
  final Color? color;
  final Gradient? gradient;
  final double rotation;
  final int samples;

  @override
  Widget build(BuildContext context) {
    final double t = progress.clamp(0.0, 1.0);
    return CustomPaint(
      painter: _MorphPainter(
        from: from,
        to: to,
        progress: t,
        color: color ?? Theme.of(context).colorScheme.primary,
        gradient: gradient,
        rotation: rotation,
        samples: samples,
      ),
    );
  }
}

class _MorphPainter extends CustomPainter {
  _MorphPainter({
    required this.from,
    required this.to,
    required this.progress,
    required this.color,
    required this.gradient,
    required this.rotation,
    required this.samples,
  });

  final ReelGlyph from;
  final ReelGlyph to;
  final double progress;
  final Color color;
  final Gradient? gradient;
  final double rotation;
  final int samples;

  @override
  void paint(Canvas canvas, Size size) {
    final Rect rect = Offset.zero & size;
    final double cx = rect.center.dx;
    final double cy = rect.center.dy;
    final double rx = rect.width / 2;
    final double ry = rect.height / 2;

    final Path path = Path();
    for (int i = 0; i <= samples; i++) {
      final double t = (i % samples) / samples * math.pi * 2;
      final double rFrom = reelGlyphRadius(from, t);
      final double rTo = reelGlyphRadius(to, t);
      final double r = rFrom + (rTo - rFrom) * progress;
      final double x = cx + math.cos(t + rotation) * rx * r;
      final double y = cy + math.sin(t + rotation) * ry * r;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    path.close();

    final Paint paint = Paint()..isAntiAlias = true;
    final Gradient? useGradient = gradient;
    if (useGradient != null) {
      paint.shader = useGradient.createShader(rect);
    } else {
      paint.color = color;
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_MorphPainter old) =>
      old.progress != progress ||
      old.from != from ||
      old.to != to ||
      old.color != color ||
      old.rotation != rotation;
}

/// Бейдж-«клякса» в духе бренда ArchiveTune: форма дышит и морфится,
/// когда играет музыка.
class ReelMorphBadge extends StatefulWidget {
  const ReelMorphBadge({
    super.key,
    this.size = 40,
    this.active = false,
    this.child,
    this.inactiveGlyph = ReelGlyph.cookie9Sided,
    this.activeGlyph = ReelGlyph.clover4Leaf,
  });

  final double size;
  final bool active;
  final Widget? child;
  final ReelGlyph inactiveGlyph;
  final ReelGlyph activeGlyph;

  @override
  State<ReelMorphBadge> createState() => _ReelMorphBadgeState();
}

class _ReelMorphBadgeState extends State<ReelMorphBadge>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
  );

  @override
  void initState() {
    super.initState();
    if (widget.active) _controller.value = 1;
  }

  @override
  void didUpdateWidget(covariant ReelMorphBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active != oldWidget.active) {
      if (widget.active) {
        _controller.forward();
      } else {
        _controller.reverse();
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return AnimatedBuilder(
      animation: _controller,
      builder: (BuildContext context, Widget? child) {
        final double t = Curves.easeOutCubic.transform(_controller.value);
        return SizedBox(
          width: widget.size,
          height: widget.size,
          child: Stack(
            alignment: Alignment.center,
            children: <Widget>[
              ReelMorphShape(
                from: widget.inactiveGlyph,
                to: widget.activeGlyph,
                progress: t,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: <Color>[
                    Color.lerp(
                      scheme.primaryContainer,
                      scheme.primary,
                      t,
                    )!,
                    Color.lerp(
                      scheme.tertiaryContainer,
                      scheme.tertiary,
                      t,
                    )!,
                  ],
                ),
                rotation: t * math.pi / 12,
              ),
              if (child != null)
                IconTheme.merge(
                  data: IconThemeData(
                    size: widget.size * 0.5,
                    color: Color.lerp(
                      scheme.onPrimaryContainer,
                      scheme.onPrimary,
                      t,
                    ),
                  ),
                  child: child,
                ),
            ],
          ),
        );
      },
      child: widget.child,
    );
  }
}

/// Мягкая тональная подсветка фона — как на главном экране ArchiveTune 16:
/// два радиальных пятна (primary слева сверху, tertiary справа) вместо
/// плоского линейного градиента.
class ReelTonalBackdrop extends StatelessWidget {
  const ReelTonalBackdrop({
    super.key,
    this.height = 520,
    this.primaryAlpha = 0.55,
    this.tertiaryAlpha = 0.42,
  });

  final double height;
  final double primaryAlpha;
  final double tertiaryAlpha;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return IgnorePointer(
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: CustomPaint(
          painter: _BackdropPainter(
            primary: scheme.primaryContainer,
            tertiary: scheme.tertiaryContainer,
            primaryAlpha: primaryAlpha,
            tertiaryAlpha: tertiaryAlpha,
          ),
        ),
      ),
    );
  }
}

class _BackdropPainter extends CustomPainter {
  _BackdropPainter({
    required this.primary,
    required this.tertiary,
    required this.primaryAlpha,
    required this.tertiaryAlpha,
  });

  final Color primary;
  final Color tertiary;
  final double primaryAlpha;
  final double tertiaryAlpha;

  @override
  void paint(Canvas canvas, Size size) {
    final Rect rect = Offset.zero & size;

    final Paint first = Paint()
      ..shader = RadialGradient(
        colors: <Color>[
          primary.withValues(alpha: primaryAlpha * 0.55),
          primary.withValues(alpha: 0),
        ],
      ).createShader(
        Rect.fromCircle(
          center: Offset(size.width * 0.12, size.height * 0.16),
          radius: size.height * 0.7,
        ),
      );
    canvas.drawRect(rect, first);

    final Paint second = Paint()
      ..shader = RadialGradient(
        colors: <Color>[
          tertiary.withValues(alpha: tertiaryAlpha * 0.55),
          tertiary.withValues(alpha: 0),
        ],
      ).createShader(
        Rect.fromCircle(
          center: Offset(size.width * 0.94, size.height * 0.34),
          radius: size.height * 0.5,
        ),
      );
    canvas.drawRect(rect, second);
  }

  @override
  bool shouldRepaint(_BackdropPainter old) =>
      old.primary != primary ||
      old.tertiary != tertiary ||
      old.primaryAlpha != primaryAlpha;
}

/// Стеклянная поверхность (acrylic/frosted) для меню и диалогов.
class ReelGlassSurface extends StatelessWidget {
  const ReelGlassSurface({
    super.key,
    required this.child,
    this.radius = 28,
    this.blur = 22,
    this.padding = const EdgeInsets.all(12),
  });

  final Widget child;
  final double radius;
  final double blur;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHigh.withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(
              color: scheme.outlineVariant.withValues(alpha: 0.35),
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}
