import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme/layout.dart';
import '../data/models/models.dart';
import '../features/common/navigation.dart';
import '../state/catalog_providers.dart';
import '../state/player_controller.dart';
import 'artwork.dart';
import 'media_card.dart';
import 'section_carousel.dart';
import 'track_tile.dart';

/// Запускает элемент карусели — нажатие на обложку.
///
/// Трек играет сразу; альбом, плейлист и исполнитель — целиком, для чего их
/// треки подтягиваются по сети. Открытие страницы — это [openBrowseItem],
/// его вызывает нажатие на подпись под обложкой.
Future<void> playBrowseItem(
  BuildContext context,
  WidgetRef ref,
  BrowseItem item, {
  List<Track>? playContext,
}) async {
  final PlayerController controller = ref.read(
    playerControllerProvider.notifier,
  );

  switch (item) {
    case TrackItem(:final Track track):
      controller.playTrack(track, context: playContext);

    case AlbumItem(:final Album album):
      final Album full = await ref.read(albumProvider(album.id).future);
      if (full.tracks.isNotEmpty) controller.playQueue(full.tracks);

    case PlaylistItem(:final Playlist playlist):
      // Видеоклипы YouTube Music приходят как `musicTwoRowItemRenderer`
      // со ссылкой `watchEndpoint`. Разбор пока относит их к плейлистам и
      // теряет videoId — получается плейлист с пустым id, поэтому достаём
      // идентификатор из адреса обложки и играем как трек.
      final String? videoId = playlist.id.isEmpty
          ? videoIdFromThumbnails(playlist.thumbnails)
          : null;
      if (videoId != null) {
        controller.playTrack(
          Track(
            id: videoId,
            title: playlist.title,
            thumbnails: playlist.thumbnails,
          ),
        );
      } else if (playlist.id.isNotEmpty) {
        final Playlist full = await ref.read(
          playlistProvider(playlist.id).future,
        );
        if (full.tracks.isNotEmpty) controller.playQueue(full.tracks);
      }

    case ArtistItem(:final Artist artist):
      final Artist full = await ref.read(artistProvider(artist.id).future);
      // У исполнителя играем верхние треки — как кнопка на его странице.
      if (full.topTracks.isNotEmpty) controller.playQueue(full.topTracks);
  }
}

/// Открывает страницу элемента — нажатие на подпись под обложкой.
Future<void> openBrowseItem(
  BuildContext context,
  WidgetRef ref,
  BrowseItem item,
) async {
  switch (item) {
    case TrackItem(:final Track track):
      await _openTrackAlbum(context, ref, track);
    case AlbumItem(:final Album album):
      AppRoutes.album(context, album.id);
    case ArtistItem(:final Artist artist):
      AppRoutes.artist(context, artist.id);
    case PlaylistItem(:final Playlist playlist):
      // Пустой id при живом videoId — это видеоклип, страницы у него нет.
      if (playlist.id.isNotEmpty &&
          videoIdFromThumbnails(playlist.thumbnails) == null) {
        AppRoutes.playlist(context, playlist.id);
      }
  }
}

/// Нажатие на название трека в карточке ведёт на страницу его альбома.
///
/// В карточках главной и поиска альбома у трека нет: подпись там —
/// исполнители. Поэтому альбом разрешаем по сети через [trackAlbumProvider]
/// (он кэширует ответ по `videoId`, так что повторный клик уже без сети).
/// Запускаем трек только если альбома нет вовсе — так ведут себя клипы и
/// редкие записи, у которых страницы альбома не существует.
Future<void> _openTrackAlbum(
  BuildContext context,
  WidgetRef ref,
  Track track,
) async {
  // Настоящий альбом, уже известный из разбора (например, со страницы
  // альбома) — открываем сразу, без сети.
  final AlbumRef? known = track.album;
  if (known != null && known.isNavigable) {
    AppRoutes.album(context, known.id!);
    return;
  }

  // Контроллер читаем до ожидания: после `await` ref может быть уже мёртв.
  final PlayerController controller = ref.read(
    playerControllerProvider.notifier,
  );
  try {
    final AlbumRef? album = await ref.read(trackAlbumProvider(track.id).future);
    if (!context.mounted) return;
    if (album != null && album.isNavigable) {
      AppRoutes.album(context, album.id!);
      return;
    }
  } on Object {
    // Сеть подвела — не оставляем пользователя без реакции.
  }
  controller.playTrack(track);
}

/// Все треки внутри одной секции — контекст воспроизведения.
List<Track> tracksOf(BrowseSection section) => section.items
    .whereType<TrackItem>()
    .map((TrackItem item) => item.track)
    .toList();

/// Список секций главной и подобных страниц.
///
/// Форма взята у ArchiveTune: секция-карусель — единый компонент
/// [SectionCarousel] с одинаковыми карточками, снапом и стрелками. Секции из
/// одних треков по умолчанию показываются обычным списком: так они читаются и
/// не «дёргаются» (поиск рассчитывает именно на это). Главная и обзор
/// включают [tracksAsCarousel], чтобы лента целиком состояла из каруселей.
class SectionListView extends ConsumerWidget {
  const SectionListView({
    super.key,
    required this.sections,
    this.padding = const EdgeInsets.only(bottom: 24),
    this.header,
    this.footer,
    this.emptyPlaceholder,
    this.trackPreviewLimit = 5,
    this.itemWrapper,
    this.tracksAsCarousel = false,
  });

  final List<BrowseSection> sections;
  final EdgeInsets padding;
  final Widget? header;

  /// Нижний элемент списка — например, индикатор догрузки. В оригинале
  /// (`HomeScreen.kt:637-653`) он добавлен последним элементом ленты с
  /// отступом 32, а не плавает поверх содержимого.
  final Widget? footer;
  final Widget? emptyPlaceholder;

  /// Сколько треков показывать в секции до кнопки «Все».
  final int trackPreviewLimit;

  /// Обёртка каждой секции — например, каскадное появление по индексу.
  /// Индекс — порядковый номер секции в ленте (с нуля). `null` — секции
  /// строятся как раньше.
  final Widget Function(int index, Widget child)? itemWrapper;

  /// Показывать даже чисто трековые секции каруселью карточек.
  ///
  /// Главная и обзор — да: у ArchiveTune 16 лента состоит из полок. Поиск —
  /// нет: там треки удобнее списком.
  final bool tracksAsCarousel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Пустые секции не рисуем вовсе: заголовок без содержимого — та самая
    // «пустота», которую не должен показывать экран.
    final List<BrowseSection> visible = sections
        .where((BrowseSection section) => section.items.isNotEmpty)
        .toList(growable: false);
    if (visible.isEmpty) {
      return emptyPlaceholder ?? const SizedBox.shrink();
    }

    // Плоский список без подписей (результаты поиска) показываем без «шапок»,
    // чтобы не плодить лишние заголовки.
    final bool flat = visible.length == 1 && visible.first.title.isEmpty;

    return ContentWidth(
      child: ListView.builder(
        // Отступ снизу под плавающий островок: содержимое по-прежнему уходит
        // под него, но последние строки можно доскроллить выше.
        padding: padding.copyWith(
          bottom: padding.bottom + AppLayout.floatingDockClearance,
        ),
        itemCount:
            visible.length +
            (header != null ? 1 : 0) +
            (footer != null ? 1 : 0),
        itemBuilder: (BuildContext context, int index) {
          if (header != null) {
            if (index == 0) return header!;
            index -= 1;
          }
          // Нижний элемент идёт после всех секций.
          if (footer != null && index == visible.length) return footer!;

          final BrowseSection section = visible[index];
          final Widget item = flat
              ? _TrackRows(section: section, showTitle: false)
              : _Section(
                  section: section,
                  trackPreviewLimit: trackPreviewLimit,
                  tracksAsCarousel: tracksAsCarousel,
                );
          // Индекс — номер секции: шапка и подвал в каскад не входят.
          return itemWrapper?.call(index, item) ?? item;
        },
      ),
    );
  }
}

/// Одна секция: карусель карточек или список треков.
class _Section extends ConsumerWidget {
  const _Section({
    required this.section,
    required this.trackPreviewLimit,
    required this.tracksAsCarousel,
  });

  final BrowseSection section;
  final int trackPreviewLimit;
  final bool tracksAsCarousel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<Track> tracks = tracksOf(section);
    final bool isTrackSection =
        tracks.isNotEmpty && tracks.length == section.items.length;

    if (!isTrackSection || tracksAsCarousel) {
      return SectionCarousel(
        section: section,
        onItemTap: (BrowseItem item) => openBrowseItem(context, ref, item),
        onItemPlay: (BrowseItem item) =>
            playBrowseItem(context, ref, item, playContext: tracks),
        // «Слушать все» имеет смысл только у секции из треков: у альбомов и
        // плейлистов очередь пришлось бы собирать сетью, а кнопки для этого
        // в источнике нет.
        onPlayAll: isTrackSection && tracks.length > 1
            ? () => ref
                  .read(playerControllerProvider.notifier)
                  .playQueue(tracks, shuffle: true)
            : null,
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: AppLayout.feedSectionGap),
      child: _TrackRows(section: section, limit: trackPreviewLimit),
    );
  }
}

/// Секция треков обычным списком.
class _TrackRows extends ConsumerWidget {
  const _TrackRows({required this.section, this.limit, this.showTitle = true});

  final BrowseSection section;
  final int? limit;
  final bool showTitle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<Track> tracks = tracksOf(section);
    if (tracks.isEmpty) return const SizedBox.shrink();

    final int shown = limit == null
        ? tracks.length
        : tracks.length.clamp(0, limit!);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (showTitle && section.title.isNotEmpty)
          SectionHeader(
            title: section.title,
            label: section.subtitle,
            actions: tracks.length > shown
                ? <Widget>[
                    SectionPlayButton(
                      onPressed: () => ref
                          .read(playerControllerProvider.notifier)
                          .playQueue(tracks, shuffle: true),
                    ),
                  ]
                : const <Widget>[],
          ),
        for (int i = 0; i < shown; i++)
          TrackTile(
            track: tracks[i],
            onTap: () => ref
                .read(playerControllerProvider.notifier)
                .playTrack(tracks[i], context: tracks),
          ),
      ],
    );
  }
}

/// Список треков одной страницы (альбом, плейлист, лайки).
class TrackListView extends ConsumerWidget {
  const TrackListView({
    super.key,
    required this.tracks,
    this.padding = const EdgeInsets.only(bottom: 24),
    this.header,
    this.playContext,
    this.showNumbers = false,
  });

  final List<Track> tracks;
  final EdgeInsets padding;
  final Widget? header;
  final List<Track>? playContext;
  final bool showNumbers;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Следим только за тем, что влияет на вид строки. Позиция
    // воспроизведения меняется несколько раз в секунду — если смотреть и на
    // неё, весь список перестраивался бы на каждом тике.
    final (String? currentId, bool isPlaying) = ref.watch(
      playerControllerProvider.select(
        (PlayerUiState s) => (s.current?.id, s.isPlaying),
      ),
    );
    final List<Track> queue = playContext ?? tracks;

    return ContentWidth(
      child: ListView.builder(
        // Отступ снизу под плавающий островок.
        padding: padding.copyWith(
          bottom: padding.bottom + AppLayout.floatingDockClearance,
        ),
        itemCount: tracks.length + (header != null ? 1 : 0),
        itemBuilder: (BuildContext context, int index) {
          if (header != null) {
            if (index == 0) return header!;
            index -= 1;
          }

          final Track track = tracks[index];
          final bool isCurrent = currentId == track.id;

          return TrackTile(
            track: track,
            leadingNumber: showNumbers ? index + 1 : null,
            isCurrent: isCurrent,
            isPlaying: isCurrent && isPlaying,
            onTap: () => ref
                .read(playerControllerProvider.notifier)
                .playTrack(track, context: queue),
          );
        },
      ),
    );
  }
}

/// Шапка страницы альбома, плейлиста или исполнителя.
class PageHeader extends StatelessWidget {
  const PageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.description,
    this.imageUrl,
    this.circular = false,
    this.actions = const <Widget>[],
    this.fallbackIcon,
  });

  final String title;
  final String? subtitle;
  final String? description;
  final String? imageUrl;
  final bool circular;
  final List<Widget> actions;
  final IconData? fallbackIcon;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final double width = context.layoutWidth;
    final bool wide = AppLayout.isExpanded(width);
    const double size = AppLayout.headerArtwork;

    final Widget artwork = Artwork(
      url: imageUrl,
      size: size,
      icon: fallbackIcon,
      radius: BorderRadius.circular(circular ? size / 2 : AppLayout.radiusL),
    );

    final Widget info = Column(
      crossAxisAlignment: wide
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          title,
          textAlign: wide ? TextAlign.start : TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: text.displaySmall?.copyWith(
            fontWeight: FontWeight.w800,
            letterSpacing: -1,
          ),
        ),
        if (subtitle != null && subtitle!.isNotEmpty) ...<Widget>[
          const SizedBox(height: 6),
          Text(
            subtitle!,
            textAlign: wide ? TextAlign.start : TextAlign.center,
            style: text.titleMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
        if (description != null && description!.trim().isNotEmpty) ...<Widget>[
          const SizedBox(height: 10),
          Text(
            description!.trim(),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            textAlign: wide ? TextAlign.start : TextAlign.center,
            style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
        if (actions.isNotEmpty) ...<Widget>[
          const SizedBox(height: 18),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: wide ? WrapAlignment.start : WrapAlignment.center,
            children: actions,
          ),
        ],
      ],
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppLayout.gutter,
        8,
        AppLayout.gutter,
        8,
      ),
      child: wide
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                artwork,
                const SizedBox(width: 24),
                Expanded(child: info),
              ],
            )
          : Column(
              children: <Widget>[artwork, const SizedBox(height: 18), info],
            ),
    );
  }
}
