import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/plugin_catalog.dart';
import '../providers/playback_time_provider.dart' show appLifecycleProvider;
import '../providers/settings_provider.dart';
import '../theme/app_theme.dart';
import '../widgets/plugin_catalog_entry.dart';
import '../widgets/plugin_page.dart';
import '../widgets/settings_controls/settings_binding.dart';
import '../widgets/settings_navigation.dart';
import '../widgets/settings_renderer.dart';

/// One installed plugin's configuration, opened from its row: its switch and
/// upkeep at the top, About at the top right, then its settings in labelled
/// cards.
class PluginSettingsScreen extends ConsumerWidget {
  final CatalogPlugin plugin;
  final PluginEntryActions actions;
  final FocusNode? aboutFocus;

  const PluginSettingsScreen({
    super.key,
    required this.plugin,
    required this.actions,
    this.aboutFocus,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    return PluginPage(
      plugin: plugin,
      title: SettingsNavigation.maybeOf(context)?.wide == false
          ? plugin.name
          : '${plugin.name} settings',
      description: plugin.description,
      id: 'settings',
      headerAction: !plugin.listed
          ? null
          : IconButton(
              key: ValueKey('plugin-about-${plugin.id}'),
              focusNode: aboutFocus,
              tooltip: 'About ${plugin.name}',
              onPressed: actions.onOpenAbout,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              color: KalinkaColors.textSecondary,
              icon: const Icon(Icons.info_outline, size: 22),
            ),
      builder: (state, gutter) => [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: gutter),
          child: PluginControls(plugin: plugin, state: state, actions: actions),
        ),
        const SizedBox(height: 18),
        if (state.module case final module? when state.hasSettings)
          SettingsScope(
            binding: ServerSettingsBinding(settings, notifier),
            child: _LiveStatus(
              enabled: module.allFields.any((f) => f.dynamic_),
              child: SchemaModuleGroups(module: module, gutter: gutter),
            ),
          )
        else
          Padding(
            padding: EdgeInsets.symmetric(horizontal: gutter),
            child: Text(
              'The server lists no other settings for this plugin.',
              style: KalinkaTextStyles.trayRowSublabel,
            ),
          ),
      ],
    );
  }
}

/// How soon the status lines are read again: at once while they change, less
/// and less often while they stand, and no more once they have stood for long.
/// Each read has the server contact every music folder and share.
const _soonest = Duration(seconds: 5);
const _latest = Duration(minutes: 1);
const _settled = Duration(minutes: 10);

/// Keeps the plugin's status lines current while they are on screen: how far
/// a download is, say.
class _LiveStatus extends ConsumerStatefulWidget {
  final bool enabled;
  final Widget child;

  const _LiveStatus({required this.enabled, required this.child});

  @override
  ConsumerState<_LiveStatus> createState() => _LiveStatusState();
}

class _LiveStatusState extends ConsumerState<_LiveStatus> {
  Timer? _next;
  Duration _unchanged = Duration.zero;
  bool _following = false;
  bool _onScreen = false;

  @override
  void initState() {
    super.initState();
    ref.listenManual(appLifecycleProvider, (_, _) => _follow());
    ref.listenManual(settingsProvider.select((s) => s.values), (_, _) {
      _unchanged = Duration.zero;
      _schedule();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // About covers this page without unmounting it.
    _onScreen = TickerMode.valuesOf(context).enabled && Visibility.of(context);
    _follow();
  }

  @override
  void didUpdateWidget(_LiveStatus oldWidget) {
    super.didUpdateWidget(oldWidget);
    _follow();
  }

  @override
  void dispose() {
    _next?.cancel();
    super.dispose();
  }

  void _follow() {
    final app = ref.read(appLifecycleProvider);
    // A desktop window without focus is inactive and still in view.
    final follow =
        widget.enabled &&
        _onScreen &&
        (app == AppLifecycleState.resumed || app == AppLifecycleState.inactive);
    if (follow == _following) return;
    _following = follow;
    _next?.cancel();
    _unchanged = Duration.zero;
    if (follow) unawaited(_refresh());
  }

  Future<void> _refresh() async {
    await ref.read(settingsProvider.notifier).refreshOptions();
    if (mounted) _schedule();
  }

  void _schedule() {
    _next?.cancel();
    if (!_following || _unchanged >= _settled) return;
    final wait = _unchanged < _soonest
        ? _soonest
        : _unchanged > _latest
        ? _latest
        : _unchanged;
    _next = Timer(wait, () {
      _unchanged += wait;
      unawaited(_refresh());
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
