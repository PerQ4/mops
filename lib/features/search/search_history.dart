import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Последние запросы поиска.
///
/// История живёт в памяти сеанса, а не в настройках: настройки лежат в
/// `lib/data`, и заводить там новый ключ ради подсказок — лишняя миграция
/// формата. Запросы нужны ровно затем, чтобы быстро повторить недавний поиск;
/// при перезапуске список начинается заново. Дубликаты не копятся: повторный
/// запрос переезжает в начало, а старый экземпляр убирается.
class SearchHistoryController extends Notifier<List<String>> {
  /// Сколько запросов держим: больше в колонку подсказок не влезает.
  static const int limit = 8;

  @override
  List<String> build() => const <String>[];

  void remember(String query) {
    final String text = query.trim();
    if (text.isEmpty) return;
    final List<String> next = <String>[
      text,
      ...state.where((String item) => item.toLowerCase() != text.toLowerCase()),
    ];
    state = next.length > limit ? next.sublist(0, limit) : next;
  }

  void remove(String query) {
    state = state.where((String item) => item != query).toList(growable: false);
  }

  void clear() => state = const <String>[];
}

final NotifierProvider<SearchHistoryController, List<String>>
    searchHistoryProvider =
    NotifierProvider<SearchHistoryController, List<String>>(
      SearchHistoryController.new,
    );
