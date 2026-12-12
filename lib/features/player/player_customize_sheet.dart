import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/seed_colors.dart';
import '../../data/local/app_settings.dart';
import '../../data/models/models.dart';
import '../../state/player_controller.dart';
import '../../state/providers.dart';

/// Ширина выезжающей панели на широком окне.
///
/// 360 — как у правой панели плеера: панель настройки не должна быть шире
/// рабочей поверхности, которую она сдвигает.
const double kPlayerCustomizeWidth = 360;

/// Открывает панель настройки экрана на узком окне.
///
/// Здесь именно модальный лист: на телефоне выезжающая сбоку панель съела бы
/// весь экран. Прокрутка внутри — потому что все разделы выше 800 px не
/// помещаются.
Future<void> showPlayerCustomizeModal(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (BuildContext context) {
      return SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.9,
        child: PlayerCustomizePanel(
          modal: true,
          onClose: () => Navigator.of(context).maybePop(),
        ),
      );
    },
  );
}

/// Настройка полноэкранного плеера прямо из него.
///
/// Все значения — общие настройки приложения: второго набора у панели нет.
/// Изменения пишутся сразу, без «Сохранить», поэтому экран за панелью живёт
/// и перерисовывается на каждое действие.
class PlayerCustomizePanel extends ConsumerWidget {
  const PlayerCustomizePanel({
    required this.onClose,
    this.modal = false,
    super.key,
  });

  /// Закрыть панель: на широком экране — убрать слой, в листе — `pop`.
  final VoidCallback onClose;

  /// Лист уже лежит на своей поверхности (низ окна) и сам задаёт фон.
  final bool modal;

  static const double _blurMax = 64;

  /// Пресеты — один жест вместо перебора переключателей.
  static const Map<_PlayerPreset, String> _presetLabels =
      <_PlayerPreset, String>{
        _PlayerPreset.archiveTune: 'Как в ArchiveTune',
        _PlayerPreset.minimal: 'Минимал',
        _PlayerPreset.defaults: 'Как было',
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppSettings settings = ref.watch(settingsControllerProvider);
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;

    final Widget content = CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): onClose,
      },
      child: Focus(
        autofocus: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _Header(onClose: onClose),
            Divider(
              height: 1,
              color: scheme.outlineVariant.withValues(alpha: 0.5),
            ),
            Expanded(
              child: Scrollbar(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                  children: <Widget>[
                    _SectionTitle(title: 'Пресеты', color: scheme.primary),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: <Widget>[
                        for (final MapEntry<_PlayerPreset, String> preset
                            in _presetLabels.entries)
                          ChoiceChip(
                            label: Text(preset.value),
                            selected: _activePreset(settings) == preset.key,
                            showCheckmark: false,
                            onSelected: (_) => _applyPreset(ref, preset.key),
                          ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    _Section(
                      title: 'Фон и обложка',
                      children: <Widget>[
                        _TapRow(
                          title: 'Фон',
                          value: settings.playerBackgroundStyle.label,
                          onTap: () => _pickBackground(
                            context,
                            ref,
                            settings.playerBackgroundStyle,
                          ),
                        ),
                        _SwitchRow(
                          title: 'Размытие',
                          subtitle: 'Смягчать фон под обложкой',
                          value: !settings.disableBlur,
                          onChanged: (bool value) => ref
                              .read(settingsControllerProvider.notifier)
                              .setDisableBlur(!value),
                        ),
                        if (!settings.disableBlur)
                          _SliderRow(
                            title: 'Сила размытия',
                            value: settings.blurRadius.clamp(0, _blurMax),
                            min: 0,
                            max: _blurMax,
                            divisions: _blurMax.round(),
                            valueText: settings.blurRadius.round().toString(),
                            onChanged: (double value) => ref
                                .read(settingsControllerProvider.notifier)
                                .setBlurRadius(value),
                          ),
                        _SwitchRow(
                          title: 'Живая обложка',
                          subtitle: 'Обложка дышит и светится по краю',
                          value: settings.liveCoverEnabled,
                          onChanged: (bool value) => ref
                              .read(settingsControllerProvider.notifier)
                              .setLiveCoverEnabled(value),
                        ),
                        _SwitchRow(
                          title: 'Canvas',
                          subtitle: 'Анимированная обложка вместо картинки',
                          value: settings.canvasArtwork,
                          onChanged: (bool value) => ref
                              .read(settingsControllerProvider.notifier)
                              .setCanvasArtwork(value),
                        ),
                        _CanvasStatusLine(
                          track: ref.watch(
                            playerControllerProvider.select(
                              (PlayerUiState s) => s.current,
                            ),
                          ),
                        ),
                        _SwitchRow(
                          title: 'Визуализатор',
                          subtitle: 'Свечение или полосы по уровню звука',
                          value: settings.visualizerEnabled,
                          onChanged: (bool value) => ref
                              .read(settingsControllerProvider.notifier)
                              .setVisualizerEnabled(value),
                        ),
                        if (settings.visualizerEnabled)
                          _ChoiceSegment<VisualizerStyle>(
                            values: VisualizerStyle.values,
                            selected: settings.visualizerStyle,
                            label: (VisualizerStyle v) => v.label,
                            onSelected: (VisualizerStyle v) => ref
                                .read(settingsControllerProvider.notifier)
                                .setVisualizerStyle(v),
                          ),
                      ],
                    ),
                    _Section(
                      title: 'Полосы и ручки',
                      children: <Widget>[
                        _TapRow(
                          title: 'Полоса перемотки',
                          value: settings.progressBarStyle.label,
                          onTap: () => _pickProgressStyle(
                            context,
                            ref,
                            volume: false,
                            current: settings.progressBarStyle,
                          ),
                        ),
                        _TapRow(
                          title: 'Ползунок громкости',
                          value: settings.volumeSliderStyle.label,
                          onTap: () => _pickProgressStyle(
                            context,
                            ref,
                            volume: true,
                            current: settings.volumeSliderStyle,
                          ),
                        ),
                        _SwitchRow(
                          title: 'Показывать времена',
                          subtitle: 'Подписи времени под полосой перемотки',
                          value: settings.showPlayerTimes,
                          onChanged: (bool value) => ref
                              .read(settingsControllerProvider.notifier)
                              .setShowPlayerTimes(value),
                        ),
                      ],
                    ),
                    if (settings.liveCoverEnabled)
                      _Section(
                        title: 'Живая обложка',
                        children: <Widget>[
                          _SliderRow(
                            title: 'Скорость течения',
                            value: settings.liquidSpeed,
                            min: 0.2,
                            max: 3,
                            divisions: 28,
                            valueText:
                                '${settings.liquidSpeed.toStringAsFixed(1)}×',
                            onChanged: (double value) => ref
                                .read(settingsControllerProvider.notifier)
                                .setLiquidSpeed(value),
                          ),
                          _SliderRow(
                            title: 'Масштаб пятен',
                            value: settings.liquidScale,
                            min: 0.5,
                            max: 2.5,
                            divisions: 20,
                            valueText:
                                '${settings.liquidScale.toStringAsFixed(1)}×',
                            onChanged: (double value) => ref
                                .read(settingsControllerProvider.notifier)
                                .setLiquidScale(value),
                          ),
                          _SliderRow(
                            title: 'Насыщенность цвета',
                            value: settings.liquidSaturation,
                            min: 0,
                            max: 1.5,
                            divisions: 30,
                            valueText:
                                '${(settings.liquidSaturation * 100).round()}%',
                            onChanged: (double value) => ref
                                .read(settingsControllerProvider.notifier)
                                .setLiquidSaturation(value),
                          ),
                          _ChoiceSegment<LiquidColorSource>(
                            values: LiquidColorSource.values,
                            selected: settings.liquidColorSource,
                            label: (LiquidColorSource v) =>
                                v == LiquidColorSource.theme
                                    ? 'Тема'
                                    : 'Обложка',
                            onSelected: (LiquidColorSource v) => ref
                                .read(settingsControllerProvider.notifier)
                                .setLiquidColorSource(v),
                          ),
                        ],
                      ),
                    _Section(
                      title: 'Цвет и палитра',
                      children: <Widget>[
                        _ChoiceSegment<ColorSource>(
                          values: ColorSource.values,
                          selected: settings.colorSource,
                          label: (ColorSource v) => v == ColorSource.seed
                              ? 'Из темы'
                              : 'Из обложки',
                          onSelected: (ColorSource v) => ref
                              .read(settingsControllerProvider.notifier)
                              .setColorSource(v),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                          child: Text(
                            'Из обложки — палитра подстраивается под трек. '
                            'Из темы — цвета приложения не меняются.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                    _Section(
                      title: 'Подпись трека',
                      children: <Widget>[
                        _ChoiceSegment<PlayerInfoAlignment>(
                          values: PlayerInfoAlignment.values,
                          selected: settings.playerInfoAlignment,
                          label: (PlayerInfoAlignment v) => v.label,
                          onSelected: (PlayerInfoAlignment v) => ref
                              .read(settingsControllerProvider.notifier)
                              .setPlayerInfoAlignment(v),
                        ),
                        _SwitchRow(
                          title: 'Показывать кодек и качество',
                          subtitle: 'Бейдж WEBM рядом с исполнителем',
                          value: settings.showTrackQuality,
                          onChanged: (bool value) => ref
                              .read(settingsControllerProvider.notifier)
                              .setShowTrackQuality(value),
                        ),
                      ],
                    ),
                    _Section(
                      title: 'Текст песни',
                      children: <Widget>[
                        _ChoiceSegment<LyricsPlacement>(
                          values: LyricsPlacement.values,
                          selected: settings.lyricsPlacement,
                          label: (LyricsPlacement v) => switch (v) {
                            LyricsPlacement.off => 'Выключен',
                            LyricsPlacement.queue => 'Очередь',
                            LyricsPlacement.artwork => 'Обложка',
                          },
                          onSelected: (LyricsPlacement v) => ref
                              .read(settingsControllerProvider.notifier)
                              .setLyricsPlacement(v),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                          child: Text(
                            settings.lyricsPlacement.description,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        if (settings.lyricsPlacement != LyricsPlacement.off)
                          ...<Widget>[
                            _ChoiceSegment<LyricsMode>(
                              values: LyricsMode.values,
                              selected: settings.lyricsMode,
                              label: (LyricsMode v) => switch (v) {
                                LyricsMode.classic => 'Классика',
                                LyricsMode.v2 => 'V2',
                                LyricsMode.enhanced => 'Enhanced',
                              },
                              onSelected: (LyricsMode v) => ref
                                  .read(settingsControllerProvider.notifier)
                                  .setLyricsMode(v),
                            ),
                            _SwitchRow(
                              title: 'Автопрокрутка',
                              subtitle: 'Список сам следует за поющейся строкой',
                              value: settings.lyricsAutoScroll,
                              onChanged: (bool value) => ref
                                  .read(settingsControllerProvider.notifier)
                                  .setLyricsAutoScroll(value),
                            ),
                            _SliderRow(
                              title: 'Масштаб активной строки',
                              value: settings.effectiveLyricsActiveLineScale,
                              min: 0.8,
                              max: 1.6,
                              divisions: 16,
                              valueText:
                                  '${(settings.effectiveLyricsActiveLineScale * 100).round()}%',
                              onChanged: (double value) => ref
                                  .read(settingsControllerProvider.notifier)
                                  .setLyricsActiveLineScale(value),
                            ),
                            _SliderRow(
                              title: 'Прозрачность неактивных строк',
                              value: settings.lyricsInactiveOpacity,
                              min: 0.2,
                              max: 1,
                              divisions: 16,
                              valueText:
                                  '${(settings.lyricsInactiveOpacity * 100).round()}%',
                              onChanged: (double value) => ref
                                  .read(settingsControllerProvider.notifier)
                                  .setLyricsInactiveOpacity(value),
                            ),
                            _ChoiceSegment<LyricsColumnWidth>(
                              values: LyricsColumnWidth.values,
                              selected: settings.lyricsColumnWidth,
                              label: (LyricsColumnWidth v) => switch (v) {
                                LyricsColumnWidth.narrow => 'Узкая',
                                LyricsColumnWidth.normal => 'Обычная',
                                LyricsColumnWidth.full => 'Широкая',
                              },
                              onSelected: (LyricsColumnWidth v) => ref
                                  .read(settingsControllerProvider.notifier)
                                  .setLyricsColumnWidth(v),
                            ),
                          ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );

    if (modal) return content;

    return Material(
      color: scheme.surfaceContainerHigh,
      elevation: 12,
      child: content,
    );
  }

  /// Какой пресет сейчас включён. Совпадение по полям, а не по имени: любую
  /// ручную правку пресет должен переставать подсвечивать.
  static _PlayerPreset? _activePreset(AppSettings s) {
    bool matches(
      _PlayerPreset preset,
      PlayerBackgroundStyle background,
      bool blur,
      bool liveCover,
      bool canvas,
      bool visualizer,
      LyricsPlacement lyrics,
      bool showTimes,
      bool showQuality,
    ) =>
        s.playerBackgroundStyle == background &&
        s.disableBlur == !blur &&
        s.blurRadius.round() == 48 &&
        s.liveCoverEnabled == liveCover &&
        s.canvasArtwork == canvas &&
        s.visualizerEnabled == visualizer &&
        s.visualizerStyle == VisualizerStyle.halo &&
        s.lyricsPlacement == lyrics &&
        s.showPlayerTimes == showTimes &&
        s.showTrackQuality == showQuality;

    if (matches(
          _PlayerPreset.archiveTune,
          PlayerBackgroundStyle.gradient,
          true,
          false,
          true,
          false,
          LyricsPlacement.off,
          true,
          true,
        ) &&
        s.progressBarStyle == ProgressBarStyle.standard &&
        s.lyricsAutoScroll &&
        s.lyricsColumnWidth == LyricsColumnWidth.normal) {
      return _PlayerPreset.archiveTune;
    }
    if (matches(
      _PlayerPreset.minimal,
      PlayerBackgroundStyle.coloring,
      false,
      false,
      false,
      false,
      LyricsPlacement.off,
      false,
      false,
    )) {
      return _PlayerPreset.minimal;
    }
    if (matches(
          _PlayerPreset.defaults,
          PlayerBackgroundStyle.gradient,
          true,
          false,
          false,
          false,
          LyricsPlacement.off,
          true,
          true,
        ) &&
        s.progressBarStyle == ProgressBarStyle.standard &&
        s.volumeSliderStyle == ProgressBarStyle.standard &&
        s.colorSource == ColorSource.seed &&
        s.liquidSpeed == 1 &&
        s.liquidScale == 1 &&
        s.liquidSaturation == 1 &&
        s.liquidColorSource == LiquidColorSource.artwork &&
        s.lyricsMode == LyricsMode.classic &&
        s.lyricsAutoScroll &&
        s.lyricsActiveLineScale == 0 &&
        s.lyricsInactiveOpacity == 1 &&
        s.lyricsColumnWidth == LyricsColumnWidth.normal &&
        s.playerInfoAlignment == PlayerInfoAlignment.center) {
      return _PlayerPreset.defaults;
    }
    return null;
  }

  static Future<void> _applyPreset(WidgetRef ref, _PlayerPreset preset) {
    final SettingsController controller = ref.read(
      settingsControllerProvider.notifier,
    );
    return switch (preset) {
      _PlayerPreset.archiveTune => controller.setPlayerLook(
        background: PlayerBackgroundStyle.gradient,
        blur: true,
        blurRadius: 48,
        liveCover: false,
        canvas: true,
        visualizer: false,
        visualizerStyle: VisualizerStyle.halo,
        lyrics: LyricsPlacement.off,
        progressBarStyle: ProgressBarStyle.standard,
        showPlayerTimes: true,
        showTrackQuality: true,
        lyricsAutoScroll: true,
        lyricsColumnWidth: LyricsColumnWidth.normal,
      ),
      _PlayerPreset.minimal => controller.setPlayerLook(
        background: PlayerBackgroundStyle.coloring,
        blur: false,
        blurRadius: 48,
        liveCover: false,
        canvas: false,
        visualizer: false,
        visualizerStyle: VisualizerStyle.halo,
        lyrics: LyricsPlacement.off,
        showPlayerTimes: false,
        showTrackQuality: false,
      ),
      _PlayerPreset.defaults => controller.setPlayerLook(
        background: PlayerBackgroundStyle.gradient,
        blur: true,
        blurRadius: 48,
        liveCover: false,
        canvas: false,
        visualizer: false,
        visualizerStyle: VisualizerStyle.halo,
        lyrics: LyricsPlacement.off,
        progressBarStyle: ProgressBarStyle.standard,
        volumeSliderStyle: ProgressBarStyle.standard,
        showPlayerTimes: true,
        showTrackQuality: true,
        colorSource: ColorSource.seed,
        liquidSpeed: 1,
        liquidScale: 1,
        liquidSaturation: 1,
        liquidColorSource: LiquidColorSource.artwork,
        lyricsMode: LyricsMode.classic,
        lyricsAutoScroll: true,
        lyricsActiveLineScale: 0,
        lyricsInactiveOpacity: 1,
        lyricsColumnWidth: LyricsColumnWidth.normal,
        playerInfoAlignment: PlayerInfoAlignment.center,
      ),
    };
  }

  static Future<void> _pickBackground(
    BuildContext context,
    WidgetRef ref,
    PlayerBackgroundStyle current,
  ) async {
    final PlayerBackgroundStyle? result =
        await showDialog<PlayerBackgroundStyle>(
          context: context,
          builder: (BuildContext context) => SimpleDialog(
            title: const Text('Фон плеера'),
            children: <Widget>[
              RadioGroup<PlayerBackgroundStyle>(
                groupValue: current,
                onChanged: (PlayerBackgroundStyle? value) {
                  if (value != null) Navigator.of(context).pop(value);
                },
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    for (final PlayerBackgroundStyle style
                        in PlayerBackgroundStyle.values)
                      RadioListTile<PlayerBackgroundStyle>(
                        value: style,
                        title: Text(style.label),
                        subtitle: Text(style.description),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
    if (result != null) {
      await ref
          .read(settingsControllerProvider.notifier)
          .setPlayerBackgroundStyle(result);
    }
  }

  static Future<void> _pickProgressStyle(
    BuildContext context,
    WidgetRef ref, {
    required bool volume,
    required ProgressBarStyle current,
  }) async {
    final ProgressBarStyle? result = await showDialog<ProgressBarStyle>(
      context: context,
      builder: (BuildContext context) => SimpleDialog(
        title: Text(volume ? 'Ползунок громкости' : 'Полоса перемотки'),
        children: <Widget>[
          RadioGroup<ProgressBarStyle>(
            groupValue: current,
            onChanged: (ProgressBarStyle? value) {
              if (value != null) Navigator.of(context).pop(value);
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                for (final ProgressBarStyle style in ProgressBarStyle.values)
                  RadioListTile<ProgressBarStyle>(
                    value: style,
                    title: Text(style.label),
                    subtitle: Text(style.description),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (result == null) return;
    final SettingsController controller = ref.read(
      settingsControllerProvider.notifier,
    );
    if (volume) {
      await controller.setVolumeSliderStyle(result);
    } else {
      await controller.setProgressBarStyle(result);
    }
  }
}

enum _PlayerPreset { archiveTune, minimal, defaults }

class _Header extends StatelessWidget {
  const _Header({required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 8, 8),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              'Настройка экрана',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Закрыть',
            icon: const Icon(Icons.close),
            onPressed: onClose,
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, required this.color});

  final String title;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Text(
        title,
        style: theme.textTheme.labelLarge?.copyWith(
          color: color,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.4,
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final List<Widget> separated = <Widget>[];
    for (int i = 0; i < children.length; i++) {
      if (children[i] is _CanvasStatusLine) {
        separated.add(children[i]);
        continue;
      }
      if (separated.isNotEmpty) {
        // Разделитель — только между содержательными строками: строка статуса
        // Canvas стоит под своим переключателем и не должна отделяться чертой.
        separated.add(
          Divider(
            height: 1,
            indent: 16,
            endIndent: 16,
            color: scheme.outlineVariant.withValues(alpha: 0.5),
          ),
        );
      }
      separated.add(children[i]);
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _SectionTitle(title: title, color: scheme.primary),
          DecoratedBox(
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: separated,
            ),
          ),
        ],
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 10, 6),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(title, style: theme.textTheme.bodyMedium),
                if (subtitle != null)
                  Text(
                    subtitle!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _TapRow extends StatelessWidget {
  const _TapRow({
    required this.title,
    required this.value,
    required this.onTap,
  });

  final String title;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
        child: Row(
          children: <Widget>[
            Expanded(child: Text(title, style: theme.textTheme.bodyMedium)),
            Flexible(
              child: Text(
                value,
                textAlign: TextAlign.end,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              Icons.chevron_right,
              size: 20,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.title,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.valueText,
    required this.onChanged,
  });

  final String title;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final String valueText;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(child: Text(title, style: theme.textTheme.bodyMedium)),
              Text(
                valueText,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

class _ChoiceSegment<T> extends StatelessWidget {
  const _ChoiceSegment({
    required this.values,
    required this.selected,
    required this.label,
    required this.onSelected,
  });

  final List<T> values;
  final T selected;
  final String Function(T value) label;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: SizedBox(
        width: double.infinity,
        child: SegmentedButton<T>(
          showSelectedIcon: false,
          segments: <ButtonSegment<T>>[
            for (final T value in values)
              ButtonSegment<T>(value: value, label: Text(label(value))),
          ],
          selected: <T>{selected},
          onSelectionChanged: (Set<T> selection) {
            if (selection.isNotEmpty) onSelected(selection.first);
          },
          style: ButtonStyle(
            visualDensity: VisualDensity.compact,
            textStyle: WidgetStatePropertyAll<TextStyle?>(
              Theme.of(context).textTheme.labelMedium,
            ),
          ),
        ),
      ),
    );
  }
}

/// Строка состояния Canvas под его переключателем.
///
/// Запрос не блокирует панель: пока сервис думает, видно «Проверяем…», а
/// ответ заменяет строку. Тот же кэш, что у показа, поэтому лишнего запроса
/// для включённого Canvas нет.
class _CanvasStatusLine extends ConsumerWidget {
  const _CanvasStatusLine({required this.track});

  final Track? track;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final Track? current = track;

    final (String text, Color color) = current == null
        ? ('Нет играющего трека', scheme.onSurfaceVariant)
        : _status(
            ref.watch(
              canvasStatusProvider(
                CanvasRequest(
                  videoId: current.id,
                  title: current.title,
                  artist: current.artistLine,
                ),
              ),
            ),
            scheme,
          );

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: Row(
        children: <Widget>[
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodySmall?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }

  static (String, Color) _status(
    AsyncValue<CanvasStatus> status,
    ColorScheme scheme,
  ) {
    return status.when(
      data: (CanvasStatus value) => switch (value) {
        CanvasStatus.found => ('Клип для этого трека есть', scheme.primary),
        CanvasStatus.missing => (
          'Клипа для этого трека нет',
          scheme.onSurfaceVariant,
        ),
        CanvasStatus.unavailable => (
          'Сервис канвасов недоступен',
          scheme.error,
        ),
      },
      loading: () => ('Проверяем сервис…', scheme.onSurfaceVariant),
      error: (Object error, StackTrace stack) =>
          ('Сервис канвасов недоступен', scheme.error),
    );
  }
}
