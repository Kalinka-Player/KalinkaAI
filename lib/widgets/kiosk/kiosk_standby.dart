import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data_model/data_model.dart';
import '../../data_model/kalinka_ws_api.dart';
import '../../providers/app_state_provider.dart';
import '../../providers/connection_settings_provider.dart';
import '../../providers/connection_state_provider.dart';
import '../../providers/display_settings_provider.dart';
import '../../providers/kalinka_player_api_provider.dart';
import '../../providers/kalinka_ws_api_provider.dart';
import '../../providers/kiosk_standby_provider.dart';
import '../../providers/playback_failure_provider.dart';
import '../../providers/toast_provider.dart';
import '../../providers/url_resolver.dart';
import '../../theme/app_theme.dart';
import '../kalinka_button.dart';
import '../procedural_album_art.dart';
import '../tap_highlight.dart';
import 'kiosk_clock.dart';

int _cacheWidth(double pixels) => math.max(1, (pixels / 64).ceil()) * 64;

/// Share one download and decode between the next cover and its backdrop.
/// Size for the 156dp cover on a 600dp panel, including the display zoom.
int kioskPreviewWidth(BuildContext context) {
  final pixels =
      MediaQuery.sizeOf(context).shortestSide *
      MediaQuery.devicePixelRatioOf(context);
  return _cacheWidth(pixels * 156 / 600);
}

/// The stopped display. Only the visible page of albums builds images.
class KioskStandby extends ConsumerStatefulWidget {
  const KioskStandby({
    super.key,
    required this.scale,
    required this.displayControls,
  });

  final double scale;
  final Widget displayControls;

  @override
  ConsumerState<KioskStandby> createState() => _KioskStandbyState();
}

class _KioskStandbyState extends ConsumerState<KioskStandby> {
  int _first = 0;
  double _dragStart = 0;
  bool _starting = false;

  Future<void> _playAlbum(BrowseItem item) async {
    if (_starting) return;
    _starting = true;
    final api = ref.read(kalinkaProxyProvider);
    await runQueueActivity(
      pending: 'Starting playback…',
      action: () async {
        await api.replace([item.id]);
        await api.play(0);
      },
      done: (_) => 'Playing ${item.album!.title}',
      failed: (error) => 'Failed to play: $error',
    );
    _starting = false;
  }

  Future<void> _playQueue(QueueCommand command) async {
    if (_starting) return;
    _starting = true;
    try {
      await ref.read(kalinkaWsApiProvider).sendQueueCommand(command);
    } catch (error) {
      showSafeToast('Failed to play: $error', isError: true);
    } finally {
      _starting = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scale = widget.scale;
    final connected =
        ref.watch(connectionStateProvider) == ConnectionStatus.connected;
    final error = connected ? ref.watch(playbackErrorMessageProvider) : null;
    final available =
        connected &&
        !ref.watch(playbackControlProvider.select((c) => c.isExclusive));
    final start = available ? ref.watch(kioskQueueStartProvider) : null;
    final track = start?.track;
    void playQueue() {
      if (start != null) _playQueue(start.command);
    }

    final recommendations = available && error == null
        ? ref.watch(kioskAlbumsProvider)
        : null;
    final albums = recommendations?.asData?.value ?? const <BrowseItem>[];
    final waiting = connected
        ? null
        : ref.watch(connectionSettingsProvider.select((s) => s.name));
    return LayoutBuilder(
      builder: (context, box) {
        final stacked = box.maxWidth < box.maxHeight;
        final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
        final slot = math.max(108.0, 136 * scale) * math.max(1, textScale);
        final count = (box.maxWidth / slot).floor().clamp(1, 5);
        final pages = math.max(1, (albums.length / count).ceil());
        final page = math.min(_first ~/ count, pages - 1);
        void turn(int step) {
          setState(() => _first = ((page + step) % pages) * count);
        }

        // Hold the queue button in place while the preview is being fetched.
        final showShelf = albums.isNotEmpty || recommendations is AsyncLoading;
        final summaryFlex = stacked && track != null ? 53 : 40;
        final empty = !showShelf && track == null;
        final summary = empty || error != null
            ? _IdleMessage(
                scale: scale,
                waiting: waiting,
                error: error,
                retry: start == null ? null : playQueue,
              )
            : _Overview(
                scale: scale,
                stacked: stacked,
                track: track,
                onPlay: playQueue,
              );
        return Column(
          children: [
            Expanded(
              flex: summaryFlex,
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 8 * scale),
                child: summary,
              ),
            ),
            if (albums.isNotEmpty)
              Expanded(
                flex: 100 - summaryFlex,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragDown: pages == 1
                      ? null
                      : (details) {
                          _dragStart = details.localPosition.dx;
                        },
                  onHorizontalDragEnd: pages == 1
                      ? null
                      : (details) {
                          final dx = details.localPosition.dx - _dragStart;
                          if (dx.abs() >= 48 || details.primaryVelocity != 0) {
                            turn(dx < 0 ? 1 : -1);
                          }
                        },
                  child: _AlbumRow(
                    scale: scale,
                    count: count,
                    items: albums.skip(page * count).take(count),
                    onPlay: _playAlbum,
                  ),
                ),
              )
            else if (showShelf)
              Spacer(flex: 100 - summaryFlex),
            SizedBox(
              height: math.max(48, 68 * scale),
              child: Row(
                children: [
                  widget.displayControls,
                  if (pages > 1)
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: _Pager(
                            scale: scale,
                            page: page,
                            pages: pages,
                            onTurn: turn,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Overview extends StatelessWidget {
  const _Overview({
    required this.scale,
    required this.stacked,
    required this.track,
    required this.onPlay,
  });

  final double scale;
  final bool stacked;
  final Track? track;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    final clock = _Clock(scale: scale, centered: stacked || track == null);
    final next = track;
    if (next == null) return Center(child: clock);
    final details = _NextTrack(scale: scale, track: next, onPlay: onPlay);
    if (stacked) {
      return Column(
        children: [
          Expanded(child: clock),
          Expanded(child: details),
        ],
      );
    }
    return Row(
      children: [
        Expanded(
          flex: 43,
          child: Padding(
            padding: EdgeInsets.only(right: 16 * scale),
            child: clock,
          ),
        ),
        Expanded(flex: 57, child: details),
      ],
    );
  }
}

class _Clock extends ConsumerWidget {
  const _Clock({required this.scale, required this.centered});
  final double scale;
  final bool centered;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final date = ref.watch(displayDateFormatProvider);
    final localizations = MaterialLocalizations.of(context);
    return RepaintBoundary(
      child: KioskClock(
        builder: (context, now) {
          final time = KioskClock.time(context, now);
          final period = now.hour < 12
              ? localizations.anteMeridiemAbbreviation
              : localizations.postMeridiemAbbreviation;
          final split = time.endsWith(period)
              ? time.length - period.length
              : time.length;
          return FittedBox(
            fit: BoxFit.scaleDown,
            alignment: centered ? Alignment.center : Alignment.centerLeft,
            child: Column(
              crossAxisAlignment: centered
                  ? CrossAxisAlignment.center
                  : CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text.rich(
                  TextSpan(
                    text: time.substring(0, split).trimRight(),
                    children: [
                      if (split < time.length)
                        TextSpan(
                          text: ' $period',
                          style: TextStyle(fontSize: 41 * scale),
                        ),
                    ],
                  ),
                  style: KalinkaFonts.display(
                    fontSize: 106 * scale,
                    height: 1.04,
                    color: KalinkaColors.frost,
                  ).copyWith(fontFeatures: const [FontFeature.liningFigures()]),
                ),
                SizedBox(height: 12 * scale),
                Text(
                  date.format(now, compact: false),
                  style: KalinkaFonts.sans(
                    fontSize: 21 * scale,
                    height: 1.2,
                    color: KalinkaColors.textSecondary,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _NextTrack extends StatelessWidget {
  const _NextTrack({
    required this.scale,
    required this.track,
    required this.onPlay,
  });
  final double scale;
  final Track track;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final side = math.min(
          156 * scale,
          math.min(box.maxHeight, box.maxWidth * .38),
        );
        // On a tiny square display, keep the track and action legible.
        final cover = box.maxWidth >= 200;
        final gap = 24 * scale;
        final width = cover ? box.maxWidth - side - gap : box.maxWidth;
        return Row(
          children: [
            if (cover) ...[
              _Cover(
                id: track.id,
                image: track.artwork,
                side: side,
                preview: true,
              ),
              SizedBox(width: gap),
            ],
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: SizedBox(width: width, child: _details()),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _details() {
    final credit =
        [track.performer?.name ?? track.album?.artist?.name, track.album?.title]
            .whereType<String>()
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .join(' · ');
    final label = KalinkaTextStyles.sectionHeader.copyWith(
      fontSize: math.max(11, 13 * scale),
    );
    final title = KalinkaTextStyles.trackRowTitle.copyWith(
      fontSize: math.max(18, 31 * scale),
      height: 1.2,
      fontWeight: FontWeight.w600,
    );
    final subtitle = KalinkaTextStyles.trackRowSubtitle.copyWith(
      fontSize: math.max(12, 18 * scale),
      height: 1.2,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            children: [
              Icon(
                Icons.queue_music_rounded,
                size: 22 * scale,
                color: KalinkaColors.textSecondary,
              ),
              SizedBox(width: 8 * scale),
              Text('NEXT IN QUEUE', style: label),
            ],
          ),
        ),
        SizedBox(height: 10 * scale),
        _line(track.title, title),
        if (credit.isNotEmpty) ...[
          SizedBox(height: 4 * scale),
          _line(credit, subtitle),
        ],
        SizedBox(height: 10 * scale),
        SizedBox(
          height: math.max(48, 50 * scale),
          child: FittedBox(
            alignment: Alignment.centerLeft,
            child: KalinkaButton(
              label: 'Play queue',
              onTap: onPlay,
              size: KalinkaButtonSize.compact,
              leading: const Icon(
                Icons.play_arrow_rounded,
                color: KalinkaColors.textPrimary,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

Text _line(String value, TextStyle style) =>
    Text(value, style: style, maxLines: 1, overflow: TextOverflow.ellipsis);

class _Cover extends ConsumerWidget {
  const _Cover({
    required this.id,
    required this.image,
    required this.side,
    this.preview = false,
  });

  final String id;
  final AlbumImage? image;
  final double side;
  final bool preview;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = image?.smallest;
    final fallback = ProceduralAlbumArt(trackId: id, size: side);
    final pixels = side * MediaQuery.devicePixelRatioOf(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(side * .06),
      child: path == null
          ? fallback
          : Image.network(
              ref.watch(urlResolverProvider).abs(path),
              cacheWidth: preview
                  ? kioskPreviewWidth(context)
                  : _cacheWidth(pixels),
              width: side,
              height: side,
              filterQuality: FilterQuality.low,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => fallback,
            ),
    );
  }
}

class _AlbumRow extends StatelessWidget {
  const _AlbumRow({
    required this.scale,
    required this.count,
    required this.items,
    required this.onPlay,
  });

  final double scale;
  final int count;
  final Iterable<BrowseItem> items;
  final ValueChanged<BrowseItem> onPlay;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final title = KalinkaTextStyles.trackRowTitle.copyWith(
      fontSize: math.max(12, 17 * scale),
      height: 1.2,
      fontWeight: FontWeight.w600,
    );
    final artist = KalinkaTextStyles.trackRowSubtitle.copyWith(
      fontSize: math.max(11, 15 * scale),
      height: 1.2,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 1, color: KalinkaColors.borderDefault),
        SizedBox(
          height: 51 * scale,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              'From your library',
              style: KalinkaTextStyles.trackRowTitle.copyWith(
                fontSize: math.max(14, 21 * scale),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              // Short, narrow displays can fit the credits beside one
              // cover even when there isn't room for them underneath it.
              final beside = count == 1 && box.maxWidth > box.maxHeight;
              final gap = 24 * scale;
              final width = (box.maxWidth - (count - 1) * gap) / count;
              final captions =
                  14 * scale +
                  1.2 *
                      (scaler.scale(title.fontSize!) +
                          scaler.scale(artist.fontSize!));
              final side = beside
                  ? math.min(width * .4, box.maxHeight)
                  : math.min(
                      width,
                      math.max(48 * scale, box.maxHeight - captions),
                    );
              final spacing = count == 1
                  ? 0.0
                  : (box.maxWidth - count * side) / (count - 1);
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: spacing,
                children: [
                  for (final item in items)
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.topLeft,
                      child: _AlbumCard(
                        item: item,
                        scale: scale,
                        title: title,
                        artist: artist,
                        side: side,
                        width: beside ? width : side,
                        onTap: () => onPlay(item),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _AlbumCard extends StatelessWidget {
  const _AlbumCard({
    required this.item,
    required this.side,
    required this.scale,
    required this.title,
    required this.artist,
    required this.width,
    required this.onTap,
  });

  final BrowseItem item;
  final TextStyle title;
  final TextStyle artist;
  final double width;
  final double side;
  final double scale;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final album = item.album!;
    final performer = album.artist?.name ?? item.subname;
    final cover = Stack(
      children: [
        _Cover(id: item.id, image: album.image, side: side),
        Positioned(
          bottom: side * .05,
          right: side * .05,
          child: CircleAvatar(
            radius: side * .10,
            backgroundColor: KalinkaColors.background.withValues(alpha: .78),
            child: Icon(
              Icons.play_arrow_rounded,
              size: side * .12,
              color: KalinkaColors.textPrimary,
            ),
          ),
        ),
      ],
    );
    final credits = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4 * scale,
      children: [
        _line(album.title, title),
        if (performer != null) _line(performer, artist),
      ],
    );
    return Semantics(
      button: true,
      label: 'Play ${album.title}${performer == null ? '' : ' by $performer'}',
      onTap: onTap,
      excludeSemantics: true,
      child: TapHighlight(
        focusable: true,
        onTap: onTap,
        inset: -5 * scale,
        borderRadius: BorderRadius.circular(12 * scale),
        child: SizedBox(
          width: width,
          child: width > side
              ? Row(
                  spacing: 16 * scale,
                  children: [
                    cover,
                    Expanded(child: credits),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 10 * scale,
                  children: [cover, credits],
                ),
        ),
      ),
    );
  }
}

class _Pager extends StatelessWidget {
  const _Pager({
    required this.scale,
    required this.page,
    required this.pages,
    required this.onTurn,
  });

  final double scale;
  final int page;
  final int pages;
  final ValueChanged<int> onTurn;

  @override
  Widget build(BuildContext context) {
    Widget arrow(int step) => IconButton(
      tooltip: step < 0 ? 'Previous albums' : 'Next albums',
      style: kalinkaIconButtonStyle,
      iconSize: math.max(22, 24 * scale),
      color: KalinkaColors.textSecondary,
      icon: Icon(
        step < 0 ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
      ),
      onPressed: () => onTurn(step),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        arrow(-1),
        Text(
          '${page + 1} / $pages',
          style: KalinkaTextStyles.sectionHeader.copyWith(
            fontSize: math.max(13, 14 * scale),
          ),
        ),
        arrow(1),
      ],
    );
  }
}

/// Keep the reason and retry together on a failed track, even on a small panel.
class _IdleMessage extends StatelessWidget {
  const _IdleMessage({
    required this.scale,
    required this.waiting,
    required this.error,
    required this.retry,
  });

  final double scale;
  final String? waiting;
  final String? error;
  final VoidCallback? retry;

  @override
  Widget build(BuildContext context) {
    final server = waiting;
    final hint = server == null
        ? error ?? 'Choose music in the Kalinka app'
        : 'Waiting for $server. This screen picks up by itself.';
    return LayoutBuilder(
      builder: (context, box) => Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: SizedBox(
            width: math.min(box.maxWidth, 620 * scale),
            child: Column(
              children: [
                _Clock(scale: scale * 1.35, centered: true),
                SizedBox(height: 30 * scale),
                if (error != null || server != null) ...[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (error != null) ...[
                        Icon(
                          Icons.warning_rounded,
                          size: 24 * scale,
                          color: KalinkaColors.statusError,
                        ),
                        SizedBox(width: 8 * scale),
                      ],
                      Flexible(
                        child: Text(
                          error != null ? 'Playback error' : 'Preparing…',
                          style: KalinkaTextStyles.trackRowTitle.copyWith(
                            fontSize: 22 * scale,
                            color: error != null
                                ? KalinkaColors.statusError
                                : KalinkaColors.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: 10 * scale),
                ],
                Text(
                  hint,
                  textAlign: TextAlign.center,
                  style: KalinkaTextStyles.trackRowSubtitle.copyWith(
                    fontSize: math.max(14, 19 * scale),
                  ),
                ),
                if (retry != null) ...[
                  SizedBox(height: 16 * scale),
                  KalinkaButton(label: 'Resume', onTap: retry),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
