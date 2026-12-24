import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/data_model.dart' show RendererInfo;
import '../providers/connection_state_provider.dart';
import '../providers/kalinka_player_api_provider.dart'
    show
        RendererSwitchException,
        RendererUpgradeException,
        kalinkaProxyProvider;
import '../providers/renderer_host_provider.dart' show rendererIdentityProvider;
import '../providers/renderer_provider.dart';
import '../providers/renderer_settings_route_provider.dart';
import '../providers/toast_provider.dart';
import '../screens/renderer_settings_screen.dart';
import '../theme/app_theme.dart';
import '../utils/click_cursor.dart';
import '../utils/renderer_fault_text.dart'
    show outputDeviceGoneText, rendererDisplayName;
import 'kalinka_bottom_sheet.dart';
import 'kalinka_dialog.dart' show showKalinkaDialog;
import 'overlay_card.dart';
import 'renderer_upgrade_dialog.dart';
import 'sheet_anchor.dart';
import 'tap_highlight.dart';
import 'transport_button.dart';
import 'volume_control_slider.dart';

export '../utils/renderer_fault_text.dart' show rendererDisplayName;

/// One string for the chrome (tooltips, labels) and the sheet's empty note,
/// so the copy cannot drift between them.
const _noRendererLabel = 'No renderer available';

/// What a row in the picker was asked to do.
enum RendererPickerIntent { play, configure, upgrade }

/// The renderer a row names, and which of its two controls was tapped.
class RendererPickerChoice {
  final String rendererId;
  final String rendererName;
  final RendererPickerIntent intent;

  /// The renderer cannot play until it is upgraded, as opposed to merely
  /// having a newer release waiting. Only the wording depends on it.
  final bool blocked;

  const RendererPickerChoice({
    required this.rendererId,
    required this.rendererName,
    required this.intent,
    this.blocked = false,
  });
}

/// Icon button that opens the renderer picker — the list of playback endpoints
/// the server knows about, with the one playback is running on marked.
///
/// Renders nothing until a list has been read (and never on a server that
/// predates the `/renderer/*` endpoints). A loaded-but-empty list still shows
/// the crossed icon: playback is going to fail, and the sheet says why.
class RendererSwitcherButton extends ConsumerWidget {
  final double hitDiameter;
  final double iconSize;

  const RendererSwitcherButton({
    super.key,
    this.hitDiameter = 46,
    this.iconSize = 24,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // One record select: structural == keeps rebuilds scoped to these facets.
    final (visible, empty, playingOn, outputLive) = ref.watch(
      rendererListProvider.select(
        (s) => (
          s.switcherVisible,
          s.renderers.isEmpty,
          // The button is too small for a name, so the current output goes in
          // the label instead — otherwise nothing says where sound is going.
          s.active?.friendlyName,
          // Live = sound has somewhere to go: an output chosen and reachable,
          // with its card there.
          s.active?.outputLive ?? false,
        ),
      ),
    );
    if (!visible) return const SizedBox.shrink();

    final idleLabel = empty ? _noRendererLabel : 'Choose output';
    return Semantics(
      label: playingOn == null || playingOn.isEmpty
          ? idleLabel
          : 'Output: $playingOn',
      button: true,
      child: Tooltip(
        message: idleLabel,
        excludeFromSemantics: true,
        child: TransportButton(
          hitDiameter: hitDiameter,
          onTap: () => showRendererPicker(context, ref),
          child: _OutputGlyph(size: iconSize, live: outputLive),
        ),
      ),
    );
  }
}

/// A pair of speakers, the mark for choosing where sound plays, badged with a
/// cross only when sound has nowhere to go — the normal state is unremarkable
/// and gets no ornament.
class _OutputGlyph extends StatelessWidget {
  final double size;
  final bool live;

  const _OutputGlyph({required this.size, required this.live});

  @override
  Widget build(BuildContext context) {
    // Constant footprint in both states, or the row twitches on live flips.
    return SizedBox(
      width: size + 4,
      height: size + 2,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          Icon(
            Icons.speaker_group_outlined,
            size: size,
            color: KalinkaColors.textSecondary,
          ),
          if (!live)
            const Positioned(
              right: 0,
              bottom: 0,
              child: Icon(
                Icons.close,
                size: 10,
                color: KalinkaColors.statusOffline,
              ),
            ),
        ],
      ),
    );
  }
}

/// Renderer switch for Now Playing: the current output by name,
/// with a chevron saying a menu drops from it. Same picker as the playbar
/// button, same crossed-icon empty state when the server has no renderers.
class RendererSwitcherDropdown extends ConsumerWidget {
  /// Longer names are ellipsised to fit the available space.
  final double maxNameWidth;

  /// Drawn in a grey rounded frame when standing on its own.
  final bool framed;

  const RendererSwitcherDropdown({
    super.key,
    this.maxNameWidth = 140,
    this.framed = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (visible, empty, outputLive) = ref.watch(
      rendererListProvider.select(
        (s) => (
          s.switcherVisible,
          s.renderers.isEmpty,
          s.active?.outputLive ?? false,
        ),
      ),
    );
    if (!visible) return const SizedBox.shrink();

    final active = ref.watch(rendererListProvider.select((s) => s.active));
    final ownId = ref.watch(rendererIdentityProvider).value?.rendererId;
    final idleLabel = empty ? _noRendererLabel : 'Choose output';
    final name = active == null
        ? idleLabel
        : rendererDisplayName(active, isSelf: active.rendererId == ownId);

    return Semantics(
      label: active == null ? name : 'Output: $name',
      button: true,
      child: Tooltip(
        message: idleLabel,
        excludeFromSemantics: true,
        child: Material(
          color: Colors.transparent,
          shape: framed
              ? const StadiumBorder(
                  side: BorderSide(color: KalinkaColors.borderDefault),
                )
              : RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            mouseCursor: clickCursor(interactive: true),
            onTap: () {
              showRendererPicker(context, ref);
            },
            child: Padding(
              padding: framed
                  ? const EdgeInsets.fromLTRB(14, 10, 10, 10)
                  : const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _OutputGlyph(size: 18, live: outputLive),
                  const SizedBox(width: 7),
                  Flexible(
                    child: ConstrainedBox(
                      // Keep the name within narrow metadata columns too; the
                      // tooltip still carries the full unavailable-output label.
                      constraints: BoxConstraints(
                        maxWidth: empty ? 200 : maxNameWidth,
                      ),
                      child: Text(
                        name,
                        style: KalinkaTextStyles.trayRowSublabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  const SizedBox(width: 2),
                  const Icon(
                    Icons.keyboard_arrow_down,
                    size: 18,
                    color: KalinkaColors.textMuted,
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

/// Opens the output picker and acts on the choice. [configurable] false
/// hides the current output's settings gear, for screens that do not host that
/// panel.
Future<void> showRendererPicker(
  BuildContext context,
  WidgetRef ref, {
  bool configurable = true,
  bool openSettingsOnSelect = false,
}) async {
  final notifier = ref.read(rendererListProvider.notifier);
  final route = ref.read(rendererSettingsRouteProvider.notifier);
  final proxy = ref.read(kalinkaProxyProvider);
  final navigator = Navigator.of(context);
  // The sheet is anchored to the panel it was opened from, so its answers
  // belong over that panel too. Captured before the sheet's own context
  // replaces this one.
  final inPanel = SheetAnchor.elementOf(context) != null;
  final toasts = ref.read(toastProvider.notifier);
  void say(String message, {bool isError = false, ToastAction? action}) =>
      toasts.show(message, isError: isError, inPanel: inPanel, action: action);
  Future<void> configure(String rendererId, String rendererName) async {
    final open = route.current;
    // Another output's page in its place would take this one's staged
    // edits with it; this output's own page stays as it is.
    final replacing = open?.rendererId != rendererId;
    if (replacing && !await RendererSettingsScreen.mayLeave(open)) return;
    // The panel is hosted by MusicPlayerScreen, under anything still on
    // the navigator — the phone's Now Playing sheet, for one. Fall back
    // to it first so the panel is what the user ends up looking at.
    if (navigator.mounted) navigator.popUntil((r) => r.isFirst);
    if (replacing) {
      route.open(
        rendererId,
        rendererName,
        fromSettings: open?.fromSettings ?? openSettingsOnSelect,
      );
    }
  }

  // Servers with the renderer events keep the list fresh over the queue
  // socket; this re-read is the fallback for ones that predate them.
  notifier.refresh();
  final choice = await showKalinkaBottomSheet<RendererPickerChoice>(
    context: context,
    dialogMaxWidth: 448,
    useBeak: true,
    contentBuilder: (_) => RendererPickerContent(configurable: configurable),
  );
  if (choice == null) return;

  switch (choice.intent) {
    case RendererPickerIntent.configure:
      await configure(choice.rendererId, choice.rendererName);
    case RendererPickerIntent.play:
      final previous = route.current;
      if (openSettingsOnSelect &&
          previous?.rendererId != choice.rendererId &&
          !await RendererSettingsScreen.mayLeave(previous)) {
        return;
      }
      if (openSettingsOnSelect &&
          (!context.mounted || previous != route.current)) {
        return;
      }
      try {
        await notifier.select(
          choice.rendererId,
          rendererName: choice.rendererName,
        );
        if (openSettingsOnSelect &&
            context.mounted &&
            previous == route.current &&
            previous?.rendererId != choice.rendererId) {
          route.open(
            choice.rendererId,
            choice.rendererName,
            fromSettings: previous?.fromSettings ?? true,
          );
        }
      } on RendererSwitchException catch (e) {
        // Only the current output has a gear, so a renderer that refuses to
        // become current would otherwise keep its settings out of reach.
        say(
          e.message,
          isError: true,
          action: e.byRenderer && configurable
              ? ToastAction(
                  'Settings',
                  () => configure(choice.rendererId, choice.rendererName),
                )
              : null,
        );
      } catch (_) {
        say('Couldn’t switch output', isError: true);
      }
    case RendererPickerIntent.upgrade:
      if (!navigator.mounted) return;
      final confirmed = await showKalinkaDialog<bool>(
        context: navigator.context,
        builder: (_) => RendererUpgradeDialog(
          rendererName: choice.rendererName,
          blocked: choice.blocked,
        ),
      );
      if (confirmed != true) return;
      try {
        await proxy.upgradeRenderer(choice.rendererId);
        // It restarts and re-registers, and the renderer events bring the
        // list back with the new version — nothing to poll for here.
        say('${choice.rendererName} is upgrading and will reconnect');
      } on RendererUpgradeException catch (e) {
        say(e.message, isError: true);
      } catch (_) {
        say('Couldn’t start the upgrade', isError: true);
      }
  }
}

/// Body of the renderer picker sheet. Pops a [RendererPickerChoice].
class RendererPickerContent extends ConsumerWidget {
  final bool configurable;

  const RendererPickerContent({super.key, this.configurable = true});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(rendererListProvider);
    final renderers = state.renderers;
    final active = state.active;
    final others = renderers.where((renderer) => !renderer.active).toList();
    final ownId = ref.watch(rendererIdentityProvider).value?.rendererId;
    final connected =
        ref.watch(connectionStateProvider) == ConnectionStatus.connected;

    Widget row(RendererInfo renderer) => _RendererRow(
      renderer: renderer,
      isSelf: renderer.rendererId == ownId,
      configurable: configurable,
      onIntent: (intent) => Navigator.pop(
        context,
        RendererPickerChoice(
          rendererId: renderer.rendererId,
          rendererName: rendererDisplayName(
            renderer,
            isSelf: renderer.rendererId == ownId,
          ),
          intent: intent,
          blocked: !renderer.compatible,
        ),
      ),
    );

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: (MediaQuery.sizeOf(context).height * 0.75).clamp(0.0, 560.0),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _PickerHeader(hasActive: active != null),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (active != null)
                    row(active)
                  else if (renderers.isEmpty)
                    _EmptyNote(loading: state.loading)
                  else
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: kSheetGutter,
                      ),
                      child: Text(
                        'No output selected',
                        style: KalinkaTextStyles.trayRowLabel,
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      kSheetGutter,
                      20,
                      kSheetGutter,
                      24,
                    ),
                    child: NowPlayingVolumeControl(
                      // Discard a previous output's optimistic drag/echo state.
                      key: ValueKey(active?.rendererId),
                      showUnavailable: true,
                      showPercentage: true,
                      activeColor: KalinkaColors.accent,
                      enabled:
                          connected &&
                          active != null &&
                          active.outputLive &&
                          active.compatible,
                    ),
                  ),
                  if (others.isNotEmpty) ...[
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: kSheetGutter),
                      child: Divider(
                        height: 1,
                        color: KalinkaColors.borderSubtle,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        kSheetGutter,
                        18,
                        kSheetGutter,
                        8,
                      ),
                      child: Text(
                        active == null ? 'AVAILABLE OUTPUTS' : 'OTHER OUTPUTS',
                        style: KalinkaTextStyles.sectionHeaderMuted,
                      ),
                    ),
                    for (final renderer in others) row(renderer),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Kept outside the scroll area so Close stays reachable on short screens.
class _PickerHeader extends StatelessWidget {
  final bool hasActive;

  const _PickerHeader({required this.hasActive});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(kSheetGutter, 4, 8, 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              hasActive ? 'PLAYING ON' : 'PLAY ON',
              style: KalinkaTextStyles.sectionHeaderMuted,
            ),
          ),
          const SizedBox(width: 8),
          OverlayCloseButton(
            label: 'Close output picker',
            onTap: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }
}

class _EmptyNote extends StatelessWidget {
  final bool loading;

  const _EmptyNote({required this.loading});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            loading ? 'Looking for outputs…' : _noRendererLabel,
            style: KalinkaTextStyles.trayRowLabel,
          ),
          if (!loading) ...[
            const SizedBox(height: 4),
            Text(
              'An output appears here once it connects to your server.',
              style: KalinkaTextStyles.trayRowSublabel,
            ),
          ],
        ],
      ),
    );
  }
}

const _backendLabels = {
  'alsa': 'ALSA',
  'pipewire': 'PipeWire',
  'pulse': 'PulseAudio',
  'pulseaudio': 'PulseAudio',
  'coreaudio': 'Core Audio',
  'wasapi': 'WASAPI',
  'oboe': 'Oboe',
};

/// Supporting line: which machine this output is and how it plays — the
/// question the picker exists to answer, since friendly names alone don't
/// distinguish two boxes. Offline leads, because it's why the row is dead.
/// A card that has gone takes the whole line: nothing plays until it is back.
String rendererDetail(RendererInfo renderer, {bool isSelf = false}) {
  if (outputDeviceGoneText(renderer) case final gone?) return gone;
  final parts = <String>[];
  if (!renderer.isConnected) parts.add('Offline');
  // Leads for the same reason Offline does: it is why the row cannot be used.
  if (!renderer.compatible) parts.add('Needs upgrade');
  final host = renderer.hostname;
  // Skipped when the name already carries it — most default to "… on <host>".
  if (host.isNotEmpty &&
      !renderer.friendlyName.toLowerCase().contains(host.toLowerCase())) {
    parts.add(host);
  }
  if (renderer.isConnected) {
    // Skipped for the self row, whose name already reads "This browser".
    if (renderer.kind == 'web' && !isSelf) parts.add('Browser');
    final backend = renderer.audioBackend;
    if (backend.isNotEmpty) {
      parts.add(_backendLabels[backend.toLowerCase()] ?? backend);
    }
  }
  return parts.join(' · ');
}

class _RendererRow extends StatelessWidget {
  final RendererInfo renderer;

  /// The renderer this app itself hosts (web build); its row says so.
  final bool isSelf;
  final bool configurable;
  final ValueChanged<RendererPickerIntent> onIntent;

  const _RendererRow({
    required this.renderer,
    required this.isSelf,
    required this.configurable,
    required this.onIntent,
  });

  @override
  Widget build(BuildContext context) {
    final active = renderer.active;
    // Pinning an offline renderer leaves playback where it is, so those rows
    // are shown for context but can't be chosen. Nor can one the server has
    // no protocol in common with: it is listed so it can be upgraded, and
    // playback would never reach it.
    final usable = renderer.isConnected && renderer.compatible;
    final canPlayHere = usable && !active;
    // Settings are read from the renderer over its own socket, so one that
    // cannot answer has nothing to serve — but the renderer playback is
    // already on is a perfectly good thing to configure.
    final canConfigure = usable;
    final offerUpgrade = renderer.updateAvailable;
    // Settings belong only to the current output. Keep a disabled gear while
    // it is offline, unless upgrading is its only available action.
    final showGear =
        active &&
        configurable &&
        (canConfigure || (renderer.compatible && !offerUpgrade));
    final name = rendererDisplayName(renderer, isSelf: isSelf);
    final detail = rendererDetail(renderer, isSelf: isSelf);
    final detailStyle = renderer.outputDeviceMissing
        ? KalinkaTextStyles.trayRowSublabel.copyWith(
            color: KalinkaColors.statusOffline,
          )
        : KalinkaTextStyles.trayRowSublabel;
    final actions = [
      if (offerUpgrade)
        _UpgradeButton(
          rendererName: name,
          urgent: !renderer.compatible,
          onTap: () => onIntent(RendererPickerIntent.upgrade),
        ),
      if (showGear)
        _GearButton(
          rendererName: name,
          onTap: canConfigure
              ? () => onIntent(RendererPickerIntent.configure)
              : null,
        ),
    ];

    if (active) {
      return Semantics(
        container: true,
        selected: true,
        inMutuallyExclusiveGroup: true,
        child: Padding(
          padding: const EdgeInsets.only(left: kSheetGutter, right: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: KalinkaTextStyles.settingsPageTitle),
                    if (detail.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(detail, style: detailStyle),
                    ],
                  ],
                ),
              ),
              if (actions.isNotEmpty) ...[const SizedBox(width: 8), ...actions],
            ],
          ),
        ),
      );
    }

    return Semantics(
      // Preserve the single-choice relationship without visual radio marks.
      inMutuallyExclusiveGroup: true,
      selected: active,
      // The upgrade is a live control on a row that cannot be played; saying
      // the row is dead would leave a screen reader with no way out of it.
      enabled: usable || offerUpgrade,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        constraints: const BoxConstraints(minHeight: 48),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              // Full-bleed, and under the content: hovering the name lights
              // the whole item. Upgrade buttons take their own hits above it.
              Positioned.fill(
                child: InkWell(
                  // A dead tap reads as a broken app, not as an output
                  // waiting for new software.
                  onTap: canPlayHere
                      ? () {
                          onIntent(RendererPickerIntent.play);
                        }
                      : (offerUpgrade && !usable)
                      ? () {
                          onIntent(RendererPickerIntent.upgrade);
                        }
                      : null,
                  mouseCursor: clickCursor(
                    interactive: canPlayHere || offerUpgrade,
                  ),
                  overlayColor: kalinkaOverlay,
                ),
              ),
              Row(
                children: [
                  Expanded(
                    // Dimmed here, not over the whole row: the upgrade is
                    // the one live control and must not look dead too.
                    child: Opacity(
                      opacity: usable ? 1.0 : 0.45,
                      // Text swallows pointers (RenderParagraph hit-tests
                      // itself for selection), which would keep the hover
                      // off the InkWell below. Nothing here is a target.
                      child: IgnorePointer(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                name,
                                style: KalinkaTextStyles.trayRowLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              if (detail.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  detail,
                                  style: detailStyle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  // Separate targets in one row: the rule is what says so.
                  if (offerUpgrade)
                    Container(
                      width: 1,
                      height: 26,
                      color: KalinkaColors.borderSubtle,
                    ),
                  ...actions,
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One tap to replace the renderer's software. Shown only where the server
/// says a release would bring it forward and it can install one itself — a
/// renderer the Core can no longer drive is reached by exactly this route.
class _UpgradeButton extends StatelessWidget {
  final String rendererName;
  final bool urgent;
  final VoidCallback onTap;

  const _UpgradeButton({
    required this.rendererName,
    required this.urgent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Upgrade $rendererName',
      button: true,
      child: Tooltip(
        message: urgent ? 'Upgrade to restore playback' : 'Upgrade output',
        excludeFromSemantics: true,
        child: Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            customBorder: const CircleBorder(),
            mouseCursor: clickCursor(interactive: true),
            overlayColor: kalinkaOverlay,
            child: SizedBox(
              width: 48,
              height: 48,
              child: Icon(
                // The glyph the server's own update dialog uses; the two
                // upgrades should not look like different things.
                Icons.system_update_alt,
                size: 19,
                color: urgent
                    ? KalinkaColors.statusPending
                    : KalinkaColors.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GearButton extends StatelessWidget {
  final String rendererName;
  final VoidCallback? onTap;

  const _GearButton({required this.rendererName, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '$rendererName settings',
      button: true,
      enabled: onTap != null,
      child: Tooltip(
        message: 'Output settings',
        excludeFromSemantics: true,
        child: Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            customBorder: const CircleBorder(),
            mouseCursor: clickCursor(interactive: onTap != null),
            overlayColor: kalinkaOverlay,
            child: SizedBox(
              width: 48,
              height: 48,
              child: Icon(
                Icons.settings_outlined,
                size: 19,
                color: onTap == null
                    ? KalinkaColors.textMuted
                    : KalinkaColors.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
