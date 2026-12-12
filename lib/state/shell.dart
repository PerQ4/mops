import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Выбранный раздел верхнего уровня.
///
/// Хранится в провайдере, а не в состоянии виджета: навигация живёт в островке
/// внизу, и ей нужно управлять оболочкой снаружи.
class ShellIndexController extends Notifier<int> {
  @override
  int build() => 0;

  void select(int index) => state = index;
}

final NotifierProvider<ShellIndexController, int> shellIndexProvider =
    NotifierProvider<ShellIndexController, int>(ShellIndexController.new);

/// Сигнал «поставь курсор в поле поиска».
///
/// Счётчик, а не `bool`: нажатия подряд должны доходить до экрана каждым
/// щелчком, даже если между ними ничего не изменилось. Экран поиска слушает
/// значение и просит фокус у своего поля; навигация трогает счётчик только
/// тогда, когда вкладка «Поиск» уже открыта, — при обычном переходе фокус
/// навязывать нельзя.
class SearchFocusController extends Notifier<int> {
  @override
  int build() => 0;

  void request() => state++;
}

final NotifierProvider<SearchFocusController, int> searchFocusRequestProvider =
    NotifierProvider<SearchFocusController, int>(SearchFocusController.new);
