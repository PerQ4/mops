import 'package:flutter/material.dart';

import 'artwork.dart';

/// Шапка меню трека в стиле ArchiveTune 16 «MenuHero».
///
/// Крупная обложка, надзаголовок, название, подпись и мета-строка на тональной
/// подложке, справа — круглая кнопка play/pause. Шапка стоит первой строкой
/// меню, чтобы до нажатия было видно, к какому треку относится список действий.
class MenuHero extends StatelessWidget {
  const MenuHero({
    super.key,
    required this.title,
    required this.subtitle,
    required this.imageUrl,
    required this.isPlaying,
    required this.onPlayPause,
    this.meta,
    this.overline,
    this.imageFallbacks = const <String>[],
    this.fallbackIcon,
  });

  /// Сторона обложки: крупнее строки трека, но оставляет место подписи.
  static const double artworkSize = 76;

  /// Радиус обложки и подложки — из спецификации ArchiveTune.
  static const double _radius = 24;

  final String title;

  /// Исполнитель.
  final String subtitle;

  /// Альбом и/или длительность; пустая строка — строку не показываем.
  final String? meta;

  final String? imageUrl;

  /// Запасные ссылки обложки: у части видео нет максимального превью.
  final List<String> imageFallbacks;

  final bool isPlaying;
  final VoidCallback onPlayPause;

  /// Надзаголовок. Без него — «Сейчас играет» у играющего трека, иначе «Трек».
  final String? overline;

  /// Значок заглушки, если обложки нет вовсе.
  final IconData? fallbackIcon;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final TextTheme text = theme.textTheme;
    final ColorScheme scheme = theme.colorScheme;
    final String caption = overline ?? (isPlaying ? 'Сейчас играет' : 'Трек');

    return DecoratedBox(
      decoration: BoxDecoration(
        // Тональная подложка, а не прозрачный фон: шапка должна читаться
        // отдельным блоком над списком действий.
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(_radius),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            Artwork(
              url: imageUrl,
              fallbacks: imageFallbacks,
              size: artworkSize,
              radius: BorderRadius.circular(_radius),
              icon: fallbackIcon,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    caption,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.labelLarge?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.4,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: text.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  if (meta != null && meta!.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 2),
                    Text(
                      meta!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.labelMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            _PlayButton(isPlaying: isPlaying, onTap: onPlayPause),
          ],
        ),
      ),
    );
  }
}

/// Круглая кнопка play/pause 48 dp.
///
/// Тень — как у большой кнопки на обложке карточки (`_PlayBadge` в
/// `media_card.dart`), чтобы кнопки одного назначения выглядели одинаково.
class _PlayButton extends StatelessWidget {
  const _PlayButton({required this.isPlaying, required this.onTap});

  final bool isPlaying;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: isPlaying ? 'Пауза' : 'Слушать',
      child: DecoratedBox(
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
              width: 48,
              height: 48,
              child: Icon(
                isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                size: 26,
                color: scheme.onPrimaryContainer,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
