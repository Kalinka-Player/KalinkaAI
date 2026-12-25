import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/box_network.dart';
import '../data_model/presentation_schema.dart';
import '../data_model/renderer_config.dart';
import '../data_model/settings_destination.dart';
import '../data_model/settings_index.dart';
import '../data_model/storage.dart' show availableSharesHeading;
import 'address_change_provider.dart';
import 'app_update_provider.dart';
import 'box_control_provider.dart';
import 'box_power_off_timer_provider.dart';
import 'connection_settings_provider.dart';
import 'kalinka_player_api_provider.dart';
import 'kiosk_provider.dart';
import 'level_feed_provider.dart';
import 'modules_state_provider.dart';
import 'network_setup_api.dart';
import 'plugin_catalog_provider.dart';
import 'plugin_state.dart';
import 'release_notes_provider.dart';
import 'renderer_dashboard_sections.dart';
import 'renderer_provider.dart';
import 'renderer_settings_provider.dart';
import 'server_info_provider.dart';
import 'server_update_provider.dart';
import 'settings_provider.dart';
import 'supervisor_api.dart';
import 'soundcard_provider.dart';

/// Outside Audio output there may be no mounted editor. Read the connected
/// renderer once while search is open, without loading into an editor or
/// changing any staged edits.
final _rendererPreview = FutureProvider.autoDispose
    .family<RendererSettingsState, String>((ref, id) async {
      final config = await ref
          .watch(kalinkaProxyProvider)
          .getRendererConfig(id);
      return RendererSettingsState.fromSnapshot(config);
    }, retry: (_, _) => null);

/// Read capabilities once per search. Starting a Wi-Fi setup controller here
/// would poll the supervisor and could initiate a scan.
final _networkPreview = FutureProvider.autoDispose((ref) async {
  final endpoint = ref.watch(
    connectionSettingsProvider.select(
      (s) => s.baseUrl.replace(port: supervisorPort),
    ),
  );
  final api = ref.watch(networkSetupApiFactoryProvider)(endpoint);
  ref.onDispose(api.dispose);
  final data = await api.status();
  return (
    hotspot: data['hotspot'] == true,
    host: data['host_name'] != null,
    server: data['server_name'] != null,
    editable: data['host_name_editable'] == true,
    wired: data['network'] is Map && data['network']['kind'] == 'wired',
    wifi: data['available'] == true,
    enabled: data['wifi_enabled'] != false,
  );
}, retry: (_, _) => null);

void _network(SettingsIndex index, WidgetRef ref) {
  const page = SettingsDestination.network;
  final preview = ref.watch(_networkPreview);
  index.loading |= preview.isLoading;
  final status = preview.value;
  if (status == null) return;

  if (status.host) {
    index.add(
      page,
      'Local address',
      aliases: 'host name hostname .local',
      anchor: 'Local address',
    );
  }
  if ((status.host || status.hotspot) && (status.server || status.editable)) {
    index.add(
      page,
      'Rename',
      aliases: 'hostname host name streamer',
      anchor: 'Local address',
    );
  }
  if (status.hotspot) {
    if (status.wifi) {
      index.add(
        page,
        'Available networks',
        aliases: 'wifi wireless ssid',
        anchor: 'Available networks',
      );
      index.add(
        page,
        'Wi-Fi region',
        aliases: 'country',
        anchor: 'Wi-Fi region',
      );
    }
    return;
  }

  final addresses = ref.watch(boxNetworkProvider);
  index.loading |= addresses.isLoading;
  final interfaces = addresses.value?.interfaces ?? const <BoxInterface>[];
  if (status.wired || interfaces.any((i) => i.kind == BoxInterfaceKind.wired)) {
    index.add(page, 'Ethernet', aliases: 'wired', anchor: 'Ethernet');
  }
  if (status.wifi || interfaces.any((i) => i.kind == BoxInterfaceKind.wifi)) {
    index.add(page, 'Wi-Fi', aliases: 'wireless', anchor: 'Wi-Fi');
    void wifiRow(String title, [String aliases = '']) => index.add(
      page,
      title,
      parents: const ['Wi-Fi'],
      aliases: aliases,
      anchor: title,
    );
    if (status.wifi) {
      wifiRow('Enable Wi-Fi', 'radio');
      if (status.enabled) {
        wifiRow('Network', 'available networks wireless ssid');
        wifiRow('Wi-Fi region', 'country');
      }
    }
    if (status.enabled &&
        ref.watch(boxControlProvider).value?.info.forgetsNetworks == true) {
      wifiRow('Saved networks', 'forget');
    }
  }
  for (final iface in interfaces) {
    if (iface.kind == BoxInterfaceKind.wifi && !status.enabled) continue;
    index.add(
      page,
      'IP configuration',
      parents: [interfaceLabel(iface, interfaces)],
      aliases: 'IPv4 fixed static manual address automatic DHCP subnet mask gateway DNS',
      anchor: iface.addressAnchor,
    );
  }
}

SettingsIndex settingsIndex(
  WidgetRef ref,
  List<SettingsDestination> entries,
  String? rendererId,
) {
  final index = SettingsIndex();
  final server = entries.contains(SettingsDestination.server);
  for (final item in entries) {
    index.add(
      item,
      item.title,
      aliases: [
        if (server) item.group,
        switch (item) {
          SettingsDestination.server => 'server maintenance',
          SettingsDestination.network =>
            'hostname host name ethernet wifi local address',
          SettingsDestination.sources => 'library streaming services',
          SettingsDestination.devices => 'amplifiers receivers',
          SettingsDestination.display => 'screen kiosk full-screen now playing',
          SettingsDestination.output => 'renderer',
          SettingsDestination.drives => 'mounts USB disk NAS',
          SettingsDestination.power => 'shutdown reboot',
          SettingsDestination.expert => 'advanced server',
          _ => '',
        },
      ].join(' '),
    );
  }
  if (server) {
    _streamer(index, ref, entries);
    _plugins(index, ref);
  }
  if (entries.contains(SettingsDestination.support)) {
    const page = SettingsDestination.support;
    void item(String title, String group, String aliases) => index.add(
      page,
      title,
      parents: [group],
      anchor: title,
      aliases: aliases,
    );
    index.add(page, 'Troubleshooting', anchor: 'Troubleshooting');
    item(
      'Report a problem',
      'Troubleshooting',
      'bug error feedback github diagnostics',
    );
    item('Export recent logs', 'Troubleshooting', 'zip download diagnostics');
    index.add(page, 'Resources', anchor: 'Resources');
    item('Documentation', 'Resources', 'installation guide setup');
    item('Known app issues', 'Resources', 'github bugs client');
    item('Known server issues', 'Resources', 'github bugs playback');
  }
  if (entries.contains(SettingsDestination.display)) {
    void displayRow(String title, [String aliases = '']) => index.add(
      SettingsDestination.display,
      title,
      anchor: title,
      aliases: aliases,
    );
    if (ref.watch(localDisplayKioskProvider)) {
      displayRow('Return to now playing', 'resume idle timeout');
      displayRow('Blank screen after', 'sleep timeout');
    } else {
      displayRow('Idle timeout', 'screen sleep timer');
      displayRow('When idle', 'dim black blank screen');
    }
    displayRow('Time format', 'clock 12hr 24hr');
    displayRow('Date format', 'clock calendar');
    if (ref.watch(meterStylesProvider).isNotEmpty) {
      displayRow('Now Playing shows', 'meters spectrum cover');
    }
    displayRow('Pixel shift', 'burn-in');
    if (ref.watch(kioskLaunchProvider)) displayRow('On-screen keyboard');
  }
  if (entries.contains(SettingsDestination.output)) {
    final active = rendererId == null
        ? ref.watch(rendererListProvider.select((s) => s.active))
        : null;
    final id =
        rendererId ??
        (active != null && active.isConnected && active.compatible
            ? active.rendererId
            : null);
    if (id != null) {
      final box = ref.watch(rendererSoundcardBoxProvider(id)).value;
      if (box != null &&
          ref.watch(soundcardReportProvider(box)).value != null) {
        index.add(
          SettingsDestination.output,
          'Sound card',
          aliases: 'HAT DAC',
          anchor: 'Sound card',
        );
      }
    }
    if (rendererId != null) {
      final state = ref.watch(rendererSettingsProvider(rendererId));
      index.loading |= state.loading;
      _output(index, state);
    } else if (id != null) {
      final state = ref.watch(_rendererPreview(id));
      index.loading |= state.isLoading;
      if (state.value case final value?) _output(index, value);
    }
  }
  return index;
}

void _streamer(
  SettingsIndex index,
  WidgetRef ref,
  List<SettingsDestination> entries,
) {
  const general = SettingsDestination.server;
  const power = SettingsDestination.power;
  const drives = SettingsDestination.drives;
  const network = SettingsDestination.network;
  final sections = ref.watch(configurationSectionsProvider);
  void heading(String title, {String aliases = ''}) =>
      index.add(general, title, aliases: aliases, anchor: title);
  void row(String title, String group, {String aliases = ''}) => index.add(
    general,
    title,
    parents: [group],
    aliases: aliases,
    anchor: group == 'Streamer details' ? group : title,
  );
  heading('Streamer details');
  row('Server address', 'Streamer details');
  if (sections.serviceName case final field?) {
    index.add(
      general,
      field.label,
      aliases: 'rename server name',
      anchor: 'Streamer details',
    );
  }
  row('Server version', 'Streamer details');
  for (final field in sections.details) {
    row(field.label, 'Streamer details');
  }
  final supervisor = entries.contains(network);
  if (supervisor) {
    index.add(general, 'Time zone', aliases: 'timezone', anchor: 'Time zone');
    _network(index, ref);
  }
  index.schema(general, sections: sections.server);
  if (entries.contains(SettingsDestination.queue)) {
    index.schema(
      SettingsDestination.queue,
      sections: sections.queue,
      showTitles: sections.queue.length > 1,
    );
  }
  if (entries.contains(drives)) {
    index.schema(drives, sections: sections.storage);
    if (ref.watch(storageDevicesSupportedProvider)) {
      for (final title in [
        'On this streamer',
        'USB',
        'Saved network shares',
        availableSharesHeading,
      ]) {
        index.add(drives, title, anchor: title);
      }
      index.add(
        drives,
        'Add network share',
        aliases: 'SMB NFS NAS mount',
        anchor: availableSharesHeading,
      );
    }
  }
  final update = ref.watch(serverUpdateProvider).value;
  final app = ref.watch(appUpdateProvider).value;
  final hasNotes = ref.watch(releaseNotesProvider).value?.isNotEmpty == true;
  if (app != null ||
      sections.updates.isNotEmpty ||
      hasNotes ||
      (update != null &&
          (!update.updateAvailable || update.upgradeSupported))) {
    heading('Software updates', aliases: 'version install');
    if (app != null) {
      row(app.title, 'Software updates', aliases: app.action);
    }
    if (update?.canUpgrade == true) {
      row('Streamer software', 'Software updates', aliases: 'review update');
    }
    if (hasNotes) {
      row(
        'Release notes',
        'Software updates',
        aliases: 'whats new changelog version',
      );
    }
    if (sections.updates.isNotEmpty) {
      row('Automatic updates', 'Software updates');
    }
  }
  heading('Diagnostics');
  row('Download server logs', 'Diagnostics');
  if (supervisor && !ref.watch(localDisplayKioskProvider)) {
    row('Streamer dashboard', 'Diagnostics', aliases: 'supervisor');
  }
  if (kIsWeb) row('Use WebAssembly', 'Diagnostics');
  index.add(power, 'Restart Kalinka', aliases: 'restart server');
  if (!supervisor) return;
  final control = ref.watch(boxControlProvider).value;
  if (control?.offers(BoxAction.reboot) == true) {
    index.add(
      power,
      'Restart streamer',
      aliases: 'reboot',
      anchor: 'Restart streamer',
    );
  }
  if (control?.offers(BoxAction.powerOff) == true) {
    index.add(
      power,
      'Power off streamer',
      aliases: 'shut down',
      anchor: 'Power off streamer',
    );
    if (ref.watch(boxPowerOffTimerAvailableProvider)) {
      final schema = ref.watch(settingsProvider.select((s) => s.schema));
      for (final path in boxPowerOffPaths) {
        if (schema?.field(path) case final field?) {
          index.add(
            power,
            field.label,
            aliases: 'inactivity timer',
            anchor: field.label,
          );
        }
      }
    }
  }
}

void _plugins(SettingsIndex index, WidgetRef ref) {
  final modules = ref.watch(modulesStateProvider).value;
  final settings = ref.watch(settingsProvider);
  final catalog = ref.watch(pluginCatalogAvailableProvider)
      ? ref.watch(pluginCatalogProvider).value
      : null;
  final plugins = pluginsWithInstalledModules(
    catalog?.plugins ?? const [],
    modules,
    settings.schema,
  );
  final updates = ref.watch(pluginUpdatesProvider).value;
  final updatesPerPage = <SettingsDestination, int>{};
  for (final plugin in plugins) {
    final devices = plugin.isDevice;
    final page = devices
        ? SettingsDestination.devices
        : SettingsDestination.sources;
    final state = PluginState.of(
      plugin,
      modules: modules,
      settings: settings,
      update: updates?[plugin.id],
    );
    if (state.update != null) {
      updatesPerPage[page] = (updatesPerPage[page] ?? 0) + 1;
    } else {
      final heading = state.installed
          ? (devices ? 'Your controls' : 'Your sources')
          : (devices ? 'More controls' : 'More sources');
      index.add(page, heading, anchor: heading);
    }
    index.add(page, plugin.name, plugin: plugin, about: !state.installed);
    final module = state.module;
    if (!state.installed || module == null || !state.hasSettings) continue;
    index.schema(
      page,
      plugin: plugin,
      parents: [plugin.name],
      fields: module.fields,
      collections: module.collections,
      sections: module.sections,
      hidden: {
        ?state.enabledPath,
        for (final c in module.allCollections) ...[...c.replaces, ?c.status],
      },
    );
  }
  for (final entry in updatesPerPage.entries) {
    final title = entry.value == 1 ? 'Update available' : 'Updates available';
    index.add(entry.key, title, anchor: title);
  }
}

void _output(SettingsIndex index, RendererSettingsState state) {
  const output = SettingsDestination.output;
  if (!state.loaded) return;
  if (state.outputFields.isNotEmpty) {
    index.add(
      output,
      outputExpertPage.title,
      rendererPage: outputExpertPage.id,
      aliases: 'expert advanced renderer',
    );
  }
  if (state.sections.isEmpty && !state.hasRoomEq) return;
  final groups = rendererDashboardSections(state);
  void group(String title, Iterable<FieldSpec> fields, {bool visible = false}) {
    if (!visible && fields.isEmpty) return;
    index.add(output, title, anchor: title);
    for (final field in fields) {
      index.add(output, field.label, parents: [title], anchor: field.path);
    }
  }

  index.add(
    output,
    outputToEdit,
    anchor: outputToEdit,
    aliases: [
      'current renderer',
      if (groups.nameField != null) 'rename name',
    ].join(' '),
  );
  group(
    'Device & speakers',
    groups.devices,
    visible: groups.subwoofer.isNotEmpty || groups.limits.isNotEmpty,
  );
  if (groups.limits.isNotEmpty) {
    index.add(
      output,
      'Output limits',
      aliases: groups.limits.map((f) => f.label).join(' '),
      anchor: 'Output limits',
    );
  }
  if (groups.subwoofer.isNotEmpty) {
    const page = 'Speaker configuration';
    index.add(output, page, rendererPage: 'speakers');
    final paths = groups.subwoofer.map((f) => f.path).toSet();
    for (final name in [
      if (paths.contains(RendererConfigField.speakerMap)) 'Channel mapping',
      if (paths.contains(RendererConfigField.subwoofer)) 'Subwoofer',
      if (paths.contains(RendererConfigField.crossover)) 'Crossover frequency',
    ]) {
      index.add(
        output,
        name,
        parents: [page],
        rendererPage: 'speakers',
        anchor: name,
      );
    }
  }
  final conversion = state.conversion;
  group(
    'Sound processing',
    groups.processing,
    visible: state.hasRoomEq || conversion != null,
  );
  // Direct output disables the links to both pages. Show where to turn it off
  // instead of bypassing that guard.
  if (conversion != null) {
    final page = audioConversionPage;
    index.add(
      output,
      page.title,
      aliases: 'transcoder transcoding resample direct output',
      rendererPage: groups.direct ? null : page.id,
      anchor: groups.direct ? 'Sound processing' : null,
    );
    if (!groups.direct) {
      for (final field in conversion.fields) {
        index.add(
          output,
          field.label,
          parents: [page.title],
          rendererPage: page.id,
          anchor: field.path,
        );
      }
    }
  }
  if (state.hasRoomEq) {
    if (groups.direct) {
      index.add(
        output,
        'Room EQ',
        aliases: 'direct output',
        anchor: 'Sound processing',
      );
    } else {
      index.add(output, 'Room EQ', rendererPage: 'room-eq');
      void eq(String title, {String aliases = '', String? anchor}) => index.add(
        output,
        title,
        parents: ['Room EQ'],
        aliases: aliases,
        rendererPage: 'room-eq',
        anchor: SettingsSearchResult.roomEqCard(anchor ?? title),
      );
      if (state.values.containsKey('dsp.bypass')) eq('Bypass DSP');
      if (state.hasHeadroom) eq('Headroom', aliases: 'preamp gain');
      if (state.hasPeq || state.firResponse != null) eq('Filter response');
      if (state.hasPeq) {
        if (state.values.containsKey('dsp.enabled')) {
          eq('Enable PEQ', anchor: 'Filter response');
        }
        eq('Parametric bands', aliases: 'parametric EQ PEQ frequency gain Q');
        eq('EQ preset');
        if (state.writable('dsp.profile')) {
          eq('Save preset', anchor: 'EQ preset');
          eq('Import REW', anchor: 'EQ preset');
        }
      }
      if (state.hasFir) {
        eq('FIR Convolution', aliases: 'impulse response REW FIR filter');
        if (state.supportsFirImport &&
            state.writable(RendererConfigField.rewFirProfile)) {
          eq('Import impulse WAV', anchor: 'FIR Convolution');
        }
      }
    }
  }
  group('DSD', groups.available['dsd'] ?? const []);
  group('Volume', groups.volume);
  group('Connected device', groups.connected);
  if (groups.extra.isNotEmpty) {
    index.add(output, 'Renderer settings', anchor: 'Renderer settings');
  }
  for (final section in groups.extra) {
    final page = 'renderer-${section.id}';
    index.add(output, section.title, rendererPage: page);
    for (final field in groups.available[section.id]!) {
      index.add(
        output,
        field.label,
        parents: [section.title],
        rendererPage: page,
        anchor: field.path,
      );
    }
  }
  index.add(output, 'Tools', anchor: 'Tools');
  index.add(
    output,
    'Speaker test',
    parents: ['Tools'],
    anchor: 'Speaker test',
    aliases: 'test tone',
  );
  index.add(
    output,
    'Signal path',
    anchor: 'Signal path',
    aliases: 'playback chain',
  );
}
