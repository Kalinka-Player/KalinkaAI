import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/box_control_provider.dart';
import '../../providers/pinned_catalogs_provider.dart';
import '../../providers/source_modules_provider.dart';
import '../../theme/app_theme.dart';
import '../configuration_appearance.dart';
import '../tap_highlight.dart';
import '../sheet_anchor.dart';
import 'catalog_pin_button.dart';
import 'home_preview_choices.dart';

/// An anchored visual layout picker; choices save immediately and restart its idle timer.
class HomePreviewSwitch extends ConsumerWidget {
  final PinnedCatalog pin;
  final ValueChanged<VoidCallback?> onMenuChanged;
  const HomePreviewSwitch({
    super.key,
    required this.pin,
    required this.onMenuChanged,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) => PreviewSizeSwitch(
    id: pin.page.id!,
    title: pin.title,
    selected: pin.preview,
    choices: HomePreviewType.choices,
    onMenuChanged: onMenuChanged,
    onSelected: (type) => saveHomeChange(
      context,
      ref.read(pinnedCatalogsProvider.notifier).setPreview(pin.key, type),
    ),
  );
}

/// The same anchored picker can change a Home pin or a catalog shelf.
class PreviewSizeSwitch extends ConsumerStatefulWidget {
  final String id;
  final String title;
  final HomePreviewType selected;
  final List<HomePreviewType> choices;
  final ValueChanged<HomePreviewType> onSelected;
  final ValueChanged<VoidCallback?>? onMenuChanged;

  const PreviewSizeSwitch({
    super.key,
    required this.id,
    required this.title,
    required this.selected,
    required this.choices,
    required this.onSelected,
    this.onMenuChanged,
  });

  @override
  ConsumerState<PreviewSizeSwitch> createState() => _PreviewSizeSwitchState();
}

class _PreviewSizeSwitchState extends ConsumerState<PreviewSizeSwitch> {
  static final _activationKeys = {
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.space,
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.gameButtonA,
  };
  final _menu = MenuController();
  final _buttonFocus = FocusNode();
  final _choiceFocus = {
    for (final type in HomePreviewType.choices)
      type: FocusNode(debugLabel: 'Home preview ${type.name}'),
  };
  Timer? _idle;
  ServerStorageKey? _openedServer;

  void _resetIdle() {
    _idle?.cancel();
    _idle = Timer(const Duration(seconds: 3), () {
      if (mounted && _menu.isOpen) _menu.close();
    });
  }

  void _opened() {
    _openedServer = ref.read(serverStorageKeyProvider);
    widget.onMenuChanged?.call(_menu.close);
    _resetIdle();
    // A remote or keyboard has no other way into the choices than to start
    // on the current one. A tap leaves them unfocused, Shift-click included.
    final keys = HardwareKeyboard.instance.logicalKeysPressed;
    if (!keys.any(_activationKeys.contains)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _menu.isOpen) {
        _choiceFocus[widget.selected.choice]!.requestFocus();
      }
    });
  }

  void _closed() {
    _idle?.cancel();
    widget.onMenuChanged?.call(null);
  }

  @override
  void dispose() {
    _idle?.cancel();
    widget.onMenuChanged?.call(null);
    _buttonFocus.dispose();
    for (final node in _choiceFocus.values) {
      node.dispose();
    }
    super.dispose();
  }

  void _select(HomePreviewType type) {
    final server = ref.read(serverStorageKeyProvider);
    if (server == null || server != _openedServer) {
      _menu.close();
      return;
    }
    _resetIdle();
    widget.onSelected(type);
  }

  @override
  Widget build(BuildContext context) {
    final viewport = MediaQuery.sizeOf(context);
    final insets = SheetAnchor.paddingFor(
      SheetAnchor.elementOf(context),
      viewport.width,
    );
    final menuWidth =
        (viewport.width -
                insets.horizontal -
                2 * ConfigurationAppearance.gutter(context))
            .clamp(0.0, 500.0);
    final sourceColor =
        ref.watch(sourceDisplayInfoProvider)[sourceOfId(widget.id)]?.color ??
        KalinkaColors.accent;
    return MenuAnchor(
      controller: _menu,
      childFocusNode: _buttonFocus,
      consumeOutsideTap: true,
      onOpen: _opened,
      onClose: _closed,
      // The menu origin is its leading edge. Align its trailing edge with the
      // row's Unpin action, keeping both edges inside the panel's gutters.
      alignmentOffset: Offset(48 - menuWidth, 8),
      style: MenuStyle(
        maximumSize: WidgetStatePropertyAll(
          Size(menuWidth, viewport.height * .7),
        ),
        elevation: const WidgetStatePropertyAll(0),
        backgroundColor: const WidgetStatePropertyAll(
          KalinkaColors.surfaceRaised,
        ),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(12)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: KalinkaColors.borderDefault),
          ),
        ),
        alignment: AlignmentDirectional.bottomEnd,
      ),
      menuChildren: [
        Listener(
          onPointerDown: (_) => _resetIdle(),
          onPointerSignal: (_) => _resetIdle(),
          child: MouseRegion(
            onHover: (_) => _resetIdle(),
            // Hears the choices' keys without becoming a stop between them.
            child: Focus(
              canRequestFocus: false,
              skipTraversal: true,
              onKeyEvent: (_, _) {
                _resetIdle();
                return KeyEventResult.ignored;
              },
              child: SizedBox(
                key: const ValueKey('home-preview-switch-menu'),
                width: (menuWidth - 24).clamp(0.0, 476.0),
                child: HomePreviewGrid(
                  width: (menuWidth - 24).clamp(0.0, 476.0),
                  choices: widget.choices,
                  selected: widget.selected.choice,
                  sourceColor: sourceColor,
                  focusNodes: _choiceFocus,
                  onSelected: _select,
                ),
              ),
            ),
          ),
        ),
      ],
      builder: (_, controller, _) => IconButton(
        focusNode: _buttonFocus,
        tooltip: 'Preview for ${widget.title}',
        style: kalinkaIconButtonStyle.copyWith(
          backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
          // Returning null falls back to IconButton's focused overlay. MenuAnchor
          // restores focus after closing, so explicitly clear all idle states.
          overlayColor: WidgetStateProperty.resolveWith(
            (states) => kalinkaOverlay.resolve(states) ?? Colors.transparent,
          ),
        ),
        icon: Icon(homePreviewIcon(widget.selected), size: 22),
        onPressed: () =>
            controller.isOpen ? controller.close() : controller.open(),
      ),
    );
  }
}
