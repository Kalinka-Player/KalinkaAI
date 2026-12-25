import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../widgets/settings_search_anchor.dart';
import '../widgets/settings_navigation.dart';
import '../widgets/keyboard/app_keyboard_navigation.dart';
import '../providers/renderer_provider.dart';
import '../providers/renderer_settings_route_provider.dart';
import '../data_model/plugin_catalog.dart';
import '../providers/connection_settings_provider.dart';
import '../providers/modules_state_provider.dart';
import '../providers/plugin_catalog_provider.dart';
import '../providers/plugin_issues_provider.dart';
import '../providers/plugin_state.dart';
import '../providers/restart_provider.dart';
import '../providers/server_info_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/supervisor_api.dart' show supervisorPort;
import '../providers/server_update_provider.dart';
import '../providers/upgrade_provider.dart';
import '../providers/toast_provider.dart';
import '../theme/app_theme.dart';
import '../widgets/connection_banner.dart';
import '../widgets/display_settings_section.dart';
import '../widgets/demo_read_only_dialog.dart';
import '../widgets/kalinka_button.dart';
import '../widgets/settings_controls/settings_card.dart';
import '../widgets/kalinka_dialog.dart';
import '../widgets/configuration_appearance.dart';
import '../widgets/pending_changes.dart';
import '../widgets/problem_report_form.dart';
import '../widgets/configuration_page.dart';
import '../widgets/expert_settings_screen.dart';
import '../widgets/network/network_settings.dart';
import 'drives_and_shares_screen.dart';
import 'configuration_review_screen.dart';
import '../widgets/plugin_catalog_entry.dart';
import '../widgets/settings_top_bar.dart';
import '../widgets/restart_overlay.dart';
import '../widgets/restart_confirm_dialog.dart';
import 'server_configuration_screen.dart';
import '../widgets/slide_in_panel.dart';
import '../widgets/upgrade_overlay.dart';
import 'plugin_about_screen.dart';
import 'plugin_settings_screen.dart';

enum PluginTab { sources, server, devices }

/// Configuration for music sources, the server and hi-fi controls.
class PluginCatalogScreen extends ConsumerStatefulWidget {
  final VoidCallback? onClose;

  final SettingsDestination initial;

  /// A section chosen in a standalone renderer's menu still belongs to
  /// Settings. A shortcut from the player goes straight back to the player.
  final bool fromMenu;
  final SettingsSearchResult? initialSearch;

  /// Whether the shell has no primary navigation rail.
  final bool showBack;
  final ValueChanged<bool>? onCoverageChanged;
  final bool handlesBack;

  /// False switches to it in place, as to another destination.
  final bool slides;
  const PluginCatalogScreen({
    super.key,
    this.onClose,
    this.showBack = true,
    this.initial = SettingsDestination.overview,
    this.fromMenu = false,
    this.initialSearch,
    this.onCoverageChanged,
    this.handlesBack = true,
    this.slides = true,
  });
  @override
  PluginCatalogScreenState createState() => PluginCatalogScreenState();
}

class PluginCatalogScreenState extends ConsumerState<PluginCatalogScreen> {
  final _scroll = ScrollController();
  late SettingsDestination _destination = widget.initial;
  PluginTab get _tab => switch (_destination) {
    SettingsDestination.sources => PluginTab.sources,
    SettingsDestination.devices => PluginTab.devices,
    _ => PluginTab.server,
  };

  final _workspaceKey = GlobalKey();
  bool get _wide =>
      _workspaceKey.currentContext
          ?.getInheritedWidgetOfExactType<SettingsNavigation>()
          ?.wide ??
      false;
  late bool _fromMenu = widget.fromMenu;
  final _paneKey = GlobalKey();
  final _aboutFocus = FocusNode(debugLabel: 'Plugin information');
  final _rowFocus = FocusNode(debugLabel: 'Returning to plugin row');
  String? _returnRowId;
  late SettingsSearchResult? _searchResult = widget.initialSearch;
  void select(
    SettingsDestination destination, {
    SettingsSearchResult? result,
    CatalogPlugin? plugin,
  }) {
    if (_restartOverlayOpen ||
        _applying ||
        ref.read(upgradeProvider).isUpgrading) {
      return;
    }
    if (destination == SettingsDestination.output) {
      final outputs = ref.read(rendererListProvider);
      // Never another output in place of an active one that is away: its page
      // says so, and lets another be picked.
      final output =
          outputs.active ??
          outputs.renderers
              .where((r) => r.isConnected && r.compatible)
              .firstOrNull ??
          outputs.renderers.firstOrNull;
      if (output == null) {
        ref
            .read(toastProvider.notifier)
            .show(
              outputs.loaded
                  ? 'No output is connected to your server.'
                  : 'Still looking for outputs. Try again in a moment.',
            );
      } else {
        ref
            .read(rendererSettingsRouteProvider.notifier)
            .open(
              output.rendererId,
              output.friendlyName,
              fromSettings: true,
              searchResult: result,
            );
      }
      return;
    }
    final changedSection = _destination != destination;
    setState(() {
      _fromMenu = true;
      _destination = destination;
      _reportOpen = false;
      _searchResult = result;
      _settingsFor = plugin ?? (result?.about == false ? result?.plugin : null);
      _aboutFor = result?.about == true ? result?.plugin : null;
      _reviewPaths = null;
    });
    if (changedSection && _scroll.hasClients) _scroll.jumpTo(0);
  }

  void _showChild({CatalogPlugin? settings, CatalogPlugin? about}) {
    setState(() {
      _searchResult = null;
      _settingsFor = settings;
      _aboutFor = about;
    });
    _focusContent();
  }

  void _focusContent() {
    final pane = _paneKey.currentContext;
    if (pane != null) {
      AppKeyboardNavigation.focusAfterBuild(pane, AppKeyboardArea.content);
    }
  }

  Future<bool> _back() async {
    if (_reportOpen) {
      _closeReport();
      return false;
    }
    if (_aboutFor != null || (!_wide && _settingsFor != null)) {
      final toEditor = _aboutFor != null && _settingsFor != null;
      setState(() {
        _searchResult = null;
        if (!toEditor) {
          _returnRowId = (_aboutFor ?? _settingsFor)?.id;
          _settingsFor = null;
        }
        _aboutFor = null;
      });
      // The catalog row is rebuilt on return. It can disappear if the
      // catalog changed while the plugin was open.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final target = toEditor ? _aboutFocus : _rowFocus;
        final origin = target.context;
        if (origin == null || !origin.mounted || !target.canRequestFocus) {
          _focusContent();
          return;
        }
        target.requestFocus();
        if (!toEditor) {
          Scrollable.ensureVisible(
            origin,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
          );
          Scrollable.ensureVisible(
            origin,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
          );
        }
      });
      return false;
    }
    if (!_wide && _fromMenu && _destination != SettingsDestination.overview) {
      select(SettingsDestination.overview);
      return false;
    }
    return _beforeClose();
  }

  late CatalogPlugin? _settingsFor = widget.initialSearch?.about == false
      ? widget.initialSearch?.plugin
      : null;
  late CatalogPlugin? _aboutFor = widget.initialSearch?.about == true
      ? widget.initialSearch?.plugin
      : null;
  bool _restartOverlayOpen = false;
  List<String>? _reviewPaths;
  // The check before the restart is a round trip, and the banner stays up
  // for it; without this a second restart could start in the gap.
  bool _applying = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.invalidate(modulesStateProvider);
      ref.invalidate(serverUpdateProvider);
      ref.invalidate(pluginUpdatesProvider);
      // What went wrong on an earlier visit is old news; what is still
      // under way on the server is followed again from where it has got.
      ref.read(pluginFailuresProvider.notifier).clear();
      ref.read(pluginOperationsProvider.notifier).reattach();
      // Normally read on connect. Never reread over staged edits.
      final settings = ref.read(settingsProvider);
      if (settings.schema == null && !settings.isLoading) {
        ref.read(settingsProvider.notifier).loadConfig();
      }
    });
  }

  @override
  void dispose() {
    _aboutFocus.dispose();
    _rowFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _reload() {
    // Only reread the server cache, never an installation/update-check call.
    ref.invalidate(serverInfoProvider);
    ref.invalidate(serverUpdateProvider);
    ref.invalidate(pluginCatalogProvider);
    ref.invalidate(pluginUpdatesProvider);
    ref.invalidate(modulesStateProvider);
  }

  Future<void> _refresh() async {
    _reload();
    try {
      await ref.read(pluginCatalogProvider.future);
    } catch (_) {
      // Said on the page.
    }
  }

  Future<bool> _onApply() async {
    if (_applying ||
        _restartOverlayOpen ||
        await refusedAsDemo(context, ref) ||
        !mounted) {
      return false;
    }
    setState(() => _applying = true);
    try {
      final notifier = ref.read(settingsProvider.notifier);
      final ready = await notifier.readyToApply();
      if (!mounted || !ready) return false;
      if (ref.read(settingsProvider).onlyLiveChanges) {
        await notifier.applyChanges();
        if (!mounted) return false;
        await notifier.loadConfig(preserveStagedChanges: true);
        ref.invalidate(modulesStateProvider);
        return mounted && !ref.read(settingsProvider).hasPendingChanges;
      }
      setState(() => _restartOverlayOpen = true);
      await ref.read(restartProvider.notifier).executeRestart();
      return mounted &&
          ref.read(restartProvider).isDone &&
          !ref.read(settingsProvider).hasPendingChanges;
    } catch (error) {
      showSafeToast('Could not apply settings: $error');
      return false;
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  Future<bool> _beforeClose() async {
    if (_applying ||
        _restartOverlayOpen ||
        ref.read(upgradeProvider).isUpgrading) {
      return false;
    }
    final settings = ref.read(settingsProvider);
    if (!settings.hasPendingChanges) return true;
    final choice = await askAboutPendingChanges(
      context,
      items: describeStagedChanges(
        settings.schema,
        settings.stagedChanges.keys,
      ),
      message: settings.onlyLiveChanges
          ? 'They apply without restarting Kalinka.'
          : 'Applying them restarts Kalinka and briefly stops the music.',
    );
    if (!mounted) return false;
    switch (choice) {
      case PendingChangesChoice.discard:
        ref.read(settingsProvider.notifier).discardAll();
        return true;
      case PendingChangesChoice.apply:
        final applied = await _onApply();
        // Held back by what the server makes of them: shown where they
        // can be put right.
        if (!applied && mounted) _review();
        return applied;
      case null:
        return false;
    }
  }

  /// The staged settings the server would refuse as they stand.
  static List<String> _blockingPaths(SettingsState settings) => [
    for (final MapEntry(:key, :value) in settings.issues.entries)
      if (value.any((issue) => issue.isBlocking)) key,
  ];

  /// Opens what holds applying back, where there is anything.
  void _review() {
    final paths = _blockingPaths(ref.read(settingsProvider));
    if (paths.isNotEmpty) setState(() => _reviewPaths = paths);
  }

  bool _rootHandlesBack(bool upgrading) =>
      widget.handlesBack &&
      _reviewPaths == null &&
      !_restartOverlayOpen &&
      !upgrading;

  bool get atRailRoot =>
      !widget.slides &&
      !widget.showBack &&
      !_reportOpen &&
      _aboutFor == null &&
      (_wide || _destination == SettingsDestination.overview) &&
      _rootHandlesBack(ref.read(upgradeProvider).isUpgrading);

  /// Shell destinations use the same pending-change and operation guard as
  /// Back, including when a nested Configuration page is open.
  Future<bool> prepareToNavigate() => _beforeClose();

  Future<void> _onRestart() async {
    final confirmed = await showKalinkaDialog<bool>(
      context: context,
      builder: (_) => const RestartConfirmDialog(),
    );
    if (mounted && confirmed == true) await _onApply();
  }

  Future<void> _run(CatalogPlugin plugin, PluginOperation operation) async {
    if (await refusedAsDemo(context, ref) || !mounted) return;
    if (operation == PluginOperation.uninstall) {
      final confirmed = await showKalinkaDialog<bool>(
        context: context,
        builder: (context) => KalinkaDialog(
          side: KalinkaDialogSide.browsing,
          icon: Icons.delete_outline,
          iconColor: KalinkaColors.actionDelete,
          title: 'Uninstall ${plugin.name}?',
          message:
              'Anything playing from it stops; the rest plays on. You can '
              'install it again from Settings.',
          actions: [
            KalinkaButton(
              label: 'Cancel',
              variant: KalinkaButtonVariant.neutral,
              fullWidth: true,
              onTap: () => Navigator.pop(context, false),
            ),
            KalinkaButton(
              label: 'Uninstall',
              fullWidth: true,
              onTap: () => Navigator.pop(context, true),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    // Already running: its own call reports how it ends.
    if (ref.read(pluginOperationsProvider).containsKey(plugin.id)) return;
    final outcome = await ref
        .read(pluginOperationsProvider.notifier)
        .run(plugin.id, operation, name: plugin.name);
    // A failure stays with the plugin, where it was asked for; the row
    // says the rest by where it now sits.
    if (outcome != PluginOutcome.done || !mounted) return;
    // Its pages went with it.
    if (operation == PluginOperation.uninstall) {
      setState(() {
        _settingsFor = null;
        _aboutFor = null;
      });
    }
  }

  /// Updates every plugin in [plugins] not already busy; the server works
  /// through them in turn.
  Future<void> _updateAll(List<CatalogPlugin> plugins) async {
    if (await refusedAsDemo(context, ref) || !mounted) return;
    await ref.read(pluginOperationsProvider.notifier).updateAll({
      for (final plugin in plugins) plugin.id: plugin.name,
    });
  }

  @override
  Widget build(BuildContext context) {
    // The same streamer can move to a new address after a network change.
    final supervisor = ref.watch(
      connectionSettingsProvider.select(
        (s) => s.baseUrl.replace(port: supervisorPort),
      ),
    );
    // The server restarts to carry a plugin operation out; that restart shows
    // here as one started by Apply does.
    ref.listen(restartProvider.select((s) => s.isRestarting), (_, restarting) {
      if (restarting && !_restartOverlayOpen) {
        setState(() => _restartOverlayOpen = true);
      }
    });
    ref.listen(connectionSettingsProvider.select((s) => s.serverChoice), (
      _,
      next,
    ) {
      setState(() {
        _settingsFor = null;
        _aboutFor = null;
        _reportOpen = false;
        _fromMenu = widget.fromMenu;
        _searchResult = null;
        _destination = widget.initial == SettingsDestination.sources
            ? SettingsDestination.sources
            : SettingsDestination.overview;
        _reviewPaths = null;
      });
      ref.read(pluginFailuresProvider.notifier).clear();
      if (_scroll.hasClients) _scroll.jumpTo(0);
    });
    final available = ref.watch(pluginCatalogAvailableProvider);
    final info = ref.watch(serverInfoProvider);
    final catalog = available ? ref.watch(pluginCatalogProvider) : null;
    final settings = ref.watch(settingsProvider);
    final upgrading = ref.watch(upgradeProvider).isUpgrading;

    final issuePaths = _blockingPaths(settings);
    final issueLabel = issuePaths.isEmpty
        ? null
        : '${configurationIssueLabel(settings.schema, issuePaths.first)}'
              '${issuePaths.length > 1 ? ' and ${issuePaths.length - 1} more' : ''}';
    final pending = PendingChanges(
      count: settings.pendingCount,
      consequence: settings.onlyLiveChanges ? null : 'restarts Kalinka',
      busy: _applying || _restartOverlayOpen || upgrading,
      blockedReason: issueLabel == null ? null : 'check $issueLabel',
      onReview: _review,
      onDiscard: ref.read(settingsProvider.notifier).discardAll,
      onApply: _onApply,
    );
    final subpages = <SettingsSubpage>[];
    if (_destination == SettingsDestination.sources ||
        _destination == SettingsDestination.devices) {
      final modules = ref.watch(modulesStateProvider.select((s) => s.value));
      final plugins = pluginsWithInstalledModules(
        catalog?.value?.plugins ?? const [],
        modules,
        settings.schema,
      );
      final issues = ref.watch(pluginIssuesProvider);
      final selected = (_aboutFor ?? _settingsFor)?.id;
      for (final plugin in plugins) {
        if (plugin.isDevice != (_destination == SettingsDestination.devices)) {
          continue;
        }
        final installed =
            modules != null &&
            lookupModule(modules, plugin.id, plugin.moduleKind) != null;
        if (!installed && selected != plugin.id) continue;
        subpages.add(
          SettingsSubpage(
            'plugin-${plugin.id}',
            plugin.name,
            active: selected == plugin.id,
            issue: issues[(id: plugin.id, device: plugin.isDevice)],
            open: installed
                ? () => select(_destination, plugin: plugin)
                : () => _showChild(about: plugin),
          ),
        );
      }
    }
    final listDrives =
        _destination == SettingsDestination.drives &&
        ref.watch(storageDevicesSupportedProvider);
    return SettingsWorkspace(
      current: _destination,
      subpages: subpages,
      onSelect: select,
      searchResult: _searchResult,
      child: ConfigurationAppearance(
        key: _workspaceKey,
        child: Builder(
          builder: (context) {
            // Under the appearance, which sets how wide the gutter is.
            final gutter = ConfigurationAppearance.gutter(context);
            final tool = switch (_destination) {
              SettingsDestination.network => ConfigurationPage(
                key: const ValueKey('server-network'),
                title: 'Network',
                onClose: null,
                bodyBuilder: (_) => ListView(
                  padding: const EdgeInsets.only(top: 16, bottom: 32),
                  children: [
                    NetworkSettings(
                      endpoint: supervisor,
                      inPanel: true,
                      onServerRenamed: () => ref
                          .read(settingsProvider.notifier)
                          .loadConfig(preserveStagedChanges: true),
                    ),
                  ],
                ),
              ),
              SettingsDestination.drives when listDrives =>
                DrivesAndSharesScreen(
                  key: const ValueKey('server-drives-and-shares'),
                  onClose: null,
                  preferences: _serverBody(),
                ),
              SettingsDestination.support when _reportOpen => ProblemReportForm(
                onClose: _closeReport,
                handlesBack: _rootHandlesBack(upgrading),
              ),
              _ => null,
            };
            // Opening About from the editor keeps its scroll position, draft
            // and controls mounted. About opened from the catalog stands alone.
            final child = _aboutFor == null && _settingsFor == null
                ? tool
                : IndexedStack(
                    sizing: StackFit.expand,
                    index: _aboutFor != null && _settingsFor != null ? 1 : 0,
                    children: [
                      if (_settingsFor case final plugin?)
                        PluginSettingsScreen(
                          key: ValueKey('plugin-settings-${plugin.id}'),
                          plugin: plugin,
                          actions: _actionsFor(plugin),
                          aboutFocus: _aboutFocus,
                        ),
                      if (_aboutFor case final plugin?)
                        PluginAboutScreen(
                          key: ValueKey('plugin-about-${plugin.id}'),
                          plugin: plugin,
                          actions: _actionsFor(plugin),
                        ),
                    ],
                  );
            // All server pages share pending edits, including the nested editors.
            return PendingChangesScope(
              changes: pending,
              child: SlideInPanel(
                slides: widget.slides,
                onClose: widget.onClose,
                beforeClose: _back,
                onCoverageChanged: widget.onCoverageChanged,
                handlesBack: !_reportOpen && _rootHandlesBack(upgrading),
                overlays: [
                  if (_reviewPaths case final paths?)
                    ConfigurationReviewScreen(
                      key: const ValueKey('configuration-review'),
                      paths: paths,
                      onClose: () => setState(() => _reviewPaths = null),
                      handlesBack:
                          widget.handlesBack &&
                          !_restartOverlayOpen &&
                          !upgrading,
                    ),
                  if (_restartOverlayOpen)
                    RestartOverlay(
                      onDismiss: () {
                        setState(() => _restartOverlayOpen = false);
                        ref.invalidate(modulesStateProvider);
                        ref.invalidate(pluginUpdatesProvider);
                      },
                    ),
                  if (upgrading)
                    UpgradeOverlay(
                      onDismiss: () {
                        if (!ref.read(settingsProvider).hasPendingChanges) {
                          ref.read(settingsProvider.notifier).loadConfig();
                        }
                      },
                    ),
                ],
                child: SettingsPane(
                  key: _paneKey,
                  child:
                      child ??
                      Material(
                        key: PageStorageKey(_destination),
                        color: KalinkaColors.background,
                        child: SafeArea(
                          top: false,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              SettingsTopBar(title: _destination.title),
                              const ConnectionBanner(),
                              Expanded(
                                child: RefreshIndicator(
                                  onRefresh: _refresh,
                                  color: KalinkaColors.accent,
                                  backgroundColor: KalinkaColors.surfaceRaised,
                                  child: _settingsList([
                                    if (_sectionDescription(_tab, gutter)
                                        case final description?)
                                      SliverToBoxAdapter(child: description),
                                    if (_destination ==
                                        SettingsDestination.overview)
                                      const SliverToBoxAdapter(
                                        child: SettingsOverview(),
                                      )
                                    else if (_destination ==
                                        SettingsDestination.display)
                                      const SliverToBoxAdapter(
                                        child: DisplaySettingsSection(),
                                      )
                                    else if (_tab == PluginTab.server)
                                      ..._serverSlivers()
                                    else if (info.isLoading)
                                      const SliverFillRemaining(
                                        hasScrollBody: false,
                                        child: Center(
                                          child: CircularProgressIndicator(),
                                        ),
                                      )
                                    else if (!available)
                                      ..._catalogSlivers(
                                        const PluginCatalog(status: 'disabled'),
                                        gutter,
                                        // A failed capability check says
                                        // nothing about what the server offers.
                                        notice: info.hasError
                                            ? _Notice(
                                                'Could not check what this server offers. Try again.',
                                                onRetry: _reload,
                                              )
                                            : info.value?.pluginCatalogOff ==
                                                  true
                                            ? const _Notice(
                                                'The plugin catalog is turned off on this server.',
                                              )
                                            // It lists one, but the connection
                                            // is down for now.
                                            : info.value?.pluginCatalog == true
                                            ? const _Notice(
                                                'The plugin catalog is unavailable until the server is connected again.',
                                              )
                                            : const _Notice(
                                                'This server does not offer the plugin catalog.',
                                              ),
                                      )
                                    else
                                      ...catalog!.when<List<Widget>>(
                                        skipLoadingOnRefresh: false,
                                        data: (data) =>
                                            _catalogSlivers(data, gutter),
                                        loading: () => _catalogSlivers(
                                          const PluginCatalog(
                                            status: 'unavailable',
                                          ),
                                          gutter,
                                          notice: const Center(
                                            child: CircularProgressIndicator(),
                                          ),
                                        ),
                                        error: (error, _) => _catalogSlivers(
                                          const PluginCatalog(
                                            status: 'unavailable',
                                          ),
                                          gutter,
                                          notice: _Notice(
                                            error is PluginCatalogException
                                                ? error.message
                                                : 'Could not read the plugin catalog. Try again.',
                                            onRetry: _reload,
                                          ),
                                        ),
                                      ),
                                  ]),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _settingsList(List<Widget> slivers) {
    if (_destination == SettingsDestination.expert) {
      return ExpertSettingsScreen(controller: _scroll);
    }
    return CustomScrollView(
      key: const ValueKey('catalog-scroll'),
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: slivers,
    );
  }

  /// Called while building.
  PluginEntryActions _actionsFor(CatalogPlugin plugin) => PluginEntryActions(
    onEnabledChanged: (value) {
      final path = ref.read(pluginStateProvider(plugin)).enabledPath;
      if (path != null) {
        ref.read(settingsProvider.notifier).stageChange(path, value);
      }
    },
    onOpenSettings: () => _showChild(settings: plugin),
    onOpenAbout: () => _showChild(about: plugin, settings: _settingsFor),
    onOperation: (operation) => _run(plugin, operation),
    onDismissFailure: () =>
        ref.read(pluginFailuresProvider.notifier).dismiss(plugin.id),
    canManage: plugin.listed && ref.watch(pluginInstallationProvider),
  );

  List<Widget> _catalogSlivers(
    PluginCatalog catalog,
    double gutter, {
    Widget? notice,
  }) {
    if (catalog.status == 'disabled') {
      notice ??= const _Notice(
        'Public catalog fetching is disabled on this server.',
      );
    }
    if (catalog.status == 'unavailable') {
      notice ??= _Notice(
        'The public catalog is not available yet. '
        'The server may be fetching it or unable to reach the feed. Try again shortly.',
        onRetry: _reload,
      );
    }
    // The listing alone: rereading it on open is no rebuild while it stands.
    final modules = ref.watch(modulesStateProvider.select((m) => m.value));
    final settings = ref.watch(settingsProvider);
    final plugins = pluginsWithInstalledModules(
      catalog.plugins,
      modules,
      settings.schema,
    );
    final updates = ref.watch(pluginUpdatesProvider).value ?? const {};
    final operations = ref.watch(pluginOperationsProvider);
    final failures = ref.watch(pluginFailuresProvider);
    final canManage = ref.watch(pluginInstallationProvider);
    final queues = ref.watch(pluginOperationQueueProvider);
    final playerName = ref.watch(
      connectionSettingsProvider.select((s) => s.name),
    );
    final player = playerName.trim().isEmpty || playerName == 'Unknown'
        ? 'your player'
        : playerName;
    final states = {
      for (final plugin in plugins)
        plugin.id: PluginState.of(
          plugin,
          modules: modules,
          settings: settings,
          update: updates[plugin.id],
          inFlight: operations[plugin.id],
          failure: failures[plugin.id],
        ),
    };
    bool inTab(CatalogPlugin plugin) => switch (_tab) {
      PluginTab.sources => !plugin.isDevice,
      PluginTab.server => false,
      PluginTab.devices => plugin.isDevice,
    };
    final order = {for (final (i, plugin) in plugins.indexed) plugin.id: i};
    // Official and stable first, else as the catalog lists them.
    final listed = plugins.where(inTab).toList()
      ..sort(
        (a, b) => a.rank != b.rank
            ? a.rank.compareTo(b.rank)
            : order[a.id]!.compareTo(order[b.id]!),
      );
    // Listed once each: those with a newer release first, with Update.
    final outdated = [
      for (final p in listed)
        if (states[p.id]!.update != null) p,
    ];
    // Switched off is still installed.
    final installed = [
      for (final p in listed)
        if (states[p.id]!.installed && states[p.id]!.update == null) p,
    ];
    final available = [
      for (final p in listed)
        if (!states[p.id]!.installed) p,
    ];
    // Said once, under the heading it holds back, not on every row.
    const manageNote = PluginNote(
      'This server cannot install, remove or update plugins yet.',
      key: ValueKey('catalog-manage-note'),
    );
    Widget group(List<CatalogPlugin> entries) => SliverToBoxAdapter(
      child: SettingsCard(
        gutter: gutter,
        children: [
          for (final plugin in entries)
            RepaintBoundary(
              key: ValueKey(plugin.id),
              child: PluginRow(
                key: ValueKey('entry-${plugin.id}'),
                plugin: plugin,
                focusNode: plugin.id == _returnRowId ? _rowFocus : null,
                state: states[plugin.id]!,
                summary: plugin.blurb(player),
                actions: _actionsFor(plugin),
              ),
            ),
        ],
      ),
    );
    Widget note(Widget child) => SliverPadding(
      padding: EdgeInsets.fromLTRB(gutter, 12, gutter, 4),
      sliver: SliverToBoxAdapter(child: child),
    );

    return [
      if (catalog.status == 'stale')
        note(
          Text(
            'Showing a cached catalog. The latest refresh failed or the data is old.',
            style: KalinkaTextStyles.trayRowSublabel.copyWith(
              color: KalinkaColors.statusPendingLight,
            ),
          ),
        ),
      if (listed.isEmpty && notice == null)
        note(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              'The catalog lists no plugins of this kind yet.',
              style: KalinkaTextStyles.trayRowSublabel,
            ),
          ),
        ),
      if (outdated.isNotEmpty) ...[
        _heading(
          outdated.length == 1 ? 'Update available' : 'Updates available',
          outdated.length,
          gutter,
          // One tap for them all where the server queues them.
          action: canManage && queues && outdated.length > 1
              ? KalinkaButton(
                  key: const ValueKey('plugin-update-all'),
                  label: 'Update all',
                  size: KalinkaButtonSize.compact,
                  variant: KalinkaButtonVariant.neutral,
                  enabled: outdated.any((p) => states[p.id]!.operation == null),
                  onTap: () => _updateAll(outdated),
                )
              : null,
        ),
        if (!canManage) note(manageNote),
        group(outdated),
      ],
      if (installed.isNotEmpty) ...[
        _heading(
          _tab == PluginTab.devices ? 'Your controls' : 'Your sources',
          installed.length,
          gutter,
        ),
        group(installed),
      ],
      if (notice != null) SliverToBoxAdapter(child: notice),
      if (available.isNotEmpty) ...[
        _heading(
          _tab == PluginTab.devices ? 'More controls' : 'More sources',
          available.length,
          gutter,
        ),
        if (!canManage && outdated.isEmpty && available.any((p) => !p.bundled))
          note(manageNote),
        group(available),
      ],
      const SliverToBoxAdapter(child: SizedBox(height: 32)),
    ];
  }

  Widget? _sectionDescription(PluginTab tab, double gutter) {
    final description = switch (tab) {
      PluginTab.sources || PluginTab.server => null,
      PluginTab.devices =>
        'Let Kalinka adjust your amplifier’s volume and switch inputs.',
    };
    if (description == null) return null;
    return Padding(
      key: const ValueKey('catalog-description'),
      padding: EdgeInsets.fromLTRB(gutter, 16, gutter, 0),
      child: Text(
        description,
        style: KalinkaTextStyles.trayRowSublabel,
        softWrap: true,
        overflow: TextOverflow.clip,
      ),
    );
  }

  bool _reportOpen = false;

  void _openReport() {
    if (!useReportPage(context)) {
      showProblemReport(context);
      return;
    }
    setState(() {
      _searchResult = null;
      _reportOpen = true;
    });
    _focusContent();
  }

  void _closeReport() {
    setState(() => _reportOpen = false);
    _focusContent();
  }

  Widget _serverBody() => ServerSettingsBody(
    section: _destination,
    onRestart: _onRestart,
    onReport: _openReport,
  );

  List<Widget> _serverSlivers() => [
    SliverToBoxAdapter(child: _serverBody()),
    const SliverToBoxAdapter(child: SizedBox(height: 32)),
  ];

  /// The two sections stand further apart than the rows within them.
  Widget _heading(String title, int count, double gutter, {Widget? action}) {
    final heading = Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: SettingsSearchAnchor.heading(
        title,
        child: Semantics(
          header: true,
          label: '$title, $count',
          excludeSemantics: true,
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(text: title, style: KalinkaTextStyles.settingsHeading),
                TextSpan(
                  text: ' · $count',
                  style: KalinkaTextStyles.sectionLabel.copyWith(
                    color: KalinkaColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(gutter, 24, gutter, 0),
      sliver: SliverToBoxAdapter(
        child: action == null
            ? heading
            : Row(
                children: [
                  Expanded(child: heading),
                  const SizedBox(width: 12),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: action,
                  ),
                ],
              ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  final String message;
  final VoidCallback? onRetry;
  const _Notice(this.message, {this.onRetry});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(message, style: KalinkaTextStyles.trayRowSublabel),
        if (onRetry != null) ...[
          const SizedBox(height: 14),
          KalinkaButton(
            key: const ValueKey('catalog-retry'),
            label: 'Try again',
            variant: KalinkaButtonVariant.neutral,
            size: KalinkaButtonSize.compact,
            onTap: onRetry,
          ),
        ],
      ],
    ),
  );
}
