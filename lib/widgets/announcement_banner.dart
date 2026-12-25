import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data_model/plugin_catalog.dart';
import '../data_model/release_note.dart';
import '../data_model/settings_destination.dart';
import '../providers/announcement_provider.dart';
import '../providers/kiosk_provider.dart';
import '../providers/modules_state_provider.dart';
import '../providers/plugin_catalog_provider.dart';
import '../providers/plugin_state.dart';
import '../providers/settings_pages_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/shell_nav_provider.dart';
import '../providers/toast_provider.dart';
import '../theme/app_theme.dart';
import 'accent_pulse.dart';
import 'kalinka_button.dart';
import 'kalinka_dialog.dart';
import 'open_in_browser.dart';
import 'overlay_card.dart';
import 'release_notes_dialog.dart';
import 'settings_controls/inline_markdown.dart';

const double _kMaxWidth = 720;

/// The narrowest card, at the normal text size, with the action beside the
/// message rather than under it.
const double _kActionBesideWidth = 520;
const double _kRingGrowth = 10;
const _kRadius = BorderRadius.all(Radius.circular(14));

/// The beats the banner pulses for as it appears. It then keeps still, so an
/// unread one does not hold Home repainting.
const int _kBeats = 4;

/// The settings page [link] names as `kalinka:settings/<page>[/<module>]`;
/// null for any other. Audio output has no page of its own to open: it is the
/// settings of whichever output is active.
SettingsDestination? _pageOf(Uri link) => switch (link) {
  Uri(scheme: 'kalinka', pathSegments: ['settings', final page, ...]) =>
    page == SettingsDestination.output.name
        ? null
        : SettingsDestination.values.asNameMap()[page],
  _ => null,
};

/// What an installed release needs the listener to know, under Home's top bar
/// until they follow or close it. See [announcementProvider].
class AnnouncementBanner extends ConsumerWidget {
  const AnnouncementBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final release = ref.watch(configurationAvailableProvider)
        ? ref.watch(announcementProvider)
        : null;
    final banner = release == null
        ? const SizedBox(width: double.infinity)
        : _Banner(
            key: ValueKey(release.title),
            release: release,
            announcement: release.announcement!,
          );
    if (MediaQuery.disableAnimationsOf(context)) return banner;
    return AnimatedSize(
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOut,
      alignment: Alignment.topCenter,
      child: banner,
    );
  }
}

class _Banner extends ConsumerStatefulWidget {
  final ReleaseNote release;
  final Announcement announcement;

  const _Banner({super.key, required this.release, required this.announcement});

  @override
  ConsumerState<_Banner> createState() => _BannerState();
}

class _BannerState extends ConsumerState<_Banner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
    value: 1,
  );
  bool _pulsed = false;
  bool _following = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _pulse.value = 1;
    } else if (!_pulsed) {
      _pulsed = true;
      // A repeat ends where the next beat would start, at its brightest.
      _pulse.repeat(count: _kBeats).then((_) {
        if (mounted) _pulse.value = 1;
      });
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  /// Opens where the announcement leads, answering whether it did. Null when
  /// that is not somewhere this client can go: a page it does not know or this
  /// server does not have, or the web from the built-in display.
  Future<bool> Function()? get _destination {
    final link = Uri.tryParse(widget.announcement.link ?? '');
    if (link == null) return null;
    if (link.isScheme('https') && !ref.watch(flutterPiProvider)) {
      return () => openInBrowser(link, ref.read(toastProvider.notifier));
    }
    final page = _pageOf(link);
    // Queue is on every server with announcements, and is not known to be
    // until its settings are read.
    if (page == null ||
        page != SettingsDestination.queue &&
            !ref.watch(settingsPageAvailableProvider(page))) {
      return null;
    }
    final module = link.pathSegments.elementAtOrNull(2);
    // Read ahead of the tap that needs it.
    if (module != null) ref.watch(pluginCatalogProvider);
    return () => _openSettings(page, module);
  }

  Future<List<CatalogPlugin>> _readCatalog() async {
    try {
      final catalog = await ref
          .read(pluginCatalogProvider.future)
          .timeout(const Duration(seconds: 3));
      return catalog.plugins;
    } catch (_) {
      // Settings opens what is installed without it.
      return const [];
    }
  }

  Future<bool> _openSettings(SettingsDestination page, String? module) async {
    final catalog = module == null
        ? const <CatalogPlugin>[]
        : await _readCatalog();
    if (!mounted) return false;
    final modules = ref.read(modulesStateProvider).value;
    final settings = ref.read(settingsProvider);
    final plugin =
        pluginsWithInstalledModules(catalog, modules, settings.schema)
            .where(
              (plugin) =>
                  plugin.id == module &&
                  plugin.isDevice == (page == SettingsDestination.devices),
            )
            .firstOrNull;
    ref
        .read(settingsPageRequestProvider.notifier)
        .open(
          SettingsSearchResult(
            page,
            plugin?.name ?? page.title,
            plugin: plugin,
            about:
                plugin != null &&
                !PluginState.of(
                  plugin,
                  modules: modules,
                  settings: settings,
                ).installed,
          ),
        );
    return true;
  }

  Future<bool> _openReleaseNotes() async {
    showKalinkaDialog<void>(
      context: context,
      builder: (_) => ReleaseNotesDialog(release: widget.release),
    ).ignore();
    return true;
  }

  Future<void> _follow(Future<bool> Function() open) async {
    if (_following) return;
    _following = true;
    final opened = await open();
    _following = false;
    if (opened && mounted) await _close();
  }

  Future<void> _close() => ref.read(announcementProvider.notifier).close();

  @override
  Widget build(BuildContext context) {
    final destination = _destination;
    final insets = MediaQuery.paddingOf(context);
    // Large text may leave the label too wide for the card: smaller reads
    // better than cut.
    final action = FittedBox(
      fit: BoxFit.scaleDown,
      child: KalinkaButton(
        label: destination == null
            ? 'Release notes'
            : widget.announcement.action!,
        size: KalinkaButtonSize.compact,
        onTap: () => _follow(destination ?? _openReleaseNotes),
      ),
    );
    final close = OverlayCloseButton(onTap: _close, label: 'Close');
    return Semantics(
      container: true,
      liveRegion: true,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16 + insets.left,
          4,
          16 + insets.right,
          12,
        ),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _kMaxWidth),
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _PulsePainter(_pulse),
                child: Material(
                  color: KalinkaColors.surfaceElevated,
                  borderRadius: _kRadius,
                  child: LayoutBuilder(
                    builder: (context, constraints) =>
                        constraints.maxWidth >=
                            MediaQuery.textScalerOf(context)
                                .scale(_kActionBesideWidth)
                        ? _beside(action, close)
                        : _stacked(action, close),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _beside(Widget action, Widget close) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(20, 16, 8, 16),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [_heading, const SizedBox(height: 6), _text],
          ),
        ),
        const SizedBox(width: 24),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _kMaxWidth / 3),
          child: action,
        ),
        const SizedBox(width: 4),
        close,
      ],
    ),
  );

  Widget _stacked(Widget action, Widget close) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(20, 6, 6, 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: _heading,
              ),
            ),
            close,
          ],
        ),
        Padding(
          padding: const EdgeInsetsDirectional.only(end: 14),
          child: _text,
        ),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsetsDirectional.only(end: 14),
          child: action,
        ),
      ],
    ),
  );

  Widget get _heading => Text(
    'New in ${widget.release.title}',
    style: KalinkaTextStyles.trayRowSublabel,
  );

  Widget get _text {
    const height = 1.45;
    final style = KalinkaTextStyles.trayRowLabel.copyWith(
      fontWeight: FontWeight.w400,
      height: height,
    );
    final line = MediaQuery.textScalerOf(context).scale(style.fontSize!);
    return InlineMarkdown(
      text: widget.announcement.text,
      style: style,
      // Half the screen at most. The whole of it is in the release notes.
      maxLines: math.max(
        3,
        MediaQuery.sizeOf(context).height / 2 ~/ (line * height),
      ),
      overflow: TextOverflow.ellipsis,
    );
  }
}

class _PulsePainter extends CustomPainter {
  final Animation<double> pulse;

  _PulsePainter(this.pulse) : super(repaint: pulse);

  @override
  void paint(Canvas canvas, Size size) {
    final edge = _kRadius.toRRect(Offset.zero & size);
    paintAccentPulse(
      canvas,
      edge: edge,
      outside: Path.combine(
        PathOperation.difference,
        Path()..addRect(
          edge.outerRect.inflate(_kRingGrowth + 2 * kAccentPulseBlur),
        ),
        Path()..addRRect(edge),
      ),
      progress: pulse.value,
      growth: _kRingGrowth,
    );
  }

  @override
  bool shouldRepaint(_PulsePainter oldDelegate) => oldDelegate.pulse != pulse;
}
