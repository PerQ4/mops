import 'package:flutter/material.dart';

import '../core/theme/layout.dart';
import '../core/theme/material_shapes.dart';
import '../core/theme/motion.dart';

/// Общая обёртка заглушек: центрирует содержимое, когда места хватает, и
/// даёт прокрутить, когда его мало.
///
/// Раньше это была колонка фиксированной высоты, и в узком контейнере —
/// например, в панели плеера или в коротком окне — она переполнялась снизу.
class _CenteredPane extends StatelessWidget {
  const _CenteredPane({required this.maxWidth, required this.child});

  final double maxWidth;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        return SingleChildScrollView(
          child: ConstrainedBox(
            // Растягиваем на всю высоту, чтобы `Center` центрировал по
            // вертикали, а не прижимал содержимое к верху.
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxWidth),
                child: Padding(
                  // Отступы 24: на узком окне контент не упирается в края.
                  padding: const EdgeInsets.all(24),
                  child: child,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Тональная подложка с морфящимся глифом — как состояния в ArchiveTune 16:
/// «печенька»/«клевер» на `primaryContainer`, «солнце» на `errorContainer`.
class _StateGlyph extends StatefulWidget {
  const _StateGlyph({
    required this.icon,
    required this.glyph,
    required this.morphGlyph,
    this.tone = _GlyphTone.primary,
    this.size = 84,
  });

  final IconData icon;
  final ReelGlyph glyph;
  final ReelGlyph morphGlyph;
  final _GlyphTone tone;

  /// Сторона подложки: 84 в обычной заглушке, меньше — в компактной.
  final double size;

  @override
  State<_StateGlyph> createState() => _StateGlyphState();
}

/// Тон подложки: обычный или ошибка.
enum _GlyphTone { primary, error }

class _StateGlyphState extends State<_StateGlyph> {
  // Морф идёт один раз при появлении: постоянное «дыхание» на каждой
  // заглушке отвлекало бы от содержимого.
  bool _morphed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((Duration _) {
      if (mounted) setState(() => _morphed = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final bool isError = widget.tone == _GlyphTone.error;
    final Color container = isError
        ? scheme.errorContainer
        : scheme.primaryContainer;
    final Color onContainer = isError
        ? scheme.onErrorContainer
        : scheme.onPrimaryContainer;
    // Бейдж занимает две трети подложки — 56 из 84.
    final double badge = widget.size * 2 / 3;
    // Системная настройка «уменьшить движение» тоже гасит морф.
    final bool reduceMotion =
        AppMotion.animationsDisabled ||
        (MediaQuery.maybeDisableAnimationsOf(context) ?? false);

    return Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(
        color: container,
        borderRadius: BorderRadius.circular(widget.size / 3),
      ),
      alignment: Alignment.center,
      child: reduceMotion
          // Без анимаций — обычная иконка на тональном фоне.
          ? Icon(widget.icon, size: badge * 0.5, color: onContainer)
          : Theme(
              // Бейдж берёт цвета из схемы, поэтому для ошибки подменяем
              // primary/tertiary на error-пару — иначе он выбивался бы.
              data: isError
                  ? theme.copyWith(
                      colorScheme: scheme.copyWith(
                        primary: scheme.error,
                        onPrimary: scheme.onError,
                        primaryContainer: scheme.errorContainer,
                        onPrimaryContainer: scheme.onErrorContainer,
                        tertiary: scheme.error,
                        tertiaryContainer: scheme.errorContainer,
                      ),
                    )
                  : theme,
              child: ReelMorphBadge(
                size: badge,
                active: _morphed,
                inactiveGlyph: widget.glyph,
                activeGlyph: widget.morphGlyph,
                // Размер иконки задаёт сам бейдж — половина его стороны.
                child: Icon(widget.icon),
              ),
            ),
    );
  }
}

/// Заглушка «здесь пока пусто».
///
/// Единственная реализация на всё приложение: раньше таких виджетов было два,
/// и они расходились по оформлению.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.title,
    this.subtitle,
    this.icon = Icons.inbox_outlined,
    this.action,
    this.glyph = ReelGlyph.cookie9Sided,
    this.morphGlyph = ReelGlyph.clover4Leaf,
  });

  final String title;
  final String? subtitle;
  final IconData icon;
  final Widget? action;

  /// Форма глифа в подложке и её цель морфа. Необязательные: по умолчанию
  /// «печенька» превращается в «клевер».
  final ReelGlyph glyph;
  final ReelGlyph morphGlyph;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;

    return _CenteredPane(
      maxWidth: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _StateGlyph(icon: icon, glyph: glyph, morphGlyph: morphGlyph),
          const SizedBox(height: 20),
          // Заголовок заглушки — как сообщение у `HomeStatePane`
          // (ArchiveTune): `titleLarge`, цвет `onSurface`, по центру.
          Text(title, style: text.titleLarge, textAlign: TextAlign.center),
          if (subtitle != null) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              subtitle!,
              textAlign: TextAlign.center,
              style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
          if (action != null) ...<Widget>[
            const SizedBox(height: AppLayout.gutter),
            action!,
          ],
        ],
      ),
    );
  }
}

/// Заглушка «ошибка с кнопкой повторить» — тоже в единственном экземпляре.
class ErrorState extends StatelessWidget {
  const ErrorState({
    super.key,
    required this.message,
    this.onRetry,
    this.compact = false,
  });

  final String message;
  final VoidCallback? onRetry;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;

    return _CenteredPane(
      maxWidth: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          // Глиф ошибки — «солнце», расходящееся во «вспышку», в
          // `errorContainer`; в компактной версии подложка меньше.
          _StateGlyph(
            icon: Icons.cloud_off_outlined,
            glyph: ReelGlyph.sunny,
            morphGlyph: ReelGlyph.burst,
            tone: _GlyphTone.error,
            size: compact ? 72 : 84,
          ),
          const SizedBox(height: 20),
          Text(
            'Не удалось загрузить',
            style: text.titleLarge?.copyWith(fontWeight: FontWeight.w600),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
          if (onRetry != null) ...<Widget>[
            const SizedBox(height: 20),
            // Кнопка повтора — `FilledTonalButton` из `HomeStatePane`.
            FilledButton.tonal(
              onPressed: onRetry,
              child: const Text('Повторить'),
            ),
          ],
        ],
      ),
    );
  }
}
