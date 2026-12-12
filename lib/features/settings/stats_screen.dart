import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/layout.dart';
import '../../data/local/listening_stats.dart';
import '../../state/providers.dart';
import '../../widgets/empty_state.dart';

/// Период статистики. Выбор живёт только на экране: это способ посмотреть
/// данные, а не настройка, и запоминать его между запусками незачем.
enum _StatsPeriod {
  week('7 дней', 7),
  month('30 дней', 30),
  all('Всё время', null);

  const _StatsPeriod(this.label, this.days);

  final String label;
  final int? days;
}

/// Статистика прослушиваний (задача 8.1).
///
/// Все числа выводятся из журнала зачтённых прослушиваний: топы, повторы и
/// «давно не слушали» — не оценки и не догадки. Запись локальная; выключить её
/// и стереть журнал можно здесь же и в настройках.
class StatsScreen extends ConsumerStatefulWidget {
  const StatsScreen({super.key});

  @override
  ConsumerState<StatsScreen> createState() => _StatsScreenState();
}

class _StatsScreenState extends ConsumerState<StatsScreen> {
  _StatsPeriod _period = _StatsPeriod.all;

  @override
  Widget build(BuildContext context) {
    final List<ListenEvent> events = ref.watch(listeningStatsProvider);
    final bool recording = ref.watch(
      settingsControllerProvider.select(
        (settings) => settings.listeningStatsEnabled,
      ),
    );
    final DateTime? since = _period.days == null
        ? null
        : DateTime.now().subtract(Duration(days: _period.days!));
    final ListeningSummary summary = ListeningSummary.fromEvents(
      events,
      since: since,
    );
    final ColorScheme scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Статистика'),
        actions: <Widget>[
          if (events.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.delete_sweep_outlined),
              tooltip: 'Очистить статистику',
              onPressed: () => _confirmClear(events.length),
            ),
        ],
      ),
      body: ContentWidth(
        child: events.isEmpty
            ? EmptyState(
                icon: Icons.insights_outlined,
                title: 'Пока пусто',
                subtitle: 'Прослушивание попадёт сюда, когда трек сыграет '
                    'четыре минуты или половину своей длительности. '
                    'Считаются только реально проигранные секунды, и данные '
                    'остаются на этом компьютере.',
              )
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                children: <Widget>[
                  if (!recording) ...<Widget>[
                    _Notice(
                      icon: Icons.pause_circle_outline,
                      text: 'Запись выключена: новые прослушивания не '
                          'учитываются. Включить можно в настройках.',
                      color: scheme.tertiary,
                    ),
                    const SizedBox(height: 12),
                  ],
                  SegmentedButton<_StatsPeriod>(
                    segments: <ButtonSegment<_StatsPeriod>>[
                      for (final _StatsPeriod period in _StatsPeriod.values)
                        ButtonSegment<_StatsPeriod>(
                          value: period,
                          label: Text(period.label),
                        ),
                    ],
                    selected: <_StatsPeriod>{_period},
                    showSelectedIcon: false,
                    onSelectionChanged: (Set<_StatsPeriod> selected) {
                      setState(() => _period = selected.first);
                    },
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: _Metric(
                          label: 'Прослушивания',
                          value: '${summary.plays}',
                          hint: summary.repeats > 0
                              ? 'повторных: ${summary.repeats}'
                              : null,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _Metric(
                          label: 'Время',
                          value: _duration(
                            Duration(seconds: summary.seconds),
                          ),
                          hint: 'в зачётных прослушиваниях',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: _Metric(
                          label: 'Исполнители',
                          value: '${summary.uniqueArtists}',
                          hint: 'уникальных',
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _Metric(
                          label: 'Треки',
                          value: '${summary.uniqueTracks}',
                          hint: 'уникальных',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  if (summary.plays == 0)
                    _Notice(
                      icon: Icons.event_busy_outlined,
                      text: 'За этот период зачтённых прослушиваний нет — '
                          'выберите период пошире.',
                      color: scheme.secondary,
                    )
                  else ...<Widget>[
                    _ActivityChart(events: events, period: _period),
                    const SizedBox(height: 16),
                    if (summary.repeatTrack != null) ...<Widget>[
                      _Highlight(
                        icon: Icons.replay,
                        title: 'Снова и снова',
                        name: summary.repeatTrack!.name,
                        subtitle:
                            '${_listensLabel(summary.repeatTrack!.plays)} '
                            'за период',
                        color: scheme.secondary,
                      ),
                      const SizedBox(height: 12),
                    ],
                    _TopSection(
                      title: 'Исполнители',
                      icon: Icons.person_outline,
                      entries: summary.artists,
                    ),
                    _TopSection(
                      title: 'Альбомы',
                      icon: Icons.album_outlined,
                      entries: summary.albums,
                    ),
                    _TopSection(
                      title: 'Треки',
                      icon: Icons.music_note_outlined,
                      entries: summary.tracks,
                    ),
                  ],
                  if (summary.forgottenArtist != null) ...<Widget>[
                    const SizedBox(height: 8),
                    _Highlight(
                      icon: Icons.history_toggle_off,
                      title: 'Давно не слушали',
                      name: summary.forgottenArtist!.name,
                      subtitle: 'Последний раз — '
                          '${_ago(summary.forgottenArtist!.lastPlayed)}',
                      color: scheme.tertiary,
                    ),
                  ],
                  const SizedBox(height: 20),
                  Text(
                    'Зачёт — четыре минуты или половина трека. Время '
                    'считается по реально проигранному, без пауз и '
                    'перемоток. Журнал хранится только на этом компьютере.',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                  ),
                ],
              ),
      ),
    );
  }

  Future<void> _confirmClear(int count) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('Очистить статистику?'),
        content: Text(
          'Будут удалены все записи: ${_listensLabel(count)}. '
          'Отменить это нельзя.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Очистить'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref.read(listeningStatsProvider.notifier).clear();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Статистика очищена')),
    );
  }
}

/// Короткая карточка-предупреждение (запись выключена, период пуст).
class _Notice extends StatelessWidget {
  const _Notice({
    required this.icon,
    required this.text,
    required this.color,
  });

  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      color: color.withValues(alpha: 0.10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: <Widget>[
            Icon(icon, color: color, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                text,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Большое число с подписью.
class _Metric extends StatelessWidget {
  const _Metric({
    required this.label,
    required this.value,
    this.hint,
  });

  final String label;
  final String value;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: text.labelMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: text.headlineSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            if (hint != null)
              Text(
                hint!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Столбики активности в духе ArchiveTune.
///
/// Это только визуализация: точки считаются по уже зачтённым событиям,
/// сама агрегация статистики не меняется.
class _ActivityChart extends StatelessWidget {
  const _ActivityChart({required this.events, required this.period});

  final List<ListenEvent> events;
  final _StatsPeriod period;

  static const double _barHeight = 120;
  static const double _labelGap = 6;
  static const double _labelHeight = 14;
  static const double _minBar = 6;
  static const double _maxBar = 28;

  static const List<String> _weekdays = <String>[
    'пн',
    'вт',
    'ср',
    'чт',
    'пт',
    'сб',
    'вс',
  ];
  static const List<String> _months = <String>[
    'янв',
    'фев',
    'мар',
    'апр',
    'май',
    'июн',
    'июл',
    'авг',
    'сен',
    'окт',
    'ноя',
    'дек',
  ];

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final List<_ChartPoint> points = _points();
    int maxPlays = 0;
    for (final _ChartPoint point in points) {
      if (point.plays > maxPlays) maxPlays = point.plays;
    }
    // Системное «уменьшить движение» отключает рост столбиков.
    final bool animate = !MediaQuery.disableAnimationsOf(context);

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(Icons.bar_chart_rounded, size: 18, color: scheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    period == _StatsPeriod.all
                        ? 'Прослушивания по месяцам'
                        : 'Прослушивания по дням',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                if (maxPlays > 0)
                  Text(
                    'макс. $maxPlays',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                return TweenAnimationBuilder<double>(
                  key: ValueKey<_StatsPeriod>(period),
                  tween: Tween<double>(begin: animate ? 0 : 1, end: 1),
                  duration: animate
                      ? const Duration(milliseconds: 500)
                      : Duration.zero,
                  curve: Curves.easeOutCubic,
                  builder: (
                    BuildContext context,
                    double progress,
                    Widget? child,
                  ) =>
                      _bars(
                    context,
                    points,
                    maxPlays,
                    progress,
                    constraints.maxWidth,
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  /// Раскладка столбиков: ширина считается от доступного места.
  Widget _bars(
    BuildContext context,
    List<_ChartPoint> points,
    int maxPlays,
    double progress,
    double available,
  ) {
    if (points.isEmpty || available <= 0) return const SizedBox.shrink();
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final int count = points.length;

    // Зазор ужимается вместе со столбиками, чтобы точки не слипались.
    final double gap = count > 20 ? 2 : (count > 10 ? 4 : 6);
    final double rawWidth = (available - gap * (count - 1)) / count;
    final double barWidth = rawWidth.clamp(_minBar, _maxBar).toDouble();
    // Подписи прореживаем: не чаще, чем раз в 26 px.
    final int labelStep = math.max(
      1,
      math.min(count, ((count * 26) / available).ceil()),
    );
    final double totalWidth = barWidth * count + gap * (count - 1);
    final double chartBlock = _barHeight + _labelGap + _labelHeight;

    final LinearGradient fill = LinearGradient(
      begin: Alignment.bottomCenter,
      end: Alignment.topCenter,
      colors: <Color>[
        scheme.primary.withValues(alpha: 0.85),
        scheme.tertiary.withValues(alpha: 0.85),
      ],
    );
    final Color track =
        scheme.surfaceContainerHighest.withValues(alpha: 0.5);

    final Widget content = SizedBox(
      width: totalWidth,
      height: chartBlock,
      child: Stack(
        children: <Widget>[
          // Базовая линия под столбиками.
          Positioned(
            left: 0,
            right: 0,
            bottom: _labelGap + _labelHeight,
            child: Container(height: 1, color: scheme.outlineVariant),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              for (int i = 0; i < count; i++) ...<Widget>[
                if (i > 0) SizedBox(width: gap),
                _bar(
                  point: points[i],
                  barWidth: barWidth,
                  maxPlays: maxPlays,
                  progress: progress,
                  fill: fill,
                  track: track,
                  label: i % labelStep == 0 ? points[i].label : null,
                  text: text,
                  scheme: scheme,
                ),
              ],
            ],
          ),
        ],
      ),
    );

    // Узкое окно: ниже минимума столбики не сжимаем — прокручиваем.
    if (totalWidth > available + 0.5) {
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: content,
      );
    }
    return Center(child: content);
  }

  /// Один столбик: дорожка во всю высоту и растущая заливка.
  Widget _bar({
    required _ChartPoint point,
    required double barWidth,
    required int maxPlays,
    required double progress,
    required LinearGradient fill,
    required Color track,
    required String? label,
    required TextTheme text,
    required ColorScheme scheme,
  }) {
    final double target = point.plays == 0 || maxPlays == 0
        ? 0
        : (_barHeight * point.plays / maxPlays)
            .clamp(barWidth, _barHeight)
            .toDouble();
    final double height = target * progress;

    return SizedBox(
      width: barWidth,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          SizedBox(
            height: _barHeight,
            child: Stack(
              alignment: Alignment.bottomCenter,
              children: <Widget>[
                // Фон-дорожка: видно и там, где прослушиваний нет.
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: track,
                      borderRadius: BorderRadius.circular(barWidth / 2),
                    ),
                  ),
                ),
                if (height > 0)
                  Container(
                    width: barWidth,
                    height: height,
                    decoration: BoxDecoration(
                      gradient: fill,
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(barWidth / 2),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: _labelGap),
          SizedBox(
            height: _labelHeight,
            child: label == null
                ? null
                : Center(
                    child: OverflowBox(
                      maxWidth: 44,
                      child: Text(
                        label,
                        maxLines: 1,
                        softWrap: false,
                        style: text.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  /// Точки графика: дни для 7/30 дней и месяцы для «всего времени».
  List<_ChartPoint> _points() {
    final DateTime now = DateTime.now();
    final List<_ChartPoint> points = <_ChartPoint>[];
    final int? days = period.days;

    if (days != null) {
      final DateTime today = DateTime(now.year, now.month, now.day);
      final DateTime first = today.subtract(Duration(days: days - 1));
      final List<int> counts = List<int>.filled(days, 0);
      for (final ListenEvent event in events) {
        if (event.at.isBefore(first)) continue;
        final DateTime at = event.at;
        final int index =
            DateTime(at.year, at.month, at.day).difference(first).inDays;
        if (index >= 0 && index < days) counts[index]++;
      }
      for (int i = 0; i < days; i++) {
        final DateTime day = first.add(Duration(days: i));
        points.add(
          _ChartPoint(
            label: period == _StatsPeriod.week
                ? _weekdays[day.weekday - 1]
                : '${day.day}',
            plays: counts[i],
          ),
        );
      }
      return points;
    }

    // «Всё время» — по месяцам, не длиннее двух лет: столько журнал и хранит.
    DateTime? earliest;
    for (final ListenEvent event in events) {
      if (earliest == null || event.at.isBefore(earliest)) earliest = event.at;
    }
    final int last = now.year * 12 + now.month;
    int firstMonth = earliest == null
        ? last
        : earliest.year * 12 + earliest.month;
    if (last - firstMonth + 1 > 24) firstMonth = last - 23;
    final int months = last - firstMonth + 1;
    final List<int> counts = List<int>.filled(months, 0);
    for (final ListenEvent event in events) {
      final int index = event.at.year * 12 + event.at.month - firstMonth;
      if (index >= 0 && index < months) counts[index]++;
    }
    for (int i = 0; i < months; i++) {
      points.add(
        _ChartPoint(
          label: _months[(firstMonth + i - 1) % 12],
          plays: counts[i],
        ),
      );
    }
    return points;
  }
}

/// Точка графика: подпись под столбиком и число прослушиваний.
@immutable
class _ChartPoint {
  const _ChartPoint({required this.label, required this.plays});

  final String label;
  final int plays;
}

/// Топ одного вида: исполнители, альбомы или треки.
class _TopSection extends StatelessWidget {
  const _TopSection({
    required this.title,
    required this.icon,
    required this.entries,
  });

  final String title;
  final IconData icon;
  final List<StatsEntry> entries;

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) return const SizedBox.shrink();
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        margin: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
              child: Row(
                children: <Widget>[
                  Icon(icon, size: 18, color: scheme.primary),
                  const SizedBox(width: 8),
                  Text(
                    title,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ],
              ),
            ),
            for (int i = 0; i < entries.length; i++) ...<Widget>[
              if (i > 0) const Divider(height: 1, indent: 56),
              ListTile(
                dense: true,
                leading: CircleAvatar(
                  radius: 14,
                  backgroundColor: scheme.surfaceContainerHighest,
                  child: Text(
                    '${i + 1}',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
                title: Text(
                  entries[i].name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: entries[i].subtitle == null
                    ? null
                    : Text(
                        entries[i].subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                trailing: Text(
                  _listensLabel(entries[i].plays),
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Карточка наблюдения: «снова и снова» или «давно не слушали».
class _Highlight extends StatelessWidget {
  const _Highlight({
    required this.icon,
    required this.title,
    required this.name,
    required this.subtitle,
    required this.color,
  });

  final IconData icon;
  final String title;
  final String name;
  final String subtitle;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return Card(
      margin: EdgeInsets.zero,
      color: color.withValues(alpha: 0.10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: <Widget>[
            Icon(icon, color: color),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    title,
                    style: text.labelMedium?.copyWith(
                      color: color,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.titleSmall,
                  ),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodySmall,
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

String _listensLabel(int count) =>
    '$count ${_plural(count, 'прослушивание', 'прослушивания', 'прослушиваний')}';

String _plural(int count, String one, String few, String many) {
  final int mod100 = count % 100;
  if (mod100 >= 11 && mod100 <= 14) return many;
  switch (count % 10) {
    case 1:
      return one;
    case 2:
    case 3:
    case 4:
      return few;
    default:
      return many;
  }
}

String _duration(Duration value) {
  if (value.inHours > 0) {
    final int minutes = value.inMinutes % 60;
    return minutes == 0
        ? '${value.inHours} ч'
        : '${value.inHours} ч $minutes мин';
  }
  if (value.inMinutes > 0) return '${value.inMinutes} мин';
  return '${value.inSeconds} с';
}

String _ago(DateTime at) {
  final int days = DateTime.now().difference(at).inDays;
  if (days <= 0) return 'сегодня';
  return '$days ${_plural(days, 'день', 'дня', 'дней')} назад';
}
