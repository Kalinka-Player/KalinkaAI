import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data_model/data_model.dart';
import '../../providers/app_state_provider.dart';
import '../../providers/kalinka_player_api_provider.dart';
import '../../providers/selection_state_provider.dart';
import '../../providers/toast_provider.dart';
import '../../providers/url_resolver.dart';
import '../../theme/app_theme.dart';
import '../../utils/playback_utils.dart';
import '../favorite_toggle.dart';
import '../keyboard/remote_long_press.dart';
import '../modifier_click.dart';
import '../source_badge.dart';
import '../swipe_to_act_row.dart';
import '../tap_highlight.dart';
import '../track_format_badge.dart';
import '../track_tile_layout.dart';
import 'item_menu.dart';
import 'long_press_ring_painter.dart';
import 'row_columns.dart';
import 'row_enqueue_button.dart';
import 'row_favorite_button.dart';
import 'selection_mark.dart';
import 'track_row_support.dart';

/// Track row for search results.
/// ~60px height, 44x44 thumbnail, title/artist/duration.
/// Tap row = play now (replaces queue). With [queueContextIds] the list the
/// row belongs to becomes the queue, playhead on the tapped track.
/// Swipe right = add to queue / play next; a wide row also has a + for the
/// former. Long-press row, or Ctrl/⌘-click it, = enter multi-select.
/// A heart after the time marks the track a favourite, where its source
/// keeps them, and a ⋮ at the end opens the track's menu.
class SearchTrackRow extends ConsumerStatefulWidget {
  final BrowseItem item;

  /// The sibling track ids of the list this row was tapped from (e.g. its
  /// search section). Null → tapping plays just this track.
  final List<String>? queueContextIds;

  /// Reads the tracks listed above this one, for a list taken here without
  /// loading them: they and those of [queueContextIds] from this one on then
  /// become the queue.
  final Future<List<String>> Function()? queueBefore;

  /// Whether the second line leads with "Track" and the source badge. Off
  /// under a heading that already says both.
  final bool labelled;

  /// Album pages replace the repeated cover with a position, and only name
  /// the performer when it differs from the album's artist.
  final int? albumTrackNumber;
  final String? albumArtist;
  final bool compact;

  /// Folder pages show a position before the cover, and keep the rest of the
  /// row.
  final int? folderTrackNumber;

  /// The album, playlist or collection this row is a place in, and which
  /// place. Tapping then queues the whole container, which the server
  /// expands in order, and plays from this place — the same whether the row
  /// was on the first page loaded or a later one, and whichever of two
  /// identical tracks it is.
  final String? containerId;
  final int? containerIndex;

  /// How many tracks the container lists, where known. Fewer queued means
  /// the server left some out, and this one's place is looked up instead.
  final int? containerSize;

  /// Fits three digits of the 14px mono numeral; longer numbers scale down.
  static const double folderNumberWidth = 28;

  const SearchTrackRow({
    super.key,
    required this.item,
    this.queueContextIds,
    this.queueBefore,
    this.labelled = true,
    this.albumTrackNumber,
    this.albumArtist,
    this.compact = false,
    this.folderTrackNumber,
    this.containerId,
    this.containerIndex,
    this.containerSize,
  });

  @override
  ConsumerState<SearchTrackRow> createState() => _SearchTrackRowState();
}

class _SearchTrackRowState extends ConsumerState<SearchTrackRow>
    with SingleTickerProviderStateMixin, LongPressRingMixin, FavoriteMarking {
  late final AnimationController _flashController;
  late final Animation<Color?> _flashColorAnim;
  bool _tappedToPlay = false;
  bool _hasKeyboardFocus = false;

  @override
  void initState() {
    super.initState();
    _flashController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 450),
    );
    _flashColorAnim = TweenSequence<Color?>([
      TweenSequenceItem(
        tween: ColorTween(
          begin: Colors.transparent,
          end: KalinkaColors.accent.withValues(alpha: 0.15),
        ).chain(CurveTween(curve: Curves.easeIn)),
        weight: 1,
      ),
      TweenSequenceItem(
        tween: ColorTween(
          begin: KalinkaColors.accent.withValues(alpha: 0.15),
          end: KalinkaColors.accentSubtle,
        ).chain(CurveTween(curve: Curves.easeOut)),
        weight: 2,
      ),
    ]).animate(_flashController);
  }

  @override
  void dispose() {
    _flashController.dispose();
    super.dispose();
  }

  Future<void> _playTrack() async {
    // Start flash animation immediately on tap, before the async API call.
    final reduceMotion = MediaQuery.of(context).disableAnimations;
    setState(() => _tappedToPlay = true);
    if (!reduceMotion) _flashController.forward(from: 0.0);

    final api = ref.read(kalinkaProxyProvider);
    var ctx = widget.queueContextIds ?? const <String>[];
    var ctxIndex = ctx.indexOf(widget.item.id);
    final before = ctxIndex < 0 ? null : widget.queueBefore;
    final container = widget.containerId;
    final place = widget.containerIndex;
    final inContainer = container != null && place != null;
    final useContext =
        inContainer || before != null || (ctx.length > 1 && ctxIndex >= 0);
    final toast = ref.read(toastProvider.notifier);
    if (useContext) toast.beginQueueActivity('Starting playback…');
    try {
      if (inContainer) {
        final added = await api.replace([container]);
        await api.play(await _containerIndex(api, place, added.count));
        final n = added.count ?? 0;
        toast.endQueueActivity('Playing $n ${n == 1 ? 'track' : 'tracks'}');
      } else if (useContext) {
        if (before != null) {
          final above = await before();
          ctx = [...above, ...ctx.skip(ctxIndex)];
          ctxIndex = above.length;
        }
        final added = await api.replace(ctx);
        await api.play(await _queuedIndex(api, ctx, ctxIndex, added.count));
        final n = added.count ?? ctx.length;
        toast.endQueueActivity('Playing $n ${n == 1 ? 'track' : 'tracks'}');
      } else {
        await api.replace([widget.item.id]);
        // Explicit index 0 avoids a backend race where a stale FINISHED event
        // from the just-cleared stream advances current_track_id before play().
        await api.play(0);
      }
    } catch (e) {
      // API failed — revert optimistic flash.
      if (mounted) {
        _flashController.reset();
        setState(() => _tappedToPlay = false);
      }
      if (useContext) {
        toast.endQueueActivity('Failed to play: $e', isError: true);
      } else {
        showSafeToast('Failed to play: $e', isError: true);
      }
    }
  }

  // The server leaves out tracks it can't resolve, which moves this row's
  // place up; if the tapped one went, play the nearest kept one.
  Future<int> _containerIndex(
    KalinkaPlayerProxy api,
    int place,
    int? kept,
  ) async {
    final size = widget.containerSize;
    if (kept != null && size != null && kept >= size) return place;
    final queued = (await api.listTracks(limit: place + 1)).items;
    if (place < queued.length && queued[place].id == widget.item.id) {
      return place;
    }
    final at = queued.lastIndexWhere((t) => t.id == widget.item.id);
    if (at >= 0) return at;
    return queued.isEmpty
        ? 0
        : (place < queued.length ? place : queued.length - 1);
  }

  // The server leaves out tracks it can't resolve. If the tapped one went,
  // play the nearest kept track, after it if there is one.
  static Future<int> _queuedIndex(
    KalinkaPlayerProxy api,
    List<String> ctx,
    int ctxIndex,
    int? kept,
  ) async {
    if (kept == null || kept >= ctx.length) return ctxIndex;
    // Dropped tracks only move it up, so it is within the first ctxIndex + 1.
    final queued = (await api.listTracks(limit: ctxIndex + 1)).items;
    var at = 0;
    for (var i = 0; i < ctx.length && at < queued.length; i++) {
      if (ctx[i] != queued[at].id) continue;
      if (i >= ctxIndex) return at;
      at++;
    }
    return at > 0 ? at - 1 : 0;
  }

  @override
  Widget build(BuildContext context) {
    // Scoped watches so unrelated selection changes don't rebuild the row.
    final isSelected = ref.watch(
      selectionStateProvider.select(
        (s) => s.selectedIds.contains(widget.item.id),
      ),
    );
    final selectionMode = ref.watch(
      selectionStateProvider.select((s) => s.isActive),
    );
    final favorite = RowColumnsListing.favoritesOf(context)
        ? watchFavorite(widget.item.id)
        : null;

    final track = widget.item.track;
    final title = track?.title ?? widget.item.name ?? 'Unknown';
    final performer = track?.performer?.name.trim() ?? '';
    final albumPerformer = track?.album?.artist?.name.trim() ?? '';
    final knownArtist =
        performer.isEmpty || performer.toLowerCase() == 'unknown'
        ? albumPerformer
        : performer;
    final artist = knownArtist.isEmpty || knownArtist.toLowerCase() == 'unknown'
        ? 'Unknown artist'
        : knownArtist;
    final catalogTracks = RowColumnsListing.hideTrackTypeOf(context);
    final showKind = widget.labelled && !catalogTracks;
    final album = track?.album?.title ?? '';
    final inAlbum = widget.albumTrackNumber != null;
    final number = widget.albumTrackNumber ?? widget.folderTrackNumber;
    final albumArtist = widget.albumArtist?.trim().toLowerCase() ?? '';
    final subtitle = inAlbum
        ? (artist.trim().toLowerCase() == albumArtist ? '' : artist)
        : catalogTracks
        ? artist
        : [artist, album].where((s) => s.isNotEmpty).join(' \u00B7 ');
    // Where the row is wide enough, the album, then the artist, then the
    // source take columns of their own, leaving the line under the title.
    final columnsAllowed = !inAlbum;
    final duration = formatTrackDuration(
      track?.duration != null ? track!.duration * 1000 : null,
    );

    final urlResolver = ref.read(urlResolverProvider);
    final imageUrl = widget.item.image?.small;
    final resolvedImageUrl = imageUrl != null
        ? urlResolver.abs(imageUrl)
        : null;

    // Only rebuild on currentTrack ID changes — not on every position tick.
    // PlaybackState.position updates frequently while playing; watching the
    // whole state would re-`build()` every visible track row each tick.
    final currentTrackId = ref.watch(
      playerStateProvider.select((s) => s.currentTrack?.id),
    );
    final isCurrentTrack =
        widget.item.id.isNotEmpty && currentTrackId == widget.item.id;
    // Clear optimistic flash once server confirms this track is current,
    // or instantly revert if a different track became current.
    ref.listen(playerStateProvider.select((s) => s.currentTrack?.id), (
      prev,
      next,
    ) {
      if (!mounted) return;
      if (next == widget.item.id && _tappedToPlay) {
        setState(() => _tappedToPlay = false);
      } else if (_tappedToPlay && next != null && next != widget.item.id) {
        // A different track was chosen — clear our flash instantly.
        _flashController.reset();
        setState(() => _tappedToPlay = false);
      }
    });

    // Now-playing row decoration
    final showNowPlaying = !selectionMode && (_tappedToPlay || isCurrentTrack);
    // Bars follow the confirmed current track, not the optimistic flash.
    final showBars = !selectionMode && isCurrentTrack;
    final Color baseRowBg;
    if (selectionMode && isSelected) {
      baseRowBg = KalinkaColors.accent.withValues(alpha: 0.07);
    } else if (showNowPlaying) {
      baseRowBg = KalinkaColors.accentSubtle;
    } else {
      baseRowBg = Colors.transparent;
    }

    // Left-edge indicator bar drawn as an overlay so it doesn't push content
    // right the way a Border would.
    final Color? barColor = (selectionMode && isSelected)
        ? KalinkaColors.accent
        : (showNowPlaying ? KalinkaColors.accentBorder : null);

    // Built only for the rows that show a number.
    Widget numeral() => ExcludeSemantics(
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            '$number',
            style: KalinkaFonts.mono(
              fontSize: 14,
              color: KalinkaColors.textSecondary,
            ),
          ),
        ),
      ),
    );

    Widget tileFor(RowColumns measured) {
      final columns = columnsAllowed ? measured : RowColumns.none;
      final ends = TrackRowTrailing(duration: duration, current: showBars);
      final enqueue = widget.item.canAdd;
      // After the time come the heart, where the listing keeps room for
      // one, on a wide row the +, and the ⋮. Where one is hidden its room
      // stays, so times keep in line under TIME; while tracks are picked all
      // of them go, room and all. In a column slot the time and bars give way
      // to them rather than overflow.
      Widget withControls(Widget ends, {required bool bounded}) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (bounded)
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: ends,
              ),
            )
          else
            ends,
          SizedBox(
            width: measured.afterTime(selecting: selectionMode),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (!selectionMode) ...[
                  if (measured.favorites)
                    if (favorite != null)
                      RowFavoriteButton(
                        mark: favorite,
                        size: measured.favoriteSize,
                      )
                    else
                      SizedBox.square(dimension: measured.favoriteSize),
                  if (measured.favorites && measured.wide)
                    const SizedBox(width: RowColumns.favoriteGap),
                  if (measured.wide)
                    if (enqueue)
                      RowEnqueueButton(item: widget.item)
                    else
                      const SizedBox(width: RowEnqueueButton.size),
                  ItemMenuButton(
                    item: widget.item,
                    onPlay: _playTrack,
                    onAlbumPage: inAlbum,
                    inFolder: widget.folderTrackNumber != null,
                  ),
                ],
              ],
            ),
          ),
        ],
      );
      // A narrow row's heart is a whole touch target, taller than the cover:
      // the row's padding gives up the difference, so its height stays.
      final vertical =
          (widget.compact && inAlbum ? 4.0 : kTrackTileVerticalPadding) -
          (measured.favorites && !selectionMode
              ? (measured.favoriteSize - kTrackTileArtworkSize) / 2
              : 0.0);
      return TrackTileLayout(
        // Match the album/artist rows' 3px artwork inset — the default
        // TrackTileLayout left padding (12) pushed track artwork out of line.
        // Nothing on the right: the ⋮ ends where theirs does.
        padding: EdgeInsets.fromLTRB(3, vertical, 0, vertical),
        leadingStartSpacing: 0,
        leading: Stack(
          children: [
            if (inAlbum)
              // The mark takes the number's place while tracks are picked.
              selectionMode ? const SizedBox.shrink() : numeral()
            else
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: resolvedImageUrl != null
                    ? Image.network(
                        resolvedImageUrl,
                        width: 44,
                        height: 44,
                        cacheWidth: 132,
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                        filterQuality: FilterQuality.low,
                        errorBuilder: (_, _, _) =>
                            ArtStandIn(item: widget.item, size: 44),
                      )
                    : ArtStandIn(item: widget.item, size: 44),
              ),
            if (longPressing && longPressProgress > 0)
              Positioned.fill(
                child: CustomPaint(
                  painter: LongPressRingPainter(
                    progress: longPressProgress,
                    color: KalinkaColors.accent,
                  ),
                ),
              ),
            if (selectionMode)
              SelectionMark(selected: isSelected, radius: 6, size: 20),
          ],
        ),
        content: Builder(
          builder: (context) {
            final line = !columns.any
                ? subtitle
                : columns.artist
                ? ''
                : artist;
            final badge =
                widget.labelled &&
                !columns.source &&
                sourceBadgeVisible(ref, widget.item.id);
            // The format's grade follows the title on its line, which the
            // title gives way to; the line under it stays the source's and
            // the artist's.
            final formats = RowColumnsListing.formatsOf(context);
            final mark = formats && measured.format
                ? trackFormatMark(track)
                : null;
            final name = Text(
              title,
              style: KalinkaTextStyles.trackRowTitle.copyWith(
                fontSize: inAlbum ? 16 : null,
                color: selectionMode && isSelected
                    ? KalinkaColors.accentTint
                    : null,
              ),
              maxLines: inAlbum ? 2 : 1,
              overflow: TextOverflow.ellipsis,
            );
            final details = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                ...matchBadge(widget.item),
                if (mark == null)
                  name
                else
                  Row(
                    children: [
                      Flexible(child: name),
                      const SizedBox(width: TrackFormatBadge.gap),
                      TrackFormatBadge(mark: mark),
                    ],
                  ),
                if (line.isNotEmpty ||
                    !inAlbum && (showKind || !columns.any)) ...[
                  const SizedBox(height: 2),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      if (badge) ...[
                        SourceBadge(
                          entityId: widget.item.id,
                          size: SourceBadgeSize.standard,
                        ),
                        const SizedBox(width: 6),
                      ],
                      Expanded(
                        child: showKind
                            ? Text.rich(
                                entityTypeSubtitle('Track', line),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              )
                            : Text(
                                line,
                                style: KalinkaTextStyles.trackRowSubtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                      ),
                    ],
                  ),
                ],
              ],
            );
            if (!columns.any) return details;
            return Row(
              children: [
                Expanded(child: details),
                RowColumnCells(
                  columns: columns,
                  detail: album,
                  artist: artist,
                  sourceOf: widget.item.id,
                  format: formats ? trackFormatLabel(track) : null,
                  formatSpoken: trackFormatSpoken(track),
                ),
              ],
            );
          },
        ),
        // Right of the columns the duration keeps the slot the other rows'
        // controls take, past the layout's spacing.
        trailing: columns.any
            ? RowTrailing(
                columns: columns,
                inset: 8,
                child: withControls(ends, bounded: true),
              )
            : withControls(ends, bounded: false),
      );
    }

    // Folder rows keep their cover, so the number gets a column before it.
    final tileChild = RowColumnsScope(
      builder: (context, measured) {
        final tile = tileFor(measured);
        if (widget.folderTrackNumber == null) return tile;
        return Row(
          children: [
            SizedBox(width: SearchTrackRow.folderNumberWidth, child: numeral()),
            Expanded(child: tile),
          ],
        );
      },
    );
    void activate() {
      if (selectionMode) {
        ref.read(selectionStateProvider.notifier).toggle(widget.item.id);
      } else {
        _playTrack();
      }
    }

    final row = SwipeToActRow(
      enabled: !selectionMode,
      onAddToQueue: () => addTrackToQueue(widget.item),
      onPlayNext: () => playTrackNext(widget.item),
      child: ModifierClick(
        onModifiedClick: selectionMode
            ? null
            : () => ref
                  .read(selectionStateProvider.notifier)
                  .enterSelectionMode(widget.item.id),
        child: GestureDetector(
          onTap: activate,
          onLongPressStart: selectionMode
              ? null
              : (_) => startLongPressRing(
                  () => ref
                      .read(selectionStateProvider.notifier)
                      .enterSelectionMode(widget.item.id),
                ),
          onLongPressEnd: selectionMode ? null : (_) => cancelLongPressRing(),
          onLongPressCancel: selectionMode ? null : cancelLongPressRing,
          child: TrackFormatBadgeReach(
            // While rows are being picked, a tap on the badge picks its row.
            enabled: !selectionMode,
            child: Stack(
              children: [
                // The flash animation only repaints the background — `tileChild`
                // is captured outside the AnimatedBuilder so its image, badges,
                // and text don't rebuild on every animation tick.
                AnimatedBuilder(
                  animation: _flashController,
                  builder: (context, child) {
                    final Color rowBg =
                        (showNowPlaying && _flashController.isAnimating)
                        ? (_flashColorAnim.value ?? baseRowBg)
                        : baseRowBg;
                    return AnimatedContainer(
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 180),
                      decoration: BoxDecoration(color: rowBg),
                      child: child,
                    );
                  },
                  child: tileChild,
                ),
                if (barColor != null)
                  Positioned(
                    left: 0,
                    top: 0,
                    bottom: 0,
                    child: IgnorePointer(
                      child: Container(width: 2, color: barColor),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    // Wrap the focus target so keyboard focus highlights the whole row.
    final highlighted = HoverHighlight(
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onFocusChange: (focused) {
          _hasKeyboardFocus = focused;
          if (!focused) return;
          // A trailing action can be shorter than the row. Reveal the whole
          // track after native traversal reveals that action, respecting the
          // pinned toolbar's obstruction as well as the mini-player.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || !_hasKeyboardFocus) return;
            Scrollable.ensureVisible(
              context,
              alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
            );
            Scrollable.ensureVisible(
              context,
              alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
            );
          });
        },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              activate();
              return null;
            },
          ),
        },
        child: Semantics(
          button: true,
          selected: selectionMode ? isSelected : null,
          label: number == null ? title : 'Track $number',
          customSemanticsActions: selectionMode
              ? null
              : {
                  CustomSemanticsAction(label: 'Add to queue'): () =>
                      addTrackToQueue(widget.item),
                  CustomSemanticsAction(label: 'Play next'): () =>
                      playTrackNext(widget.item),
                  if (favorite case FavoriteMark(:final label, :final toggle?))
                    CustomSemanticsAction(label: label): toggle,
                },
          child: row,
        ),
      ),
    );
    return RemoteLongPress(
      onLongPress: selectionMode
          ? null
          : () => ref
                .read(selectionStateProvider.notifier)
                .enterSelectionMode(widget.item.id),
      onHoldChanged: remoteHoldRing,
      child: highlighted,
    );
  }
}
