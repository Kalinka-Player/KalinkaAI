import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart'
    show FlexParentData, RenderFlex, SliverConstraints;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'settings_search_anchor.dart';
import '../data_model/data_model.dart';
import '../data_model/presentation_schema.dart';
import '../data_model/renderer_config.dart';
import '../data_model/settings_destination.dart'
    show audioConversionPage, outputToEdit;
import '../providers/app_state_provider.dart';
import '../providers/bit_perfect_provider.dart';
import '../providers/renderer_provider.dart';
import '../providers/renderer_dashboard_sections.dart';
import '../providers/renderer_settings_provider.dart';
import '../providers/source_modules_provider.dart';
import '../theme/app_theme.dart';
import 'audio_signal_path.dart';
import 'kalinka_button.dart';
import 'kalinka_dialog.dart' show showKalinkaDialog;
import 'playback_chain_diagram.dart';
import 'renderer_name_dialog.dart';
import 'output_settings_dropdown.dart';
import 'renderer_status.dart';
import 'configuration_appearance.dart';
import 'room_eq/eq_card.dart';
import 'settings_controls/settings_jump_target.dart';
import 'settings_controls/settings_action_row.dart';
import 'settings_controls/settings_card.dart';
import 'settings_controls/settings_rename_row.dart';
import 'settings_controls/settings_row.dart';
import 'settings_controls/settings_section.dart';
import 'settings_renderer.dart';
import 'speaker_routing.dart';

/// The setting on Audio conversion each of its steps leads to; null leads to
/// the page as a whole.
const conversionStageFields = <String, String?>{
  '${conversionStagePrefix}dsd_to_pcm': 'core.transcoder.dsd_pcm_rate',
  '${conversionStagePrefix}dsd_gain': 'core.transcoder.dsd_gain_db',
  '${conversionStagePrefix}resample': 'core.transcoder.sample_rate',
  '${conversionStagePrefix}encode': 'core.transcoder.format',
  '${conversionStagePrefix}sent': null,
};

/// Groups fields from the selected renderer. A renderer with a different
/// schema can still expose its own sections through the full section editor.
class RendererSettingsDashboard extends ConsumerStatefulWidget {
  final RendererSettingsState state;
  final String rendererId, rendererName, firPath;
  final Set<String> roomEqFields;
  final RendererDashboardSections sections;
  final ValueChanged<String> onSection;

  /// Opens Audio conversion, at one of its settings when given its path.
  final ValueChanged<String?> onConversion;
  final ValueChanged<RoomEqSection?> onRoomEq;
  final ValueChanged<String> onExpertField;
  final Widget? expertLink;
  final VoidCallback onSpeakerTest;
  final Widget? soundcard;
  final Widget? error;

  const RendererSettingsDashboard({
    super.key,
    required this.state,
    required this.rendererId,
    required this.rendererName,
    required this.onSection,
    required this.onConversion,
    required this.roomEqFields,
    required this.sections,
    required this.firPath,
    required this.onRoomEq,
    required this.onExpertField,
    required this.expertLink,
    required this.onSpeakerTest,
    this.soundcard,
    this.error,
  });

  @override
  ConsumerState<RendererSettingsDashboard> createState() =>
      _RendererSettingsDashboardState();
}

class _RendererSettingsDashboardState
    extends ConsumerState<RendererSettingsDashboard> {
  final _targets = <String, GlobalKey<SettingsJumpTargetState>>{};

  static const _offInDirect = 'Off while Direct output is on';

  static const _stageFields = <String, List<String>>{
    'output': ['output.device', 'output.driver'],
    'software_volume': ['output.volume_mode'],
    'replaygain': ['core.output.replaygain'],
    'sample_rate_change': ['output.sample_rate'],
    'dsd_to_pcm': [
      'output.dsd_pcm_rate',
      'output.dsd_filter',
      'output.dsd_mode',
    ],
    'dsd_native': ['output.dsd_mode'],
    'dop': ['output.dsd_mode'],
    'dsd_gain': ['output.dsd_gain_db'],
  };

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final rendererId = widget.rendererId;
    final roomEqFields = widget.roomEqFields;
    final firPath = widget.firPath;
    final info = ref.watch(
      rendererListProvider.select(
        (s) => s.renderers.where((r) => r.rendererId == rendererId).firstOrNull,
      ),
    );
    final (
      :subwoofer,
      :available,
      :nameField,
      :output,
      :inlineOutput,
      :limits,
      :devices,
      :processing,
      :connected,
      :volume,
      :direct,
      :extra,
    ) = widget.sections;
    final hasPeq = state.values.containsKey('dsp.profile');
    final hasFir = state.values.containsKey(firPath);
    final writable = {
      for (final f in state.expertFields)
        if (!f.readonly) f.path,
    };
    final inlinePaths = {
      for (final f in [
        ...?available['dsd'],
        ...?available['core.output'],
        if (inlineOutput) ...output,
      ])
        if (writable.contains(f.path)) f.path,
    };
    final targetPaths = _stageFields.values.expand((paths) => paths).toSet();
    Widget target(String path, Widget child) => SettingsJumpTarget(
      key: _targets.putIfAbsent(
        path,
        () => GlobalKey<SettingsJumpTargetState>(),
      ),
      child: child,
    );
    Widget field(FieldSpec f) {
      final row = SchemaFieldRenderer(key: ValueKey(f.path), field: f);
      return targetPaths.contains(f.path) && inlinePaths.contains(f.path)
          ? target(f.path, row)
          : row;
    }

    VoidCallback? shortcutFor(String kind) {
      if ((kind == speakerCrossoverStage || kind == speakerMappingStage) &&
          subwoofer.any((f) => !f.readonly)) {
        return Actions.handler(
          context,
          OpenSpeakerRouting(crossover: kind == speakerCrossoverStage),
        );
      }
      if (conversionStageFields.containsKey(kind)) {
        return state.conversion == null || direct
            ? null
            : () => widget.onConversion(conversionStageFields[kind]);
      }
      final section = switch (kind) {
        'peq'
            when hasPeq &&
                (writable.contains('dsp.profile') ||
                    writable.contains('dsp.enabled')) =>
          RoomEqSection.bands,
        'preamp'
            when writable.contains('dsp.preamp_enabled') ||
                writable.contains('dsp.preamp') ||
                writable.contains('dsp.preamp_db') =>
          RoomEqSection.preamp,
        'fir' when hasFir && writable.contains(firPath) => RoomEqSection.fir,
        _ => null,
      };
      if (section != null) return () => widget.onRoomEq(section);
      final candidates = _stageFields[kind];
      if (candidates == null) return null;
      final path = candidates.where(inlinePaths.contains).firstOrNull;
      if (path != null) return () => _targets[path]?.currentState?.reveal();
      if (kind == 'output' && widget.soundcard != null) {
        return () => _targets['soundcard']?.currentState?.reveal();
      }
      final expert = candidates.where(writable.contains).firstOrNull;
      return expert == null ? null : () => widget.onExpertField(expert);
    }

    final audioRows = <Widget>[
      if (widget.soundcard case final card?) target('soundcard', card),
      for (final f in devices) field(f),
      if (limits.isNotEmpty)
        SettingsSearchAnchor(
          'Output limits',
          child: _OutputLimits(fields: limits, values: state.values),
        ),
      if (subwoofer.isNotEmpty)
        const SpeakerRoutingLink(key: ValueKey(RendererConfigField.speakerMap)),
    ];
    return OutputSettingsLayout(
      scrollKey: const PageStorageKey('renderer-index'),
      renderer: info,
      configuredOutput:
          widget.state.optionLabel('output.device') ??
          widget.state.optionLabel('output.driver'),
      shortcutFor: shortcutFor,
      error: widget.error,
      identity: RendererSettingsPicker(
        info: info,
        name: widget.rendererName,
        device: info?.audioBackend.isNotEmpty == true
            ? widget.state.optionLabel('output.device')
            : null,
        onRename: nameField == null
            ? null
            : () => showKalinkaDialog<void>(
                context: context,
                builder: (_) => RendererNameDialog(
                  rendererId: rendererId,
                  field: nameField,
                ),
              ),
      ),
      settings: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (audioRows.isNotEmpty)
            SettingsGroup(title: 'Device & speakers', rows: audioRows),
          if (roomEqFields.isNotEmpty ||
              processing.isNotEmpty ||
              state.conversion != null)
            SettingsGroup(
              title: 'Sound processing',
              rows: [
                ...processing.map(field),
                if (state.conversion != null)
                  SettingsActionRow(
                    label: audioConversionPage.title,
                    leading: Icons.sync_alt_rounded,
                    sublabel: direct
                        ? _offInDirect
                        : [
                            ?state.optionLabel('core.transcoder.mode'),
                            if (state.values['core.transcoder.mode'] ==
                                'enabled')
                              ?state.optionLabel('core.transcoder.format'),
                          ].join('  ·  '),
                    onTap: direct ? null : () => widget.onConversion(null),
                  ),
                if (roomEqFields.isNotEmpty)
                  SettingsActionRow(
                    label: 'Room EQ',
                    leading: Icons.equalizer_rounded,
                    sublabel: [
                      if (direct) _offInDirect,
                      if (!direct && state.values['dsp.bypass'] == true)
                        'DSP bypassed',
                      if (!hasPeq && !hasFir && state.hasHeadroom) 'Headroom',
                      if (!direct && hasPeq)
                        switch ((
                          state.values['dsp.bypass'],
                          state.values['dsp.enabled'],
                        )) {
                          (true, _) => 'Parametric EQ',
                          (_, true) => 'Parametric EQ on',
                          (_, false) => 'Parametric EQ off',
                          _ => 'Parametric EQ',
                        },
                      if (!direct && hasFir)
                        switch (widget.state.optionLabel(firPath)) {
                          final name? => 'FIR · $name',
                          null => 'FIR convolution',
                        },
                    ].join('  ·  '),
                    onTap: direct ? null : () => widget.onRoomEq(null),
                  ),
              ],
            ),
          if (available['dsd'] case final dsd? when dsd.isNotEmpty)
            SettingsGroup(title: 'DSD', rows: dsd.map(field).toList()),
          if (volume.isNotEmpty)
            SettingsGroup(title: 'Volume', rows: volume.map(field).toList()),
          if (connected.isNotEmpty)
            SettingsGroup(
              title: 'Connected device',
              rows: connected.map(field).toList(),
            ),
          if (extra.isNotEmpty)
            SettingsGroup(
              title: 'Renderer settings',
              rows: [
                for (final s in extra)
                  SettingsActionRow(
                    label: s.title,
                    sublabel: available[s.id]!
                        .take(3)
                        .map((f) => f.label)
                        .join(' · '),
                    onTap: () => widget.onSection(s.id),
                  ),
              ],
            ),
          SettingsGroup(
            title: 'Tools',
            rows: [
              SettingsRow(
                label: 'Speaker test',
                sublabel: state.hasPendingChanges
                    ? 'Apply your changes first to test this output.'
                    : 'Play a tone through the left and right channels.',
                control: KalinkaButton(
                  label: 'Test',
                  leading: const Icon(Icons.play_arrow_rounded, size: 18),
                  variant: KalinkaButtonVariant.neutral,
                  size: KalinkaButtonSize.compact,
                  enabled: !state.hasPendingChanges,
                  onTap: widget.onSpeakerTest,
                ),
              ),
              ?widget.expertLink,
            ],
          ),
        ],
      ),
    );
  }
}

class _OutputLimits extends StatelessWidget {
  final List<FieldSpec> fields;
  final Map<String, dynamic> values;
  const _OutputLimits({required this.fields, required this.values});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Text('Output limits', style: KalinkaTextStyles.trayRowSublabel),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final f in fields)
              if (values[f.path]?.toString().isNotEmpty == true)
                Tooltip(
                  message: f.label,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: KalinkaColors.surfaceElevated,
                      border: Border.all(color: KalinkaColors.borderSubtle),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      child: Text(
                        f.path == RendererConfigField.channelCounts
                            ? '${values[f.path]} channels'
                            : values[f.path].toString(),
                        style: KalinkaTextStyles.trayRowSublabel,
                      ),
                    ),
                  ),
                ),
          ],
        ),
      ],
    ),
  );
}

/// Names the output these settings belong to, and leads to another's.
class RendererSettingsPicker extends StatelessWidget {
  final RendererInfo? info;
  final String name;
  final String? device;
  final VoidCallback? onRename;

  const RendererSettingsPicker({
    super.key,
    required this.info,
    required this.name,
    this.device,
    this.onRename,
  });

  @override
  Widget build(BuildContext context) {
    final renderer = info;
    final browser = renderer?.kind == 'web';
    final details = [
      if (renderer != null && renderer.audioBackend.isNotEmpty)
        renderer.audioBackend.toUpperCase(),
      if (device?.isNotEmpty == true) device!,
      if (renderer != null && renderer.hostname.isNotEmpty) renderer.hostname,
      if (renderer != null && renderer.softwareVersion.isNotEmpty)
        'v${renderer.softwareVersion}',
    ];
    final icon = Icon(
      browser ? Icons.web_asset_rounded : Icons.speaker_outlined,
      size: 26,
      color: KalinkaColors.textPrimary,
    );
    final picker = Semantics(
      button: true,
      label: outputToEdit,
      child: Row(
        children: [
          if (details.isEmpty)
            icon
          else
            Tooltip(message: details.join(' · '), child: icon),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        name,
                        style: KalinkaTextStyles.settingsPageTitle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    const Icon(
                      Icons.keyboard_arrow_down_rounded,
                      color: KalinkaColors.textSecondary,
                      size: 20,
                    ),
                  ],
                ),
                if (renderer != null) ...[
                  const SizedBox(height: 3),
                  RendererStatus(renderer),
                ],
              ],
            ),
          ),
        ],
      ),
    );
    // The highlight surrounds both actions, while the icon and the end of
    // Rename stay on the same edges as the cards below.
    const padding = 12.0;
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: ConfigurationAppearance.gutter(context) - padding,
      ),
      child: SettingsSearchAnchor(
        outputToEdit,
        radius: 11,
        child: OutputSettingsDropdown(
          child: Padding(
            padding: const EdgeInsets.all(padding),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: SettingsRenameRow(
                tooltip: 'Edit renderer name',
                onRename: onRename,
                child: picker,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

const _headingPadding = EdgeInsets.only(top: 20, bottom: 12);

/// A titled card of rows in an [OutputSettingsLayout].
class SettingsGroup extends StatelessWidget {
  final String? title;
  final List<Widget> rows;
  const SettingsGroup({super.key, this.title, required this.rows});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (title case final title?)
        Padding(
          padding: _headingPadding,
          child: Semantics(
            header: true,
            child: SettingsSearchAnchor.heading(
              title,
              child: Text(title, style: KalinkaTextStyles.settingsHeading),
            ),
          ),
        )
      else
        SizedBox(height: _headingPadding.top),
      SettingsCard(gutter: 0, children: rows),
    ],
  );
}

/// An output's settings with its signal path, beside them where there is room.
class OutputSettingsLayout extends ConsumerWidget {
  /// Keeps the scroll position.
  final PageStorageKey<String> scrollKey;
  final RendererInfo? renderer;
  final String? configuredOutput;
  final Widget? error;
  final VoidCallback? Function(String kind) shortcutFor;
  final Widget? identity;
  final Widget settings;

  const OutputSettingsLayout({
    super.key,
    required this.scrollKey,
    required this.renderer,
    required this.configuredOutput,
    required this.shortcutFor,
    this.error,
    this.identity,
    required this.settings,
  });

  List<SignalStage> _stages(WidgetRef ref) {
    final info = renderer;
    if (info == null || !info.active || !info.isConnected) return const [];
    final current = ref.watch(
      playQueueStateStoreProvider.select((s) => s.currentRendererId),
    );
    if (current != null && current != info.rendererId) {
      return const [];
    }
    // A position update alone does not change any signal path stages.
    ref.watch(
      playerStateProvider.select(
        (s) => (
          s.currentTrack?.id,
          s.state,
          s.audioInfo,
          s.transcoded,
          s.mimeType,
          s.audioCodec,
        ),
      ),
    );
    final playback = ref.read(playerStateProvider);
    final track = playback.currentTrack;
    if (track == null ||
        playback.state == PlayerStateType.stopped ||
        playback.state == PlayerStateType.error) {
      return [
        (
          kind: 'source',
          label: 'Source',
          detail: switch (playback.state) {
            PlayerStateType.stopped => 'No track playing',
            PlayerStateType.error => 'Playback error',
            _ => 'Waiting for track details',
          },
          icon: Icons.library_music_outlined,
          bitPerfect: null,
        ),
        (
          kind: 'output',
          label: 'Configured output',
          detail: configuredOutput ?? info.friendlyName,
          icon: Icons.speaker_outlined,
          bitPerfect: null,
        ),
      ];
    }
    final sourceId = sourceOfId(track.id);
    return signalStages(
      playback,
      ref.watch(volumeStateProvider),
      source: ref.watch(
        sourceDisplayInfoProvider.select((m) => m[sourceId]?.title),
      ),
      inBrowser: ref.watch(playsInBrowserProvider),
      bitPerfect: ref.watch(bitPerfectProvider),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stages = _stages(ref);
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    final inset = ConfigurationAppearance.gutter(context);
    final chain = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: _headingPadding,
          child: SettingsSearchAnchor.heading(
            'Signal path',
            child: Semantics(
              header: true,
              child: Text(
                'Signal path',
                style: KalinkaTextStyles.settingsHeading.copyWith(fontSize: 18),
              ),
            ),
          ),
        ),
        PlaybackChainDiagram(
          stages: stages,
          vertical: true,
          shortcutFor: shortcutFor,
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, box) {
        final availableWidth = box.maxWidth - 2 * inset;
        final rail =
            (availableWidth * .29).clamp(184.0, 250.0) * math.max(1, scale);
        final gap = (availableWidth * .05).clamp(24.0, 44.0);
        final beside =
            stages.isNotEmpty && availableWidth - rail - gap >= 360 * scale;
        final showRail =
            beside && box.hasBoundedHeight && box.maxHeight > 360 * scale;
        // Keep the controls and diagram out of the scroll-driven builder.
        final columns = [
          Expanded(child: RepaintBoundary(child: settings)),
          if (showRail)
            Padding(
              padding: EdgeInsets.only(left: gap),
              child: SizedBox(
                width: rail,
                child: RepaintBoundary(child: chain),
              ),
            ),
        ];
        // Without a rail there is nothing to position as the user scrolls.
        // Retain the same element structure across resizes for active editors.
        final compact = showRail
            ? null
            : SliverToBoxAdapter(child: _OutputColumns(children: columns));
        return CustomScrollView(
          key: scrollKey,
          slivers: [
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ?error,
                  if (identity != null)
                    Padding(
                      padding: EdgeInsets.only(
                        top: 4,
                        right: showRail ? rail + gap : 0,
                      ),
                      child: identity,
                    ),
                  if (stages.isNotEmpty && !showRail)
                    Padding(
                      padding: EdgeInsets.fromLTRB(inset, 4, inset, 0),
                      child: SettingsSearchAnchor(
                        'Signal path',
                        radius: 11,
                        child: SettingsSection(
                          key: PageStorageKey(
                            'signal-path-${renderer?.rendererId}',
                          ),
                          title: 'Signal path',
                          summary: stages.last.detail,
                          showTopBorder: false,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(
                              kSettingsGutter,
                              0,
                              kSettingsGutter,
                              12,
                            ),
                            child: PlaybackChainDiagram(
                              stages: stages,
                              vertical: false,
                              shortcutFor: shortcutFor,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(inset, 0, inset, 32),
              sliver: SliverLayoutBuilder(
                builder: (context, viewport) =>
                    compact ??
                    SliverToBoxAdapter(
                      child: _OutputColumns(
                        viewport: viewport,
                        children: columns,
                      ),
                    ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The sliver's offset starts at zero below the dynamically sized picker.
/// Keep the rail inside the settings column's vertical extent, including for
/// hit testing, accessibility and keyboard navigation.
class _OutputColumns extends MultiChildRenderObjectWidget {
  const _OutputColumns({this.viewport, required super.children});

  final SliverConstraints? viewport;

  @override
  _RenderOutputColumns createRenderObject(BuildContext context) =>
      _RenderOutputColumns(viewport, Directionality.of(context));

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderOutputColumns renderObject,
  ) {
    renderObject
      ..textDirection = Directionality.of(context)
      ..viewport = viewport;
  }
}

/// A rail taller than the viewport first scrolls as far as its nearer end, so
/// that every step can be reached from anywhere on the page.
class _RenderOutputColumns extends RenderFlex {
  _RenderOutputColumns(this._viewport, TextDirection direction)
    : super(
        textDirection: direction,
        crossAxisAlignment: CrossAxisAlignment.start,
      );

  SliverConstraints? _viewport;
  bool _canPin = false;

  /// How much of the rail is above the viewport, and the scroll offset then.
  double _hidden = 0, _scrolled = 0;
  set viewport(SliverConstraints? value) {
    final previous = _viewport;
    _viewport = value;
    if (previous?.viewportMainAxisExtent != value?.viewportMainAxisExtent ||
        (_canPin && previous?.scrollOffset != value?.scrollOffset)) {
      markNeedsLayout();
    }
  }

  @override
  void performLayout() {
    super.performLayout();
    final viewport = _viewport;
    _canPin = false;
    if (viewport == null || childCount < 2) return;
    final rail = lastChild!;
    _canPin = true;
    final scroll = viewport.scrollOffset;
    final excess = math.max(
      0.0,
      rail.size.height - viewport.viewportMainAxisExtent,
    );
    _hidden = (_hidden + scroll - _scrolled).clamp(
      0.0,
      math.min(excess, scroll),
    );
    _scrolled = scroll;
    final data = rail.parentData! as FlexParentData;
    final offset = math.min(scroll - _hidden, size.height - rail.size.height);
    data.offset = Offset(data.offset.dx, offset);
  }
}
