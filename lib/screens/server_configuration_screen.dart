import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../widgets/settings_search_anchor.dart';
import '../widgets/settings_navigation.dart';
import '../data_model/configuration_sections.dart';
import '../data_model/presentation_schema.dart';
import '../providers/app_update_provider.dart';
import '../providers/connection_settings_provider.dart';
import '../providers/release_notes_provider.dart';
import '../providers/server_info_provider.dart';
import '../providers/server_update_provider.dart';
import '../providers/settings_provider.dart';
import '../theme/app_theme.dart';
import '../theme/field_decoration.dart';
import '../utils/wasm_renderer_preference.dart';
import '../utils/web_build_target.dart';
import '../widgets/box_section.dart';
import '../widgets/configuration_appearance.dart';
import '../widgets/kalinka_button.dart';
import '../widgets/kalinka_dialog.dart';
import '../widgets/log_export_dialog.dart';
import '../widgets/problem_report_form.dart';
import '../widgets/kalinka_bottom_sheet.dart';
import '../widgets/release_notes_dialog.dart';
import '../widgets/server_update_banner.dart';
import '../widgets/software_update_row.dart';
import '../widgets/settings_controls/settings_action_row.dart';
import '../widgets/settings_controls/settings_binding.dart';
import '../widgets/settings_controls/settings_card.dart';
import '../widgets/settings_controls/issue_notes.dart';
import '../widgets/settings_controls/settings_rename_row.dart';
import '../widgets/settings_controls/settings_row.dart';
import '../widgets/settings_controls/settings_toggle.dart';
import '../widgets/settings_renderer.dart';
import '../widgets/keyboard/app_keyboard_navigation.dart';

/// Each destination renders its own controls. All use the same staged server
/// values, including the storage options above the live drive listing.
class ServerSettingsBody extends ConsumerWidget {
  final SettingsDestination section;
  final VoidCallback onRestart;
  final VoidCallback onReport;

  const ServerSettingsBody({
    super.key,
    required this.section,
    required this.onRestart,
    required this.onReport,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final sections = ref.watch(configurationSectionsProvider);
    final group = switch (section) {
      SettingsDestination.queue => sections.queue,
      SettingsDestination.drives => sections.storage,
      SettingsDestination.server => sections.server,
      _ => const <SectionSpec>[],
    };
    final general = section == SettingsDestination.server;
    final app = general ? ref.watch(appUpdateProvider).value : null;
    final update = general ? ref.watch(serverUpdateProvider).value : null;
    final hasNotes =
        general && ref.watch(releaseNotesProvider).value?.isNotEmpty == true;
    final showUpdate =
        update != null && (!update.updateAvailable || update.upgradeSupported);
    if (section == SettingsDestination.drives && group.isEmpty) {
      return const SizedBox.shrink();
    }
    Widget heading(String title, {bool updateAvailable = false}) => Padding(
      padding: ConfigurationAppearance.sectionPadding(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: SettingsSearchAnchor.heading(
              title,
              child: Text(title, style: KalinkaTextStyles.settingsHeading),
            ),
          ),
          if (updateAvailable) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                const Icon(
                  Icons.circle,
                  size: 8,
                  color: KalinkaColors.statusPending,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Update available',
                    style: KalinkaTextStyles.trayRowSublabel,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );

    return SettingsScope(
      binding: ServerSettingsBinding(
        settings,
        ref.read(settingsProvider.notifier),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (section == SettingsDestination.support) ...[
            heading('Troubleshooting'),
            SettingsCard(
              children: [
                SettingsActionRow(
                  label: 'Report a problem',
                  sublabel:
                      'Review a draft before opening a public issue on GitHub.',
                  leading: Icons.bug_report_outlined,
                  onTap: onReport,
                ),
                SettingsActionRow(
                  label: 'Export recent logs',
                  sublabel: 'Save server logs as a ZIP on your device.',
                  leading: Icons.description_outlined,
                  onTap: () => showKalinkaDialog<void>(
                    context: context,
                    builder: (_) => const LogExportDialog(),
                  ),
                ),
              ],
            ),
            heading('Resources'),
            SettingsCard(
              children: [
                _resource(
                  context,
                  'Documentation',
                  Icons.menu_book_outlined,
                  'https://kalinkaplayer.com/docs/',
                ),
                _resource(
                  context,
                  'Known app issues',
                  Icons.devices_outlined,
                  'https://github.com/Kalinka-Player/KalinkaAI/issues',
                ),
                _resource(
                  context,
                  'Known server issues',
                  Icons.dns_outlined,
                  'https://github.com/Kalinka-Player/KalinkaPlayer/issues',
                ),
              ],
            ),
          ] else if (!general)
            const SizedBox(height: 20),
          if (general) ...[
            heading('Streamer details'),
            _ServerSummary(
              nameField: settings.isLoading ? null : sections.serviceName,
              details: sections.details,
            ),
            if (settings.isLoading)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (settings.schema == null)
              Padding(
                padding: EdgeInsets.all(
                  ConfigurationAppearance.gutter(context),
                ),
                child: Column(
                  children: [
                    Text(
                      'Could not load the player settings. Check that your player is connected and try again.',
                      style: KalinkaTextStyles.trayRowSublabel,
                    ),
                    const SizedBox(height: 12),
                    KalinkaButton(
                      label: 'Retry',
                      onTap: () =>
                          ref.read(settingsProvider.notifier).loadConfig(),
                    ),
                  ],
                ),
              )
            else ...[
              for (final banner in sections.banners)
                SchemaBanner(banner: banner),
            ],
            const SettingsSearchAnchor(
              'Time zone',
              child: StreamerTimezoneCard(),
            ),
          ],
          if (!settings.isLoading)
            for (final item in group)
              SchemaSectionRenderer(
                section: item,
                isTopLevel: true,
                showHeading:
                    section != SettingsDestination.queue || group.length > 1,
                showServerUpdate: false,
              ),
          if (general &&
              (app != null ||
                  sections.updates.isNotEmpty ||
                  showUpdate ||
                  hasNotes)) ...[
            heading(
              'Software updates',
              updateAvailable:
                  app != null || (showUpdate && update.updateAvailable),
            ),
            SettingsCard(
              key: const ValueKey('server-software-updates'),
              children: [
                if (app != null) SoftwareUpdateRow.app(app, ref),
                if (showUpdate) const ServerUpdateBanner(embedded: true),
                if (hasNotes)
                  SettingsActionRow(
                    label: 'Release notes',
                    sublabel: 'What changed in the latest releases.',
                    trailing: null,
                    onTap: () => showKalinkaDialog<void>(
                      context: context,
                      builder: (_) => const ReleaseNotesDialog(),
                    ),
                  ),
                for (final field in sections.updates)
                  _AutomaticUpdates(field: field),
              ],
            ),
          ],
          if (section == SettingsDestination.power) ...[
            SettingsCard(
              children: [
                SettingsActionRow(
                  label: 'Restart Kalinka',
                  sublabel:
                      'Restarts the player software. Music will stop briefly.',
                  leading: Icons.restart_alt,
                  trailing: null,
                  onTap: onRestart,
                ),
              ],
            ),
            const BoxSection(),
          ],
          if (general) ...[
            heading('Diagnostics'),
            SettingsCard(
              children: [
                SettingsActionRow(
                  label: 'Download server logs',
                  sublabel: 'Save a ZIP to review privately on your device.',
                  leading: Icons.description_outlined,
                  trailing: null,
                  onTap: () => showKalinkaDialog<void>(
                    context: context,
                    builder: (_) => const LogExportDialog(),
                  ),
                ),
                ?StreamerDashboardRow.forDevice(ref),
                if (kIsWeb) const _UseWebAssemblyRow(),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _resource(
    BuildContext context,
    String label,
    IconData icon,
    String url,
  ) => SettingsActionRow(
    label: label,
    leading: icon,
    trailing: Icons.open_in_new,
    onTap: () async {
      if (await openSupportLink(Uri.parse(url)) || !context.mounted) return;
      showKalinkaDialog<void>(
        context: context,
        builder: (_) => KalinkaDialog(
          side: KalinkaDialogSide.browsing,
          title: label,
          message:
              'Could not open a browser. Visit this link on another device.',
          showCloseButton: true,
          content: SelectableText(url, style: KalinkaTextStyles.dialogBody),
        ),
      );
    },
  );
}

/// WebAssembly (skwasm) renderer, on by default; off falls back to the
/// JavaScript (CanvasKit) one, for browsers where skwasm still has
/// rendering quirks. The choice is fixed for a page load, so flipping it
/// reloads the page.
class _UseWebAssemblyRow extends StatelessWidget {
  const _UseWebAssemblyRow();

  @override
  Widget build(BuildContext context) {
    return SettingsRow(
      label: 'Use WebAssembly',
      sublabel:
          'Faster rendering engine, with the occasional visual glitch. '
          'Turn off to use JavaScript instead. Reloads the page.',
      status: compiledToWasm
          ? 'Currently running **WebAssembly** (skwasm).'
          : 'Currently running **JavaScript** (CanvasKit).',
      control: SettingsToggle(
        value: useWasmPreference,
        onChanged: setUseWasmPreference,
      ),
    );
  }
}

class _ServerSummary extends ConsumerWidget {
  final FieldSpec? nameField;
  final List<FieldSpec> details;
  const _ServerSummary({required this.nameField, required this.details});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final connection = ref.watch(connectionSettingsProvider);
    final info = ref.watch(serverInfoProvider);
    final binding = SettingsScope.of(context);
    final field = nameField;
    final fallback = connection.name == 'Unknown' || connection.name.isEmpty
        ? 'Kalinka server'
        : connection.name;
    final value =
        (binding.effectiveValue(ConfigurationSections.namePath) ??
                field?.defaultValue ??
                fallback)
            .toString();
    final editable = field != null && !field.readonly;
    return SettingsCard(
      key: const ValueKey('server-summary'),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _ServerName(
              value,
              onRename: editable
                  ? () async {
                      final name = await showKalinkaBottomSheet<String>(
                        context: context,
                        dialogMaxWidth: kKalinkaContentMaxWidth,
                        contentBuilder: (_) =>
                            _ServerNameSheet(field: field, initialValue: value),
                      );
                      if (name == null || name == value || !context.mounted) {
                        return;
                      }
                      SettingsScope.of(context).stage(field.path, name);
                    }
                  : null,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Server address',
                    style: KalinkaTextStyles.trayRowSublabel,
                  ),
                  const SizedBox(height: 4),
                  SelectableText(
                    connection.isSet
                        ? connection.baseUrl.toString()
                        : 'Not connected',
                    style: KalinkaTextStyles.trayRowLabel.copyWith(
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              _ServerDetail(
                label: 'Server version',
                value:
                    info.value?.version ??
                    (info.isLoading ? 'Loading…' : 'Not available'),
              ),
              for (final field in details) ...[
                const SizedBox(height: 8),
                // The status itself stays visible, including failures. The
                // schema's explanatory prose remains in the expert list.
                _ServerDetail(
                  label: field.label,
                  value:
                      (binding.effectiveValue(field.path) ??
                              field.defaultValue ??
                              'Not available')
                          .toString(),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _ServerDetail extends StatelessWidget {
  final String label;
  final String value;
  const _ServerDetail({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final caption = Text(label, style: KalinkaTextStyles.trayRowSublabel);
    SelectableText text({TextAlign? align}) => SelectableText(
      value,
      textAlign: align,
      style: KalinkaTextStyles.trayRowSublabel.copyWith(
        color: KalinkaColors.textPrimary,
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth <
            280 * MediaQuery.textScalerOf(context).scale(1)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [caption, const SizedBox(height: 4), text()],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: caption),
            const SizedBox(width: 16),
            Expanded(child: text(align: TextAlign.end)),
          ],
        );
      },
    );
  }
}

class _AutomaticUpdates extends StatelessWidget {
  final FieldSpec field;
  const _AutomaticUpdates({required this.field});

  @override
  Widget build(BuildContext context) {
    if (field.readonly || field.widget != WidgetKind.toggle) {
      return SchemaFieldRenderer(field: field);
    }
    final binding = SettingsScope.of(context);
    final on =
        (binding.effectiveValue(field.path) ?? field.defaultValue) == true;
    return SettingsRow(
      label: 'Automatic updates',
      sublabel: 'Between 3–6 AM when idle. Restarts after updating.',
      isStaged: binding.isStaged(field.path),
      issues: binding.issuesFor(field.path),
      control: Semantics(
        label: 'Automatic updates',
        toggled: on,
        child: SettingsToggle(
          value: on,
          onChanged: (value) => binding.stage(field.path, value),
        ),
      ),
    );
  }
}

class _ServerName extends StatelessWidget {
  const _ServerName(this.value, {required this.onRename});
  final String value;
  final VoidCallback? onRename;

  @override
  Widget build(BuildContext context) {
    final binding = SettingsScope.of(context);
    final staged = binding.isStaged(ConfigurationSections.namePath);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      color: staged ? KalinkaColors.statusPendingSurface : null,
      foregroundDecoration: staged
          ? const BoxDecoration(
              border: Border(
                left: BorderSide(color: KalinkaColors.statusPending),
              ),
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsRenameRow(
            buttonKey: const ValueKey('server-name-edit'),
            tooltip: 'Edit server name',
            onRename: onRename,
            crossAxisAlignment: CrossAxisAlignment.start,
            child: Text(
              value.isEmpty ? 'Unnamed server' : value,
              style: KalinkaFonts.display(
                fontSize: 24,
                fontWeight: FontWeight.w500,
                color: KalinkaColors.textPrimary,
              ),
            ),
          ),
          if (staged) const ChangedSettingLabel(),
          IssueNotes(issues: binding.issuesFor(ConfigurationSections.namePath)),
        ],
      ),
    );
  }
}

class _ServerNameSheet extends StatefulWidget {
  final FieldSpec field;
  final String initialValue;
  const _ServerNameSheet({required this.field, required this.initialValue});

  @override
  State<_ServerNameSheet> createState() => _ServerNameSheetState();
}

class _ServerNameSheetState extends State<_ServerNameSheet> {
  late final TextEditingController _controller;
  final _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
    _controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.initialValue.length,
    );
    _controller.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  String get _name => _controller.text.trim();

  void _submit() {
    if (_name.isNotEmpty) Navigator.of(context).pop(_name);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('SERVER NAME', style: KalinkaTextStyles.sectionLabel),
            if (widget.field.help case final help?) ...[
              const SizedBox(height: 6),
              Text(help, style: KalinkaTextStyles.trayRowSublabel),
            ],
            const SizedBox(height: 20),
            AppKeyboardTextEntry(
              child: TextField(
                key: const ValueKey('server-name-input'),
                controller: _controller,
                focusNode: _focusNode,
                autofocus: true,
                textInputAction: TextInputAction.done,
                textCapitalization: TextCapitalization.sentences,
                maxLength: widget.field.constraints?.maxLength,
                onSubmitted: (_) => _submit(),
                style: kalinkaFieldText(KalinkaTextStyles.textFieldInput),
                decoration: kalinkaFieldDecoration(hint: widget.field.label)
                    .copyWith(labelText: widget.field.label),
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: KalinkaButton(
                    label: 'Cancel',
                    fullWidth: true,
                    variant: KalinkaButtonVariant.neutral,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: KalinkaButton(
                    label: 'Done',
                    fullWidth: true,
                    enabled: _name.isNotEmpty,
                    onTap: _submit,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
