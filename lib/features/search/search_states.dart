import 'package:flutter/material.dart';

import '../../core/theme/layout.dart';

/// Сообщение состояния поиска: пустая выдача или ошибка.
///
/// Форма — из `SearchStatePanel` (`SearchExpressiveComponents.kt:469-524`):
/// тональная «клякса» с иконкой, заголовок, пояснение и кнопка действия.
/// Отдельно от общего `EmptyState` из `lib/widgets`: у поиска своя иконка
/// (`search_off`), а сообщение должно стоять компактно под полем, не уводя
/// заголовок на всю страницу.
class SearchStateMessage extends StatelessWidget {
  const SearchStateMessage({
    super.key,
    required this.message,
    this.title,
    this.icon = Icons.search_off_rounded,
    this.isError = false,
    this.action,
  });

  final String message;

  /// Крупная строка над пояснением: «Ничего не найдено» или «Поиск не удался».
  final String? title;

  final IconData icon;

  /// Ошибка красит подложку в `errorContainer`, а не в тональный контейнер.
  final bool isError;

  /// Кнопка действия под сообщением — например, «Повторить».
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final Color container =
        isError ? scheme.errorContainer : scheme.secondaryContainer;
    final Color onContainer =
        isError ? scheme.onErrorContainer : scheme.onSecondaryContainer;

    return Center(
      // Прокрутка внутри состояния: на низком окне (420×800 с полем и
      // чипами) кнопка «Повторить» иначе уезжала бы за нижний край.
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 40),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                width: 88,
                height: 88,
                decoration: BoxDecoration(
                  color: container,
                  borderRadius: BorderRadius.circular(28),
                ),
                alignment: Alignment.center,
                child: Icon(icon, size: 40, color: onContainer),
              ),
              SizedBox(height: title == null ? 20 : 18),
              if (title != null) ...<Widget>[
                Text(
                  title!,
                  textAlign: TextAlign.center,
                  style: text.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
              ],
              Text(
                message,
                textAlign: TextAlign.center,
                style: text.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              if (action != null) ...<Widget>[
                const SizedBox(height: 20),
                action!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Скелетон выдачи поиска: крупная карточка лучшего результата, заголовок
/// секции и строки.
///
/// Размеры повторяют итоговую раскладку, поэтому при появлении данных список
/// не «прыгает». Анимации нет: в приложении скелетоны статичные.
class SearchResultsSkeleton extends StatelessWidget {
  const SearchResultsSkeleton({super.key, this.rows = 5});

  final int rows;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Color fill = scheme.surfaceContainerHighest;

    BoxDecoration block(double radius) => BoxDecoration(
      color: fill,
      borderRadius: BorderRadius.circular(radius),
    );

    return ContentWidth(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppLayout.gutter,
          8,
          AppLayout.gutter,
          24,
        ),
        children: <Widget>[
          Container(height: 168, decoration: block(28)),
          const SizedBox(height: 24),
          Row(
            children: <Widget>[
              Container(width: 40, height: 40, decoration: block(14)),
              const SizedBox(width: 14),
              Container(width: 160, height: 22, decoration: block(8)),
            ],
          ),
          const SizedBox(height: 14),
          for (int i = 0; i < rows; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Container(height: 72, decoration: block(16)),
            ),
        ],
      ),
    );
  }
}

/// Скелетон подсказок, пока запрос к подсказкам ещё не вернулся.
class SearchSuggestionsSkeleton extends StatelessWidget {
  const SearchSuggestionsSkeleton({super.key, this.rows = 3});

  final int rows;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Column(
      children: <Widget>[
        for (int i = 0; i < rows; i++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Container(
              height: 44,
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
      ],
    );
  }
}
