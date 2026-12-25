import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data_model/data_model.dart' show RendererInfo;
import '../providers/renderer_host_provider.dart' show rendererIdentityProvider;
import '../providers/renderer_provider.dart';
import '../providers/renderer_settings_route_provider.dart';
import '../screens/renderer_settings_screen.dart';
import '../theme/app_theme.dart';
import 'kalinka_menu.dart';
import 'renderer_status.dart';
import 'renderer_switcher.dart';

/// Makes [child] a dropdown of the outputs, to open the settings of another.
/// Playback stays where it is; [showRendererPicker] moves it.
class OutputSettingsDropdown extends ConsumerStatefulWidget {
  final Widget child;

  const OutputSettingsDropdown({super.key, required this.child});

  @override
  ConsumerState<OutputSettingsDropdown> createState() =>
      _OutputSettingsDropdownState();
}

class _OutputSettingsDropdownState
    extends ConsumerState<OutputSettingsDropdown> {
  final _menu = MenuController();
  final _button = FocusNode(debugLabel: 'Output to edit');
  final _editedRow = FocusNode(debugLabel: 'Output being edited');

  @override
  void dispose() {
    _button.dispose();
    _editedRow.dispose();
    super.dispose();
  }

  void _toggle() {
    if (_menu.isOpen) {
      _menu.close();
      return;
    }
    final keyboard =
        _button.hasPrimaryFocus &&
        FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
    ref.read(rendererListProvider.notifier).refresh();
    _menu.open();
    if (keyboard) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _menu.isOpen) _editedRow.requestFocus();
      });
    }
  }

  Future<void> _edit(RendererInfo chosen) async {
    final route = ref.read(rendererSettingsRouteProvider.notifier);
    final open = route.current;
    if (chosen.rendererId == open?.rendererId ||
        !await RendererSettingsScreen.mayLeave(open) ||
        open != route.current) {
      return;
    }
    route.open(
      chosen.rendererId,
      chosen.friendlyName,
      fromSettings: open?.fromSettings ?? false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final width = math.min(
      MediaQuery.textScalerOf(context).scale(320),
      MediaQuery.sizeOf(context).width - 24,
    );
    return MenuAnchor(
      controller: _menu,
      childFocusNode: _button,
      consumeOutsideTap: true,
      crossAxisUnconstrained: false,
      alignmentOffset: const Offset(0, 4),
      style: kalinkaMenuStyle(context, width),
      menuChildren: [
        OutputSettingsList(editedRow: _editedRow, onChosen: _edit),
      ],
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: const ValueKey('settings-renderer-picker'),
          focusNode: _button,
          hoverDuration: Duration.zero,
          borderRadius: BorderRadius.circular(11),
          onTap: _toggle,
          child: widget.child,
        ),
      ),
    );
  }
}

/// The dropdown's rows: every output by name and state.
class OutputSettingsList extends ConsumerWidget {
  /// Focuses the output being edited, else the first.
  final FocusNode editedRow;
  final ValueChanged<RendererInfo> onChosen;

  const OutputSettingsList({
    super.key,
    required this.editedRow,
    required this.onChosen,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (renderers, loading) = ref.watch(
      rendererListProvider.select((s) => (s.renderers, s.loading)),
    );
    final editing = ref.watch(
      rendererSettingsRouteProvider.select((route) => route?.rendererId),
    );
    final ownId = ref.watch(rendererIdentityProvider).value?.rendererId;
    final focused = renderers.any((r) => r.rendererId == editing)
        ? editing
        : renderers.firstOrNull?.rendererId;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (renderers.isEmpty) NoOutputsNote(loading: loading),
        for (final renderer in renderers)
          _row(
            renderer,
            name: rendererDisplayName(
              renderer,
              isSelf: renderer.rendererId == ownId,
            ),
            edited: renderer.rendererId == editing,
            focusNode: renderer.rendererId == focused ? editedRow : null,
          ),
      ],
    );
  }

  Widget _row(
    RendererInfo renderer, {
    required String name,
    required bool edited,
    required FocusNode? focusNode,
  }) {
    // Settings are read from the renderer itself.
    final readable = renderer.isConnected && renderer.compatible;
    return MenuItemButton(
      key: ValueKey('output-to-edit-${renderer.rendererId}'),
      focusNode: focusNode,
      requestFocusOnHover: false,
      style: kalinkaMenuItemStyle,
      onPressed: readable ? () => onChosen(renderer) : null,
      trailingIcon: edited
          ? const Icon(
              Icons.check_rounded,
              size: 20,
              color: KalinkaColors.accent,
            )
          : null,
      child: Semantics(
        selected: edited,
        child: Opacity(
          opacity: readable ? 1 : 0.45,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 3,
              children: [
                Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
                RendererStatus(renderer),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
