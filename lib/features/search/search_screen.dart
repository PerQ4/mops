import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/layout.dart';
import '../../core/theme/material_shapes.dart';
import '../../data/models/models.dart';
import '../../data/sources/catalog_source.dart';
import '../../state/auth_controller.dart';
import '../../state/catalog_providers.dart';
import '../../state/library_providers.dart';
import '../../state/player_controller.dart';
import '../../state/shell.dart';
import '../../widgets/horizontal_list.dart';
import '../../widgets/media_card.dart';
import '../../widgets/track_tile.dart';
import '../common/navigation.dart';
import '../shell/destinations.dart';
import 'search_history.dart';
import 'search_results.dart';
import 'search_states.dart';

/// Поиск по YouTube Music.
///
/// Структура — из ArchiveTune 16: поле во всю ширину колонки, под ним чипы
/// типов, затем либо подсказки (пустой запрос и набор), либо выдача с крупной
/// карточкой «лучший результат» и секциями по типам. Выдача не запрашивается
/// на каждую букву: пока пользователь правит запрос, показываются подсказки, а
/// поиск уходит в сеть после подтверждения — так же ведёт себя оригинал.
class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focus = FocusNode();

  Timer? _debounce;

  /// Запрос, по которому спрашиваем подсказки: обновляется с задержкой, чтобы
  /// не бить по сети на каждую букву.
  String _lookup = '';

  /// Подтверждённый запрос — только для него запрашивается выдача.
  String _submitted = '';

  /// Поле в фокусе и в нём есть текст: показываем подсказки, а не результаты.
  bool _suggesting = false;

  SearchFilter _filter = SearchFilter.all;

  String get _text => _controller.text.trim();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocusChanged);
    // Намеренно без автофокуса: экран живёт в `IndexedStack` с самого запуска,
    // и захват фокуса при сборке отбирал бы его у других вкладок. Фокус
    // приходит либо по щелчку в поле, либо по сигналу повторного нажатия на
    // вкладку «Поиск».
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocusChanged);
    _debounce?.cancel();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (!mounted) return;
    setState(() => _suggesting = _focus.hasFocus && _text.isNotEmpty);
  }

  void _onChanged(String value) {
    final String text = value.trim();
    _debounce?.cancel();
    setState(() {
      // Подсказки показываем сразу, не дожидаясь сети: строка «Искать …»
      // появляется уже на первой букве.
      _suggesting = _focus.hasFocus && text.isNotEmpty;
      if (text.isEmpty) {
        _lookup = '';
        _submitted = '';
      }
    });
    if (text.isEmpty) return;
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      setState(() => _lookup = text);
    });
  }

  /// Подтверждает запрос: поле теряет фокус, а тело переключается на выдачу.
  void _commit(String value) {
    final String text = value.trim();
    if (text.isEmpty) {
      _clear();
      return;
    }
    _debounce?.cancel();
    if (_controller.text != text) {
      _controller.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    }
    _focus.unfocus();
    ref.read(searchHistoryProvider.notifier).remember(text);
    setState(() {
      _lookup = text;
      _submitted = text;
      _suggesting = false;
    });
  }

  void _clear() {
    _debounce?.cancel();
    _controller.clear();
    setState(() {
      _lookup = '';
      _submitted = '';
      _suggesting = false;
    });
    _focus.requestFocus();
  }

  /// Смена чипа сразу показывает выдачу этого типа; без запроса — ведёт курсор
  /// в поле, потому что фильтровать пока нечего.
  void _selectFilter(SearchFilter filter) {
    if (filter == _filter) return;
    setState(() => _filter = filter);
    if (_text.isNotEmpty) {
      _commit(_text);
    } else {
      _focus.requestFocus();
    }
  }

  void _pickSuggestion(String value) => _commit(value);

  /// Повторное нажатие на вкладку «Поиск»: фокус и выделение запроса, чтобы
  /// его можно было сразу заменить.
  void _focusFromTab() {
    _focus.requestFocus();
    if (_controller.text.isNotEmpty) {
      _controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _controller.text.length,
      );
    }
    setState(() => _suggesting = _text.isNotEmpty);
  }

  @override
  Widget build(BuildContext context) {
    // Слушаем не состояние вкладки, а сигнал навигации: обычный переход
    // фокус не трогает, а повторное нажатие — ставит курсор.
    ref.listen<int>(searchFocusRequestProvider, (int? previous, int next) {
      if (previous == null || previous == next) return;
      if (!mounted) return;
      _focusFromTab();
    });
    // Уходя с раздела, забираем фокус: иначе он остался бы в скрытом поле
    // `IndexedStack`, и печать на другой вкладке уходила бы в поиск.
    ref.listen<int>(shellIndexProvider, (int? previous, int next) {
      if (next != ShellDestination.search.index && _focus.hasFocus) {
        _focus.unfocus();
      }
    });

    final String text = _text;
    final bool showResults =
        text.isNotEmpty && !_suggesting && _submitted == text;

    return Scaffold(
      body: Stack(
        children: <Widget>[
          const Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: ReelTonalBackdrop(height: 360),
          ),
          Column(
            children: <Widget>[
              _SearchHeader(
                controller: _controller,
                focusNode: _focus,
                filter: _filter,
                onChanged: _onChanged,
                onSubmitted: _commit,
                onClear: _clear,
                onFilter: _selectFilter,
              ),
              Expanded(
                child: text.isEmpty
                    ? _SearchEmptyState(onPick: _pickSuggestion)
                    : showResults
                    ? SearchResultsView(
                        query: _submitted,
                        filter: _filter,
                        onSeeAll: _selectFilter,
                      )
                    : _SuggestionsView(
                        text: text,
                        lookup: _lookup,
                        onPick: _pickSuggestion,
                      ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Шапка экрана: поле ввода и чипы типов.
class _SearchHeader extends StatelessWidget {
  const _SearchHeader({
    required this.controller,
    required this.focusNode,
    required this.filter,
    required this.onChanged,
    required this.onSubmitted,
    required this.onClear,
    required this.onFilter,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final SearchFilter filter;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onClear;
  final ValueChanged<SearchFilter> onFilter;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool hasText = controller.text.isNotEmpty;

    return ContentWidth(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppLayout.gutter,
          20,
          AppLayout.gutter,
          0,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            TextField(
              controller: controller,
              focusNode: focusNode,
              textInputAction: TextInputAction.search,
              onChanged: onChanged,
              onSubmitted: onSubmitted,
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w500),
              decoration: InputDecoration(
                hintText: 'Треки, альбомы, исполнители…',
                prefixIcon: const Icon(Icons.search_rounded, size: 24),
                suffixIcon: hasText
                    ? IconButton(
                        tooltip: 'Очистить',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: onClear,
                      )
                    : null,
                filled: true,
                fillColor: scheme.surfaceContainerHigh,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 18,
                ),
                border: _fieldBorder(BorderSide.none),
                enabledBorder: _fieldBorder(BorderSide.none),
                focusedBorder: _fieldBorder(
                  BorderSide(
                    color: scheme.primary.withValues(alpha: 0.6),
                    width: 1.5,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            _FilterChips(selected: filter, onSelected: onFilter),
          ],
        ),
      ),
    );
  }

  OutlineInputBorder _fieldBorder(BorderSide side) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(28),
    borderSide: side,
  );
}

/// Чипы типов. Набор — только то, что умеет источник: треки, альбомы,
/// исполнители и плейлисты. «Видео» источник тоже принимает, но отдельной
/// строкой не показывается: такие элементы приходят треками (`SearchFilter`).
class _FilterChips extends StatelessWidget {
  const _FilterChips({required this.selected, required this.onSelected});

  final SearchFilter selected;
  final ValueChanged<SearchFilter> onSelected;

  static const List<SearchFilter> filters = <SearchFilter>[
    SearchFilter.all,
    SearchFilter.songs,
    SearchFilter.albums,
    SearchFilter.artists,
    SearchFilter.playlists,
  ];

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: HorizontalList(
        height: 44,
        padding: EdgeInsets.zero,
        showScrollbar: false,
        separator: 8,
        itemCount: filters.length,
        itemBuilder: (BuildContext context, int index) {
          final SearchFilter filter = filters[index];
          return Align(
            alignment: Alignment.centerLeft,
            child: _SearchChip(
              label: filter.label,
              icon: _filterIcon(filter),
              selected: filter == selected,
              onTap: () => onSelected(filter),
            ),
          );
        },
      ),
    );
  }
}

IconData _filterIcon(SearchFilter filter) => switch (filter) {
  SearchFilter.all => Icons.search_rounded,
  SearchFilter.songs => Icons.music_note_rounded,
  SearchFilter.videos => Icons.smart_display_outlined,
  SearchFilter.albums => Icons.album_outlined,
  SearchFilter.artists => Icons.person_outline_rounded,
  SearchFilter.playlists => Icons.queue_music_rounded,
};

class _SearchChip extends StatefulWidget {
  const _SearchChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_SearchChip> createState() => _SearchChipState();
}

class _SearchChipState extends State<_SearchChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Color background = widget.selected
        ? scheme.secondaryContainer
        : _hovered
        ? scheme.surfaceContainerHighest
        : scheme.surfaceContainerHigh;
    final Color foreground = widget.selected
        ? scheme.onSecondaryContainer
        : scheme.onSurfaceVariant;

    return MouseRegion(
      onEnter: (PointerEnterEvent _) => setState(() => _hovered = true),
      onExit: (PointerExitEvent _) => setState(() => _hovered = false),
      child: SizedBox(
        height: 40,
        child: Material(
          color: background,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(widget.icon, size: 18, color: foreground),
                  const SizedBox(width: 8),
                  Text(
                    widget.label,
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: foreground,
                      fontWeight: widget.selected
                          ? FontWeight.w700
                          : FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Пустой запрос: подсказка-заголовок, недавние запросы и то, что можно
/// послушать прямо сейчас.
class _SearchEmptyState extends ConsumerWidget {
  const _SearchEmptyState({required this.onPick});

  final ValueChanged<String> onPick;

  /// Популярные направления — прежние «тренды» поиска.
  static const List<(String, IconData)> _trends = <(String, IconData)>[
    ('Новинки музыки', Icons.new_releases_outlined),
    ('Чарты', Icons.trending_up),
    ('Спокойная музыка', Icons.self_improvement_outlined),
    ('Для тренировки', Icons.fitness_center),
    ('Русский рэп', Icons.mic_external_on_outlined),
    ('Классика', Icons.piano_outlined),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final List<String> history = ref.watch(searchHistoryProvider);
    final bool signedIn = ref.watch(
      authControllerProvider.select((AuthState s) => s.isSignedIn),
    );
    final AsyncValue<List<Artist>> artists = ref.watch(
      libraryArtistsAllProvider,
    );
    final AsyncValue<List<Track>> songs = ref.watch(likedSongsProvider);

    final List<Artist> artistList = artists.value ?? const <Artist>[];
    final List<Track> songList = songs.value ?? const <Track>[];

    return ContentWidth(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppLayout.gutter,
          8,
          AppLayout.gutter,
          24 + AppLayout.floatingDockClearance,
        ),
        children: <Widget>[
          const _SearchLead(),
          _SectionLabel(
            'Недавние',
            action: history.isEmpty
                ? null
                : TextButton(
                    onPressed: () =>
                        ref.read(searchHistoryProvider.notifier).clear(),
                    child: const Text('Очистить'),
                  ),
          ),
          if (history.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.history_rounded,
                    size: 20,
                    color: scheme.outline,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Здесь появятся последние запросы',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: scheme.outline,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            for (final String query in history)
              _SuggestionRow(
                icon: Icons.history_rounded,
                label: query,
                onTap: () => onPick(query),
                onRemove: () =>
                    ref.read(searchHistoryProvider.notifier).remove(query),
              ),
          const _SectionLabel('Тренды'),
          for (final (String label, IconData icon) in _trends)
            _SuggestionRow(
              icon: icon,
              label: label,
              onTap: () => onPick(label),
            ),
          if (signedIn && artistList.isNotEmpty) ...<Widget>[
            const _SectionLabel('Из вашей библиотеки'),
            HorizontalList(
              height: 176,
              padding: EdgeInsets.zero,
              showScrollbar: false,
              separator: 12,
              itemCount: artistList.length,
              itemBuilder: (BuildContext context, int index) {
                final Artist artist = artistList[index];
                return SizedBox(
                  width: 140,
                  child: BrowseItemCard(
                    item: ArtistItem(artist),
                    width: 140,
                    onTap: (BrowseItem _) =>
                        AppRoutes.artist(context, artist.id),
                  ),
                );
              },
            ),
          ],
          if (signedIn && songList.isNotEmpty) ...<Widget>[
            const _SectionLabel('Любимые треки'),
            for (final Track track in songList.take(5))
              TrackTile(
                track: track,
                onTap: () => ref
                    .read(playerControllerProvider.notifier)
                    .playTrack(track, context: songList),
              ),
          ],
        ],
      ),
    );
  }
}

/// Заголовок пустого поиска: что здесь можно делать.
class _SearchLead extends StatelessWidget {
  const _SearchLead();

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 18),
      child: Row(
        children: <Widget>[
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: scheme.primaryContainer,
              borderRadius: BorderRadius.circular(18),
            ),
            alignment: Alignment.center,
            child: Icon(
              Icons.search_rounded,
              size: 26,
              color: scheme.onPrimaryContainer,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  'Найдите что послушать',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Треки, альбомы, исполнители и плейлисты YouTube Music',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Подсказки при наборе: «Искать …», подсказки источника и совпадения из
/// истории. Список заменяет выдачу, пока запрос не подтверждён, — как в
/// развёрнутом `SearchBar` у ArchiveTune.
class _SuggestionsView extends ConsumerWidget {
  const _SuggestionsView({
    required this.text,
    required this.lookup,
    required this.onPick,
  });

  final String text;

  /// Запрос с задержкой: по нему спрашиваем подсказки у источника.
  final String lookup;

  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final List<String> history = ref.watch(searchHistoryProvider);
    final AsyncValue<List<String>>? remote = lookup.isEmpty
        ? null
        : ref.watch(searchSuggestionsProvider(lookup));

    final String needle = text.toLowerCase();
    final List<String> historyMatches = <String>[
      for (final String query in history)
        if (query.toLowerCase() != needle &&
            query.toLowerCase().contains(needle))
          query,
    ].take(3).toList(growable: false);

    final List<String> suggestions = <String>[
      for (final String suggestion in remote?.value ?? const <String>[])
        if (suggestion.trim().isNotEmpty &&
            suggestion.trim().toLowerCase() != needle)
          suggestion,
    ];

    return ContentWidth(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppLayout.gutter,
          4,
          AppLayout.gutter,
          24 + AppLayout.floatingDockClearance,
        ),
        children: <Widget>[
          const _SectionLabel('Подсказки'),
          _SuggestionRow(
            icon: Icons.search_rounded,
            label: 'Искать «$text»',
            bold: true,
            onTap: () => onPick(text),
          ),
          if (remote == null ||
              (remote.isLoading && !remote.hasError && !remote.hasValue))
            const SearchSuggestionsSkeleton()
          else
            for (final String suggestion in suggestions)
              _SuggestionRow(
                icon: Icons.search_rounded,
                label: suggestion,
                onTap: () => onPick(suggestion),
              ),
          if (remote != null &&
              remote.hasError &&
              (remote.value?.isEmpty ?? true))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.cloud_off_rounded,
                    size: 18,
                    color: scheme.outline,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Подсказки источника недоступны — запрос можно ввести вручную.',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.outline,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (historyMatches.isNotEmpty) ...<Widget>[
            const _SectionLabel('Из истории'),
            for (final String query in historyMatches)
              _SuggestionRow(
                icon: Icons.history_rounded,
                label: query,
                onTap: () => onPick(query),
                onRemove: () =>
                    ref.read(searchHistoryProvider.notifier).remove(query),
              ),
          ],
        ],
      ),
    );
  }
}

/// Мелкий заголовок списка — как `SearchSectionLabel` в ArchiveTune:
/// `titleSmall` цветом `primary` с необязательным действием справа.
class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.title, {this.action});

  final String title;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 8),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: scheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          ?action,
        ],
      ),
    );
  }
}

/// Строка подсказки: иконка, текст и (у истории) удаление.
class _SuggestionRow extends StatelessWidget {
  const _SuggestionRow({
    required this.icon,
    required this.label,
    required this.onTap,
    this.onRemove,
    this.bold = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final VoidCallback? onRemove;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
            child: Row(
              children: <Widget>[
                Icon(icon, size: 20, color: scheme.onSurfaceVariant),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodyLarge?.copyWith(
                      fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
                if (onRemove != null)
                  IconButton(
                    tooltip: 'Удалить из истории',
                    iconSize: 18,
                    constraints: const BoxConstraints.tightFor(
                      width: 36,
                      height: 36,
                    ),
                    padding: EdgeInsets.zero,
                    color: scheme.onSurfaceVariant,
                    icon: const Icon(Icons.close_rounded),
                    onPressed: onRemove,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
