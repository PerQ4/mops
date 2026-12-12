import 'package:flutter/material.dart';

import '../../core/theme/layout.dart';
import '../../core/theme/material_shapes.dart';
import '../../core/theme/motion.dart';
import 'settings_components.dart';

/// Плитка быстрых переходов в начале настроек.
class SettingsHighlightItem {
  const SettingsHighlightItem({
    required this.title,
    required this.subtitle,
    required this.glyph,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  final String title;

  /// Короткая подпись: одно слово-уточнение, не описание.
  final String subtitle;

  /// Форма бейджа — из набора Material 3 Expressive.
  final ReelGlyph glyph;
  final IconData icon;

  /// Тональный цвет карточки; фон берётся от него с прозрачностью.
  final Color color;
  final VoidCallback onTap;
}

/// Блок «highlights» как в ArchiveTune 16: сетка 2×2 крупных тональных
/// карточек с морфящимися формами. Стоит первым в списке настроек и ведёт
/// на те же экраны и диалоги, что и строки групп.
class SettingsHighlights extends StatelessWidget {
  const SettingsHighlights({super.key, required this.items});

  final List<SettingsHighlightItem> items;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        // На телефоне карточки чуть ниже: подписи короче, а высота окна дороже.
        final double baseHeight = AppLayout.isCompact(constraints.maxWidth)
            ? 104
            : 112;
        // Крупный системный шрифт не должен выдавливать подписи за край:
        // высота растёт вместе с масштабом текста, пропуская целые строки.
        final double textScale = MediaQuery.textScalerOf(context)
            .scale(1)
            .clamp(1.0, 2.0)
            .toDouble();
        final double cardHeight = baseHeight + (textScale - 1) * 40;
        return GridView.builder(
          padding: const EdgeInsets.fromLTRB(
            SettingsDims.screenHorizontalPadding,
            8,
            SettingsDims.screenHorizontalPadding,
            0,
          ),
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: items.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
            mainAxisExtent: cardHeight,
          ),
          itemBuilder: (BuildContext context, int index) =>
              _HighlightCard(item: items[index]),
        );
      },
    );
  }
}

/// Одна карточка: тональный фон, бейдж-«клякса» и пара строк текста.
class _HighlightCard extends StatefulWidget {
  const _HighlightCard({required this.item});

  final SettingsHighlightItem item;

  @override
  State<_HighlightCard> createState() => _HighlightCardState();
}

class _HighlightCardState extends State<_HighlightCard>
    with SingleTickerProviderStateMixin {
  // Морф запускается наведением и нажатием, а не крутится бесконечно:
  // четыре постоянно дышащие карточки отвлекали бы от списка.
  late final AnimationController _morph = AnimationController(
    vsync: this,
    duration: MotionDuration.medium2,
  );
  bool _hovered = false;
  bool _pressed = false;

  bool get _active => _hovered || _pressed;

  /// Форма-цель морфа: «печенька» и «клевер» переходят друг в друга.
  static ReelGlyph _target(ReelGlyph glyph) => glyph == ReelGlyph.clover4Leaf
      ? ReelGlyph.cookie9Sided
      : ReelGlyph.clover4Leaf;

  void _syncMorph() {
    if (_active) {
      _morph.forward();
    } else {
      _morph.reverse();
    }
  }

  @override
  void dispose() {
    _morph.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final SettingsHighlightItem item = widget.item;

    return Material(
      color: item.color.withValues(alpha: 0.18),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: item.onTap,
        onHover: (bool value) {
          setState(() => _hovered = value);
          _syncMorph();
        },
        onHighlightChanged: (bool value) {
          setState(() => _pressed = value);
          _syncMorph();
        },
        child: Stack(
          children: <Widget>[
            // Крупная полупрозрачная форма у правого края — «эхо» бейджа.
            Positioned(
              right: -20,
              bottom: -26,
              child: IgnorePointer(
                child: SizedBox(
                  width: 104,
                  height: 104,
                  child: AnimatedBuilder(
                    animation: _morph,
                    builder: (BuildContext context, Widget? child) {
                      return ReelMorphShape(
                        from: item.glyph,
                        to: _target(item.glyph),
                        progress: MotionCurve.emphasized.transform(
                          _morph.value,
                        ),
                        color: item.color.withValues(alpha: 0.30),
                      );
                    },
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  ReelMorphBadge(
                    size: 34,
                    active: _active,
                    inactiveGlyph: item.glyph,
                    activeGlyph: _target(item.glyph),
                    child: Icon(item.icon, size: 17),
                  ),
                  const Spacer(),
                  Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    item.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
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
