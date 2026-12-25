import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'room_eq_screen.dart';

import '../widgets/settings_navigation.dart';
import '../data_model/data_model.dart' show RendererInfo;
import '../data_model/presentation_schema.dart' show FieldSpec, SectionSpec;
import '../data_model/renderer_config.dart'
    show RendererApplyCost, RendererConfigField;
import '../providers/kalinka_player_api_provider.dart';
import '../providers/renderer_host_provider.dart' show rendererNameProvider;
import '../providers/renderer_provider.dart';
import '../providers/renderer_dashboard_sections.dart';
import '../providers/renderer_settings_provider.dart';
import '../providers/renderer_settings_route_provider.dart';
import '../providers/soundcard_provider.dart';
import '../providers/supervisor_api.dart';
import '../providers/toast_provider.dart';
import '../theme/app_theme.dart';
import '../widgets/keyboard/app_keyboard_navigation.dart';
import '../widgets/connection_banner.dart';
import '../widgets/configuration_appearance.dart';
import '../widgets/settings_top_bar.dart';
import '../widgets/renderer_settings_dashboard.dart';
import '../widgets/renderer_upgrade_dialog.dart';
import '../widgets/room_eq/eq_card.dart';
import '../widgets/expert_field_list.dart';
import '../widgets/demo_read_only_dialog.dart';
import '../widgets/kalinka_button.dart';
import '../widgets/kalinka_dialog.dart' show showKalinkaDialog;
import '../widgets/onboarding/soundcard_restart_overlay.dart';
import '../widgets/onboarding/speaker_test_dialog.dart';
import '../widgets/pending_changes.dart';
import '../widgets/settings_controls/settings_action_row.dart';
import '../widgets/settings_controls/settings_binding.dart';
import '../widgets/settings_controls/settings_card.dart';
import '../widgets/settings_controls/settings_jump_target.dart';
import '../widgets/settings_renderer.dart';
import '../widgets/slide_in_panel.dart';
import '../widgets/soundcard_row.dart';
import '../widgets/speaker_routing.dart';

/// One renderer's own settings, drawn by the same schema renderer as the
/// server's settings page.
///
/// A separate page rather than a section of server settings, because the
/// values live on the renderer: they are read from it on demand, written path
/// by path, and apply without restarting the server.
///
/// Hosted the same way as Configuration — a [SlideInPanel] the host places
/// over the whole screen on phone and inside the browsing pane on tablet.
class RendererSettingsScreen extends ConsumerStatefulWidget {
  final String rendererId;
  final SettingsSelection? onNavigate;
  final SettingsSearchResult? initialSearch;

  /// Supplied when Audio output was selected in Settings, not from the
  /// standalone output gear. The shell owns the streamer exit guard.
  final ValueChanged<bool>? onSectionBack;
  final String rendererName;

  /// Close callback for overlay mode. When null the panel behaves as a route
  /// and pops itself.
  final VoidCallback? onClose;

  /// Fires `true` once the slide-in finishes and `false` as the slide-out
  /// begins, so the host can stop painting what the panel covers.
  final ValueChanged<bool>? onCoverageChanged;

  const RendererSettingsScreen({
    super.key,
    required this.rendererId,
    required this.rendererName,
    this.onClose,
    this.onNavigate,
    this.initialSearch,
    this.onSectionBack,
    this.onCoverageChanged,
  });

  /// The key its host gives the page open for [route], by which [mayLeave]
  /// finds it.
  static GlobalKey<RendererSettingsScreenState> keyFor(
    RendererSettingsRoute route,
  ) => GlobalObjectKey<RendererSettingsScreenState>(route);

  /// Whether the page open for [route], if any, may be closed or replaced:
  /// with edits staged it asks what becomes of them first. Every way out of
  /// the page goes through here, since its edits go with it.
  static Future<bool> mayLeave(RendererSettingsRoute? route) async {
    if (route == null) return true;
    return await keyFor(route).currentState?.prepareToNavigate() ?? true;
  }

  @override
  ConsumerState<RendererSettingsScreen> createState() =>
      RendererSettingsScreenState();
}

enum _RendererTool { roomEq, speakerRouting, conversion }

class RendererSettingsScreenState
    extends ConsumerState<RendererSettingsScreen> {
  // A direct renderer shortcut can subsequently enter the Settings menu.
  bool _returnToOverview = false;
  String? _section;

  void _focusBody() {
    final body = _bodyKey.currentContext;
    if (body != null) {
      AppKeyboardNavigation.focusAfterBuild(body, AppKeyboardArea.content);
    }
  }

  // Empty query is the complete expert page. A signal-path shortcut may
  // instead open it filtered to a single path.
  String? _expertField;
  late SettingsSearchResult? _searchResult = widget.initialSearch;

  Future<void> _select(
    SettingsDestination destination, {
    SettingsSearchResult? result,
    String? expertPath,
    _RendererTool? tool,
    String? section,
    RoomEqSection? roomEqSection,
    GlobalKey<SettingsJumpTargetState>? reveal,
    bool fromMenu = true,
  }) async {
    if (destination != SettingsDestination.output) {
      // The shell guards all exits from this renderer, including EQ drafts.
      widget.onNavigate?.call(destination, result: result);
      return;
    }
    // Recheck the live configuration. The selected output can change
    // between searching from Overview and opening the editor.
    if (result?.rendererPage case final page?) {
      final state = ref.read(rendererSettingsProvider(widget.rendererId));
      final groups = rendererDashboardSections(state);
      if (page == outputExpertPage.id && state.outputFields.isNotEmpty) {
        expertPath = '';
      } else if (page == 'speakers' && groups.subwoofer.isNotEmpty) {
        tool = _RendererTool.speakerRouting;
      } else if (page == 'room-eq' && state.hasRoomEq && !groups.direct) {
        tool = _RendererTool.roomEq;
      } else if (page == audioConversionPage.id &&
          state.conversion != null &&
          !groups.direct) {
        tool = _RendererTool.conversion;
      } else {
        section = groups.extra
            .where((s) => 'renderer-${s.id}' == page)
            .firstOrNull
            ?.id;
      }
    }
    if (tool != null && tool == _tool) {
      // A new anchor on the same page must leave an EQ draft intact.
      if (result != null) setState(() => _searchResult = result);
      return;
    }
    if (!_mayClose(
          ref
              .read(restartingBoxesProvider)
              .where((b) => b.rendererId == widget.rendererId)
              .firstOrNull,
        ) ||
        ref.read(rendererSettingsProvider(widget.rendererId)).saving) {
      return;
    }
    if (_tool == _RendererTool.roomEq &&
        !(await _eqKey.currentState?.mayLeave() ?? false)) {
      return;
    }
    if (!mounted) return;
    setState(() {
      _returnToOverview |= fromMenu;
      _searchResult = result;
      _tool = tool;
      _roomEqSection = roomEqSection;
      _section = section;
      _expertField = expertPath;
    });
    if (reveal != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        reveal.currentState?.reveal();
      });
    } else {
      _focusBody();
    }
  }

  RoomEqSection? _roomEqSection;
  _RendererTool? _tool;
  final _crossoverKey = GlobalKey<SettingsJumpTargetState>();
  final _conversionTargets = {
    for (final path in conversionStageFields.values.nonNulls)
      path: GlobalKey<SettingsJumpTargetState>(),
  };
  final _eqKey = GlobalKey<RoomEqScreenState>();
  final _bodyKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final initial = widget.initialSearch;
      await _notifier.load();
      if (mounted &&
          initial?.rendererPage != null &&
          _searchResult == initial) {
        await _select(SettingsDestination.output, result: initial);
      }
    });
  }

  RendererSettingsNotifier get _notifier =>
      ref.read(rendererSettingsProvider(widget.rendererId).notifier);

  late final _soundcardHost = SoundcardHost(setUp: _setUpSoundcard);

  /// The box a change from this page last set up.
  SoundcardBox? _changing;

  Future<void> _setUpSoundcard(SoundcardBox box, SoundcardOption card) {
    _changing = box;
    return _runSoundcardChange(
      card,
      ref.read(soundcardChangeProvider(box).notifier).apply,
    );
  }

  /// Closed during the apply, the page would be gone by the time the box
  /// restarts, leaving nothing to end the wait if it does not come back.
  bool _mayClose(SoundcardBox? restarting) {
    final changing = _changing;
    return restarting == null &&
        (changing == null ||
            ref.read(soundcardChangeProvider(changing)) !=
                SoundcardStep.applying);
  }

  Future<void> _keepWaiting(SoundcardBox box, SoundcardOption card) =>
      _runSoundcardChange(
        card,
        ref.read(soundcardChangeProvider(box).notifier).keepWaiting,
      );

  Future<void> _apply() async {
    if (!await refusedAsDemo(context, ref)) await _notifier.save();
  }

  Future<void> _edit(String path, dynamic value) async {
    final state = ref.read(rendererSettingsProvider(widget.rendererId));
    if (state.saving) return;
    if (path == RoomEqScreen.firPath &&
        state.applyCosts[path] == RendererApplyCost.instant) {
      if (state.values[path] != value &&
          !await refusedAsDemo(context, ref) &&
          mounted) {
        await _notifier.save(immediate: {path: value});
      }
      return;
    }
    _notifier.stage(path, value);
  }

  /// Leaving with edits staged asks what becomes of them: they live only as
  /// long as the page does.
  Future<bool> _beforeClose(SoundcardBox? restarting) async {
    if (!_mayClose(restarting)) return false;
    final eq = _eqKey.currentState;
    if (eq != null && !await eq.mayLeave()) return false;
    if (!mounted) return false;
    final state = ref.read(rendererSettingsProvider(widget.rendererId));
    if (state.saving) return false;
    if (!state.hasPendingChanges) return true;
    final choice = await askAboutPendingChanges(
      context,
      items: describeRendererChanges(state, state.staged.keys),
      message: switch (state.pendingCost) {
        RendererApplyCost.interruptsPlayback =>
          'Applying them stops playback on this output.',
        RendererApplyCost.restartRequired =>
          'Applying them restarts this output.',
        _ => null,
      },
    );
    if (!mounted) return false;
    switch (choice) {
      case PendingChangesChoice.discard:
        _notifier.discard();
        return true;
      case PendingChangesChoice.apply:
        await _apply();
        if (!mounted) return false;
        // A refusal is said on the page, which stays open to show it.
        final after = ref.read(rendererSettingsProvider(widget.rendererId));
        return !after.hasPendingChanges && after.error == null;
      case null:
        return false;
    }
  }

  /// The shell's destinations leave the page as Back does.
  Future<bool> prepareToNavigate() => _beforeClose(
    ref
        .read(restartingBoxesProvider)
        .where((b) => b.rendererId == widget.rendererId)
        .firstOrNull,
  );

  /// The change tells in toasts how it went once the box took the card; this
  /// covers it failing before then, or outright.
  Future<void> _runSoundcardChange(
    SoundcardOption card,
    Future<SoundcardOutcome> Function(SoundcardOption card) run,
  ) async {
    final toasts = ref.read(toastProvider.notifier);
    try {
      await run(card);
    } on BoxActionException catch (e) {
      toasts.show(e.message, isError: true);
    } catch (e) {
      toasts.show('Could not set up ${card.label}: $e', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(rendererSettingsProvider(widget.rendererId));

    final hasEq = state.hasRoomEq;
    final eqFields = state.roomEqFields;
    final sections = rendererDashboardSections(state);
    final subpages = <SettingsSubpage>[
      if (sections.subwoofer.isNotEmpty)
        SettingsSubpage(
          'speakers',
          'Speaker configuration',
          active: _tool == _RendererTool.speakerRouting,
          open: () => _select(
            SettingsDestination.output,
            tool: _RendererTool.speakerRouting,
          ),
        ),
      if (state.conversion != null)
        SettingsSubpage(
          audioConversionPage.id,
          audioConversionPage.title,
          active: _tool == _RendererTool.conversion,
          open: sections.direct
              ? null
              : () => _select(
                  SettingsDestination.output,
                  tool: _RendererTool.conversion,
                ),
        ),
      if (hasEq)
        SettingsSubpage(
          'room-eq',
          'Room EQ',
          active: _tool == _RendererTool.roomEq,
          open: sections.direct
              ? null
              : () => _select(
                  SettingsDestination.output,
                  tool: _RendererTool.roomEq,
                ),
        ),
      for (final section in sections.extra)
        SettingsSubpage(
          'renderer-${section.id}',
          section.title,
          active: _section == section.id,
          open: () => _select(SettingsDestination.output, section: section.id),
        ),
      if (state.outputFields.isNotEmpty)
        SettingsSubpage(
          outputExpertPage.id,
          outputExpertPage.title,
          active: _expertField != null,
          open: () => _select(SettingsDestination.output, expertPath: ''),
        ),
    ];
    final section = state.sections.where((s) => s.id == _section).firstOrNull;
    // The output may have been renamed since the route opened.
    final name =
        state.configuredName ??
        ref.watch(rendererNameProvider(widget.rendererId)) ??
        widget.rendererName;
    final title = _expertField != null
        ? outputExpertPage.title
        : _tool == _RendererTool.conversion
        ? audioConversionPage.title
        : section?.title ?? 'Audio output';
    final content = switch (_tool) {
      _RendererTool.speakerRouting => _speakerRoutingPage(state),
      _RendererTool.roomEq => SettingsScope(
        binding: RendererSettingsBinding(state, _edit),
        child: RoomEqScreen(
          key: _eqKey,
          initialSection: _roomEqSection,
          rendererId: widget.rendererId,
          rendererName: name,
        ),
      ),
      _RendererTool.conversion || null => Material(
        color: KalinkaColors.background,
        child: ConfigurationAppearance(
          child: Actions(
            actions: {
              OpenSpeakerRouting: CallbackAction<OpenSpeakerRouting>(
                onInvoke: (intent) {
                  _select(
                    SettingsDestination.output,
                    tool: _RendererTool.speakerRouting,
                    reveal: intent.crossover ? _crossoverKey : null,
                    fromMenu: false,
                  );
                  return null;
                },
              ),
            },
            child: SafeArea(
              top: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SettingsTopBar(
                    title: title,
                    entryFocus: KeyboardEntryFocus.scope,
                  ),
                  const ConnectionBanner(),
                  if (state.saving) const LinearProgressIndicator(minHeight: 2),
                  Expanded(
                    child: AbsorbPointer(
                      absorbing: state.saving,
                      child: _buildBody(state, sections, eqFields, name),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    };
    // A sound card change that restarts the box takes the output away: the
    // page waits under the restart, as it does under the server's.
    final box = ref.watch(
      restartingBoxesProvider.select(
        (boxes) =>
            boxes.where((b) => b.rendererId == widget.rendererId).firstOrNull,
      ),
    );
    final change = box == null
        ? null
        : ref.read(soundcardChangeProvider(box).notifier);
    final card = change?.card;

    return SettingsWorkspace(
      current: SettingsDestination.output,
      onSelect: _select,
      subpages: subpages,
      rendererOnly: widget.onNavigate == null,
      rendererId: widget.rendererId,
      searchResult: _searchResult,
      rendererName: name,
      child: Builder(
        builder: (navContext) => PendingChangesScope(
          changes: PendingChanges(
            count: state.pendingCount,
            consequence: state.pendingCost.warning,
            busy: state.saving,
            onDiscard: _notifier.discard,
            onApply: _apply,
          ),
          child: SlideInPanel(
            contentEntryFocus: KeyboardEntryFocus.none,
            onClose: widget.onClose,
            handlesBack: box == null || card == null,
            slides: false,
            beforeClose: () async {
              final wide = SettingsNavigation.maybeOf(navContext)!.wide;
              // A child is a selection within Audio output. Only compact
              // navigation needs a Back step to expose its parent.
              if (!wide &&
                  (_tool != null || _section != null || _expertField != null)) {
                await _select(SettingsDestination.output, fromMenu: false);
                return false;
              }
              if (widget.onSectionBack case final back?) {
                back(wide);
                return false;
              }
              if (_returnToOverview && !wide && widget.onNavigate != null) {
                widget.onNavigate!(SettingsDestination.overview);
                return false;
              }
              return _beforeClose(box);
            },
            onCoverageChanged: widget.onCoverageChanged,
            overlays: [
              if (box != null && change != null && card != null)
                SoundcardRestartOverlay(
                  box: box,
                  card: card,
                  afterwards: 'The output comes back by itself.',
                  onKeepWaiting: () => _keepWaiting(box, card),
                  onContinue: change.stopWaiting,
                  continueLabel: 'Continue',
                ),
            ],
            child: SettingsPane(key: _bodyKey, child: content),
          ),
        ),
      ),
    );
  }

  Widget _speakerRoutingPage(RendererSettingsState state) {
    return Material(
      color: KalinkaColors.background,
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            const SettingsTopBar(
              title: 'Speaker configuration',
              entryFocus: KeyboardEntryFocus.scope,
            ),
            const ConnectionBanner(),
            if (state.saving) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: ConfigurationAppearance(
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(
                    settingsFrameInset,
                    16,
                    settingsFrameInset,
                    24,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (state.error != null)
                        _ErrorNote(message: state.error!),
                      SpeakerSetup(
                        fields: state.expertFields,
                        binding: RendererSettingsBinding(state, _edit),
                        saving: state.saving,
                        crossoverKey: _crossoverKey,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(
    RendererSettingsState state,
    RendererDashboardSections sections,
    Set<String> eqFields,
    String name,
  ) {
    final info = ref.watch(
      rendererListProvider.select(
        (s) => s.renderers
            .where((r) => r.rendererId == widget.rendererId)
            .firstOrNull,
      ),
    );
    // Laid out as the dashboard is, so nothing moves once settings arrive.
    Widget withoutSettings(Widget body) => OutputSettingsLayout(
      scrollKey: const PageStorageKey('renderer-index'),
      renderer: info,
      configuredOutput: null,
      shortcutFor: (_) => null,
      identity: RendererSettingsPicker(info: info, name: name),
      settings: Padding(padding: const EdgeInsets.only(top: 24), child: body),
    );
    if (!state.loaded) {
      const waiting = Center(
        child: CircularProgressIndicator(
          strokeWidth: 2,
          valueColor: AlwaysStoppedAnimation(KalinkaColors.accent),
        ),
      );
      final subpage = _tool != null || _section != null || _expertField != null;
      return subpage ? waiting : withoutSettings(waiting);
    }

    final binding = RendererSettingsBinding(state, _edit);

    // Expert: every field the renderer declared, by path, searchable — the
    // same list the server's settings show, pointed at this renderer. No
    // speaker test here; it belongs with the page, not the flat list.
    if (_expertField != null) {
      if (state.outputFields.isEmpty) return _buildLoadFailure(state.error);
      return Column(
        children: [
          if (state.error != null) _ErrorNote(message: state.error!),
          Expanded(
            child: SettingsScope(
              binding: binding,
              child: ExpertFieldList(
                key: ValueKey(_expertField),
                initialQuery: _expertField ?? '',
                fields: state.outputFields,
                binding: binding,
              ),
            ),
          ),
        ],
      );
    }

    void openExpert(String path) =>
        _select(SettingsDestination.output, expertPath: path, fromMenu: false);
    final expertLink = state.outputFields.isEmpty
        ? null
        : SettingsActionRow(
            label: outputExpertPage.title,
            sublabel: 'Search settings for $name by label or key name.',
            onTap: () => openExpert(''),
          );
    if (state.sections.isEmpty && eqFields.isEmpty) {
      // Some outputs expose only expert fields.
      return withoutSettings(
        expertLink != null
            ? SettingsCard(gutter: 0, children: [expertLink])
            : _buildLoadFailure(state.error, info: info, name: name),
      );
    }

    final section = state.sections.where((s) => s.id == _section).firstOrNull;
    final conversion = _tool == _RendererTool.conversion
        ? state.conversion
        : null;
    final cardBox = ref
        .watch(rendererSoundcardBoxProvider(widget.rendererId))
        .value;
    final card = cardBox == null
        ? null
        : ref.watch(soundcardReportProvider(cardBox)).value;
    return SettingsScope(
      binding: binding,
      splitEditableRows: true,
      child: conversion != null
          ? _AudioConversion(
              section: conversion,
              targets: _conversionTargets,
              state: state,
              renderer: ref.watch(
                rendererListProvider.select(
                  (s) => s.renderers
                      .where((r) => r.rendererId == widget.rendererId)
                      .firstOrNull,
                ),
              ),
              error: state.error != null
                  ? _ErrorNote(message: state.error!)
                  : null,
            )
          : section != null
          ? ListView(
              key: PageStorageKey(_section ?? 'renderer-index'),
              padding: const EdgeInsets.symmetric(vertical: 20),
              children: [
                if (state.error != null) _ErrorNote(message: state.error!),
                SchemaSectionRenderer(
                  section: section,
                  isTopLevel: true,
                  showHeading: false,
                  replaced: {
                    ...RendererConfigField.subwooferFields,
                    ...eqFields,
                  },
                  subtitle: section.id == 'renderer'
                      ? _RendererAddressBadge(rendererId: widget.rendererId)
                      : null,
                ),
              ],
            )
          : RendererSettingsDashboard(
              error: state.error != null
                  ? _ErrorNote(message: state.error!)
                  : null,
              state: state,
              rendererId: widget.rendererId,
              rendererName: name,
              onSection: (section) => _select(
                SettingsDestination.output,
                section: section,
                fromMenu: false,
              ),
              onConversion: (path) => _select(
                SettingsDestination.output,
                tool: _RendererTool.conversion,
                reveal: state.values.containsKey(path)
                    ? _conversionTargets[path]
                    : null,
                fromMenu: false,
              ),
              roomEqFields: eqFields,
              sections: sections,
              firPath: RoomEqScreen.firPath,
              onRoomEq: (section) => _select(
                SettingsDestination.output,
                tool: _RendererTool.roomEq,
                roomEqSection: section,
                fromMenu: false,
              ),
              expertLink: expertLink,
              onExpertField: openExpert,
              onSpeakerTest: () => showKalinkaDialog<void>(
                context: context,
                builder: (_) => SpeakerTestDialog(
                  targetName: name,
                  playTone: (channel) => ref
                      .read(kalinkaProxyProvider)
                      .testTone(channel, rendererId: widget.rendererId),
                ),
              ),
              soundcard: card != null && cardBox != null
                  ? SoundcardRow(
                      box: cardBox,
                      report: card,
                      host: _soundcardHost,
                    )
                  : null,
            ),
    );
  }

  Widget _buildLoadFailure(String? error, {RendererInfo? info, String? name}) {
    final outdated = info != null && info.isConnected && !info.compatible;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.speaker_outlined,
              color: KalinkaColors.textSecondary,
              size: 32,
            ),
            const SizedBox(height: 12),
            Text(
              outdated
                  ? 'Needs an upgrade'
                  : error == null
                  ? 'No settings to show'
                  : 'Couldn’t load settings',
              style: KalinkaTextStyles.cardTitle,
            ),
            const SizedBox(height: 8),
            Text(
              outdated
                  ? 'This output’s version does not work with your server’s.'
                  : error ?? 'This output reports no settings of its own.',
              textAlign: TextAlign.center,
              style: KalinkaTextStyles.trayRowSublabel,
            ),
            if (outdated && info.updateAvailable) ...[
              const SizedBox(height: 16),
              KalinkaButton(
                label: 'Upgrade',
                variant: KalinkaButtonVariant.accent,
                size: KalinkaButtonSize.compact,
                onTap: () => offerRendererUpgrade(
                  Navigator.of(context),
                  ref.read(kalinkaProxyProvider),
                  rendererId: info.rendererId,
                  rendererName: name ?? info.friendlyName,
                  blocked: true,
                  say: ref.read(toastProvider.notifier).show,
                ),
              ),
            ] else if (error != null) ...[
              const SizedBox(height: 16),
              KalinkaButton(
                label: 'Retry',
                variant: KalinkaButtonVariant.accent,
                size: KalinkaButtonSize.compact,
                onTap: _notifier.load,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The staged [paths] as the leave dialog lists them: each setting by its
/// label, with the section that shows it.
List<PendingChangeItem> describeRendererChanges(
  RendererSettingsState state,
  Iterable<String> paths,
) {
  String? whereIs(List<SectionSpec> sections, String path) {
    for (final section in sections) {
      if (whereIs(section.sections, path) case final inner?) return inner;
      if (section.fields.any((f) => f.path == path)) return section.title;
    }
    return null;
  }

  return [
    for (final path in paths)
      PendingChangeItem(
        state.expertFields.where((f) => f.path == path).firstOrNull?.label ??
            path,
        where: whereIs(state.sections, path),
      ),
  ];
}

/// `host · vX.Y` under the RENDERER section title, from the same list the
/// renderer switcher shows.
class _RendererAddressBadge extends ConsumerWidget {
  final String rendererId;
  const _RendererAddressBadge({required this.rendererId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final info = ref.watch(
      rendererListProvider.select(
        (s) => s.renderers.where((r) => r.rendererId == rendererId).firstOrNull,
      ),
    );
    if (info == null) return const SizedBox.shrink();
    final parts = <String>[
      if (info.hostname.isNotEmpty) info.hostname,
      if (info.softwareVersion.isNotEmpty) 'v${info.softwareVersion}',
    ];
    if (parts.isEmpty) return const SizedBox.shrink();
    return Text(
      parts.join(' · '),
      style: KalinkaTextStyles.trayRowSublabel.copyWith(
        fontSize: KalinkaTypography.baseSize + 1,
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}

class _AudioConversion extends StatelessWidget {
  final SectionSpec section;

  /// The settings steps of the signal path lead to, by path.
  final Map<String, GlobalKey<SettingsJumpTargetState>> targets;
  final RendererSettingsState state;
  final RendererInfo? renderer;
  final Widget? error;

  const _AudioConversion({
    required this.section,
    required this.targets,
    required this.state,
    required this.renderer,
    this.error,
  });

  VoidCallback? _shortcutFor(String kind) {
    final path = conversionStageFields[kind];
    return section.fields.any((f) => f.path == path)
        ? () => targets[path]?.currentState?.reveal()
        : null;
  }

  @override
  Widget build(BuildContext context) {
    final groups = <(String?, List<FieldSpec>)>[];
    for (final field in section.fields) {
      if (groups.isEmpty || field.heading != null) {
        groups.add((field.heading, []));
      }
      groups.last.$2.add(field);
    }
    return OutputSettingsLayout(
      scrollKey: const PageStorageKey('audio-conversion'),
      renderer: renderer,
      configuredOutput: state.optionLabel('output.device'),
      shortcutFor: _shortcutFor,
      error: error,
      settings: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (title, fields) in groups)
            SettingsGroup(
              title: title,
              rows: [
                for (final field in fields)
                  if (targets[field.path] case final target?)
                    SettingsJumpTarget(
                      key: target,
                      child: SchemaFieldRenderer(
                        key: ValueKey(field.path),
                        field: field,
                      ),
                    )
                  else
                    SchemaFieldRenderer(
                      key: ValueKey(field.path),
                      field: field,
                    ),
              ],
            ),
        ],
      ),
    );
  }
}

/// Amber inline note for a save the renderer partly refused. Distinct from the
/// full-page failure: the page still holds good content.
class _ErrorNote extends StatelessWidget {
  final String message;
  const _ErrorNote({required this.message});

  @override
  Widget build(BuildContext context) {
    final inset = ConfigurationAppearance.sideInset(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(inset, 16, inset, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.warning_rounded,
            size: 15,
            color: KalinkaColors.statusPendingLight,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: KalinkaTextStyles.trayRowSublabel.copyWith(
                color: KalinkaColors.statusPendingLight,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
