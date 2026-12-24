import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:virtual_keypad/virtual_keypad.dart';

import '../../providers/on_screen_keyboard_provider.dart';
import '../../providers/kiosk_provider.dart';
import 'keyboard_choice_navigation.dart';
import '../../theme/app_theme.dart';
import 'keyboard_accent_picker.dart';
import 'keyboard_language_picker.dart';
import 'keyboard_presentation_scope.dart';
import 'on_screen_input_control.dart';
import 'app_keyboard_navigation.dart';

const _maxKeyboardWidth = 900.0;
const _maxKeyboardHeightFraction = 0.37;
const _maxCharacterKeyAspectRatio = 2.0;
const _keyboardRowGap = 6.0;
const _keyboardColumnGap = 4.0;
const _keyboardLabelSize = 24.0;
const _keyboardToolbarHeight = 48.0;
const _keyboardToolbarWidth = 52.0;

/// Mounted above the app Navigator so fields in routes, dialogs and sheets all
/// use the same keyboard. Only the panel covers content; a keyboard inset lets
/// editors and sheets keep their active fields above it.
class OnScreenKeyboardHost extends ConsumerStatefulWidget {
  const OnScreenKeyboardHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<OnScreenKeyboardHost> createState() =>
      _OnScreenKeyboardHostState();
}

class _OnScreenKeyboardHostState extends ConsumerState<OnScreenKeyboardHost>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final OnScreenInputControl _input;
  final _presentation = KeyboardPresentationController();
  final _panel = GlobalKey<_KeyboardPanelState>();
  // OK may close the panel on key-down. Its repeat and release still belong here.
  PhysicalKeyboardKey? _heldOk;
  late final AnimationController _motion;
  late final CurvedAnimation _reveal;
  late final Animation<Offset> _slide;
  late bool _enabled;
  bool _refreshPending = false;
  bool _platformKeyboardUp = false;
  bool _requested = false;
  bool _panelMounted = false;
  int _presentationRevision = 0;
  final _keyboardNavigatorKey = GlobalKey<NavigatorState>();
  Completer<String?>? _languageChoice;
  List<KeyboardLanguage> _languageOptions = const [];
  String _selectedLanguage = 'en';
  Offset _languageOrigin = Offset.zero;

  Future<String?> _showLanguages(
    BuildContext context,
    List<String> codes,
    String selected,
    Offset origin,
  ) {
    if (_languageChoice != null) return _languageChoice!.future;
    final choice = Completer<String?>();
    setState(() {
      _languageChoice = choice;
      _languageOptions = [
        for (final code in codes)
          ?KeyboardLayoutProvider.instance.getLanguage(code),
      ];
      _selectedLanguage = selected;
      final host = this.context.findRenderObject()! as RenderBox;
      _languageOrigin = host.globalToLocal(origin);
    });
    return choice.future;
  }

  void _closeLanguages([String? selected]) {
    final choice = _languageChoice;
    if (choice == null) return;
    setState(() => _languageChoice = null);
    choice.complete(selected);
  }

  @override
  void initState() {
    super.initState();
    _motion = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
      reverseDuration: const Duration(milliseconds: 140),
    );
    _reveal = CurvedAnimation(
      parent: _motion,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _slide = Tween(
      begin: const Offset(0, 1),
      end: Offset.zero,
    ).animate(_reveal);
    initializeKeyboardLayouts();
    _input = OnScreenInputControl(
      onChanged: _refresh,
      onEditingFinished: () {
        if (ref.read(localDisplayKioskProvider)) {
          AppKeyboardTextEntry.finishEditing();
        }
      },
    );
    _enabled = ref.read(onScreenKeyboardProvider);
    _presentation.usesPlatformKeyboard = !_enabled;
    WidgetsBinding.instance.addObserver(this);
    FocusManager.instance.addListener(_platformFocusChanged);
    if (_enabled) TextInput.setInputControl(_input);
    ref.listenManual(onScreenKeyboardProvider, (_, enabled) {
      // Installing a control does not attach an already-focused input client.
      // Reconnect it so both our adapter and the platform get the new config.
      final focus = FocusManager.instance.primaryFocus;
      focus?.unfocus();
      if (enabled) {
        TextInput.setInputControl(_input);
      } else {
        TextInput.restorePlatformInputControl();
        _input.hide();
      }
      _presentation.usesPlatformKeyboard = !enabled;
      if (enabled && !_requested) unawaited(_presentation.setActive(false));
      setState(() => _enabled = enabled);
      _refresh();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && focus?.context?.mounted == true) focus!.requestFocus();
      });
    });
    FocusManager.instance.addEarlyKeyEventHandler(_onKeyEvent);
  }

  @override
  void didChangeMetrics() {
    if (_enabled) return;
    final up = View.of(context).viewInsets.bottom > 0;
    if (up == _platformKeyboardUp) return;
    _platformKeyboardUp = up;
    // Android Back can dismiss the IME without finishing the field. Release
    // that editor so tapping it again uses the same opening transition.
    final focus = FocusManager.instance.primaryFocus;
    if (!up && focus is SettingsEditingFocusNode) focus.unfocus();
    unawaited(_presentation.setActive(up));
  }

  void _platformFocusChanged() {
    if (_enabled || !_presentation.active || _platformKeyboardUp) return;
    final focus = FocusManager.instance.primaryFocus?.context;
    if (focus?.findAncestorStateOfType<EditableTextState>() == null) {
      unawaited(_presentation.setActive(false));
    }
  }

  KeyEventResult _onKeyEvent(KeyEvent event) {
    if (event.synthesized) return KeyEventResult.ignored;
    if (_heldOk == event.physicalKey && event is! KeyDownEvent) {
      if (event is KeyUpEvent) _heldOk = null;
      return KeyEventResult.handled;
    }
    if (!_enabled || !_input.visible || !TickerMode.valuesOf(context).enabled) {
      return KeyEventResult.ignored;
    }
    final navigator = _keyboardNavigatorKey.currentState;
    if (event.logicalKey == LogicalKeyboardKey.escape &&
        event is KeyDownEvent) {
      if (_languageChoice != null) {
        _closeLanguages();
      } else if (navigator != null && navigator.canPop()) {
        navigator.pop();
      } else {
        _dismiss();
      }
      return KeyEventResult.handled;
    }
    if (!ref.read(localDisplayKioskProvider)) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (!isKeyboardSelectKey(key) &&
        !keyboardArrowKeys.contains(key) &&
        key != LogicalKeyboardKey.tab) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent && isKeyboardSelectKey(key)) {
      _heldOk = event.physicalKey;
    }
    if (event is! KeyUpEvent &&
        _languageChoice == null &&
        navigator?.canPop() != true) {
      _panel.currentState?.handleRemoteKey(event);
    }
    // Keep the editor's input connection alive while the visible keypad owns
    // navigation, including at its edges and during the opening animation.
    return KeyEventResult.handled;
  }

  void _dismiss() {
    if (!AppKeyboardTextEntry.finishEditing()) _input.dismiss();
  }

  void _refresh() {
    if (!mounted || _refreshPending) return;
    _refreshPending = true;
    // Text input can attach during layout or rebuild. Defer the host update.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshPending = false;
      if (!mounted) return;
      setState(() {});
      final visible = _enabled && _input.visible;
      if (visible != _requested) unawaited(_setVisible(visible));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _motion.isCompleted) _revealFocusedField();
      });
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _setVisible(bool visible) async {
    _requested = visible;
    if (!visible) _closeLanguages();
    final revision = ++_presentationRevision;
    bool current() => mounted && revision == _presentationRevision;
    try {
      if (visible) {
        // The shell returns when its bar is gone. No scrim or modal route is
        // added: catalogue filters and their results remain interactive.
        await _presentation.setActive(true);
        if (!current()) return;
        setState(() => _panelMounted = true);
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted || revision != _presentationRevision) return;
        if (MediaQuery.disableAnimationsOf(context)) {
          _motion.value = 1;
        } else {
          await _motion.forward().orCancel;
        }
        if (current()) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _revealFocusedField();
          });
        }
      } else {
        if (MediaQuery.disableAnimationsOf(context)) {
          _motion.value = 0;
        } else {
          await _motion.reverse().orCancel;
        }
        if (!current()) return;
        setState(() => _panelMounted = false);
        await _presentation.setActive(false);
      }
    } on TickerCanceled {
      // A newer focus change or disposal superseded this transition.
    }
  }

  void _revealFocusedField({BuildContext? resizedViewport}) {
    if (!_enabled || !_input.visible) return;
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused != null && focused.mounted) {
      // The editable's focus node is inside its decoration. Reveal the whole
      // field, including its border and any trailing password/clear control.
      final field =
          focused.findAncestorStateOfType<State<TextField>>()?.context ??
          focused;
      if (resizedViewport != null &&
          Scrollable.maybeOf(field, axis: Axis.vertical)?.notificationContext !=
              resizedViewport) {
        return;
      }
      Scrollable.ensureVisible(
        field,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    FocusManager.instance.removeListener(_platformFocusChanged);
    _languageChoice?.complete(null);
    FocusManager.instance.removeEarlyKeyEventHandler(_onKeyEvent);
    if (_enabled) TextInput.restorePlatformInputControl();
    _reveal.dispose();
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final remote = ref.watch(localDisplayKioskProvider);
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = math
            .min(260.0, constraints.maxHeight * _maxKeyboardHeightFraction)
            .floorToDouble();
        final toolbarAbove = constraints.maxHeight > constraints.maxWidth;
        final keyAreaHeight = math.max(
          0.0,
          height -
              media.padding.bottom -
              (toolbarAbove ? _keyboardToolbarHeight : 0),
        );
        // Allow up to 2:1 letter keys in the standard four-row, ten-column
        // layout. Include outer gaps and the toolbar in the panel width, so
        // the surface ends at the keys instead of leaving empty side bands.
        final letterHeight = math.max(
          0.0,
          (keyAreaHeight - 5 * _keyboardRowGap) / 4,
        );
        final preferredWidth =
            10 * letterHeight * _maxCharacterKeyAspectRatio +
            11 * _keyboardColumnGap +
            (toolbarAbove ? 0 : _keyboardToolbarWidth) +
            media.padding.horizontal;
        final width = math.min(
          constraints.maxWidth,
          math.min(_maxKeyboardWidth, preferredWidth),
        );
        return Stack(
          fit: StackFit.expand,
          children: [
            AnimatedBuilder(
              animation: _reveal,
              builder: (context, child) {
                final inset = _panelMounted ? height * _reveal.value : 0.0;
                return MediaQuery(
                  data: media.copyWith(
                    padding: media.padding.copyWith(
                      bottom: math.max(0, media.padding.bottom - inset),
                    ),
                    viewInsets: media.viewInsets.copyWith(
                      bottom: math.max(media.viewInsets.bottom, inset),
                    ),
                  ),
                  child: child!,
                );
              },
              child: KeyboardPresentationScope(
                controller: _presentation,
                child: NotificationListener<ScrollMetricsNotification>(
                  onNotification: (notification) {
                    // Staging the first edit can add an Apply bar below the
                    // list, shrinking the field's viewport after opening.
                    if (_motion.isCompleted &&
                        notification.metrics.axis == Axis.vertical) {
                      _revealFocusedField(
                        resizedViewport: notification.context,
                      );
                    }
                    return false;
                  },
                  child: widget.child,
                ),
              ),
            ),
            if (_panelMounted)
              Positioned(
                bottom: 0,
                left: (constraints.maxWidth - width) / 2,
                width: width,
                height: height,
                child: SlideTransition(
                  position: _slide,
                  child: RepaintBoundary(
                    child: IgnorePointer(
                      ignoring: !_requested,
                      child: SizedBox(
                        key: const ValueKey('on-screen-keyboard'),
                        child: TextFieldTapRegion(
                          child: ExcludeFocus(
                            // Key previews and accents keep editing focus.
                            child: DefaultTextStyle(
                              style: KalinkaTextStyles.trayRowLabel,
                              child: HeroControllerScope.none(
                                child: Navigator(
                                  key: _keyboardNavigatorKey,
                                  requestFocus: false,
                                  // First-row key previews may rise above the
                                  // panel; only the panel itself reserves space.
                                  clipBehavior: Clip.none,
                                  pages: [
                                    MaterialPage<void>(
                                      child: _KeyboardPanel(
                                        key: _panel,
                                        remote: remote && _requested,
                                        dismiss: _dismiss,
                                        input: _input,
                                        languagePicker: _showLanguages,
                                        toolbarAbove: toolbarAbove,
                                        height: math.max(
                                          0,
                                          height - media.padding.bottom,
                                        ),
                                      ),
                                    ),
                                  ],
                                  onDidRemovePage: (_) {},
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (_languageChoice != null)
              HeroControllerScope.none(
                child: Navigator(
                  requestFocus: false,
                  pages: [
                    MaterialPage<void>(
                      child: KeyboardLanguagePicker(
                        remote: remote,
                        languages: _languageOptions,
                        selectedCode: _selectedLanguage,
                        origin: _languageOrigin,
                        onSelected: _closeLanguages,
                        onCancel: _closeLanguages,
                      ),
                    ),
                  ],
                  onDidRemovePage: (_) {},
                ),
              ),
          ],
        );
      },
    );
  }
}

class _KeyboardPanel extends StatefulWidget {
  const _KeyboardPanel({
    super.key,
    required this.remote,
    required this.dismiss,
    required this.input,
    required this.height,
    required this.languagePicker,
    required this.toolbarAbove,
  });

  final bool remote;
  final VoidCallback dismiss;
  final OnScreenInputControl input;
  final double height;
  final VirtualKeypadLanguagePicker languagePicker;
  final bool toolbarAbove;

  @override
  State<_KeyboardPanel> createState() => _KeyboardPanelState();
}

enum _ToolbarKey { hide, submit }

class _KeyboardPanelState extends State<_KeyboardPanel> {
  final _grid = VirtualKeypadDpadController();
  _ToolbarKey? _toolbar;

  // Numbers have no action key. Multiline uses its grid key for a line break.
  bool get _needsToolbarSubmit =>
      _type == KeyboardType.custom || _type == KeyboardType.multiline;

  @override
  void didUpdateWidget(_KeyboardPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_toolbar == _ToolbarKey.submit && !_needsToolbarSubmit) _toolbar = null;
  }

  void handleRemoteKey(KeyEvent event) {
    final key = event.logicalKey;
    final toolbar = _toolbar;
    final above = widget.toolbarAbove;
    if (toolbar == null) {
      if (_grid.handleKeyEvent(event)) return;
      if (key ==
              (above
                  ? LogicalKeyboardKey.arrowUp
                  : LogicalKeyboardKey.arrowRight) ||
          key == LogicalKeyboardKey.tab) {
        setState(
          () => _toolbar = _needsToolbarSubmit
              ? _ToolbarKey.submit
              : _ToolbarKey.hide,
        );
      }
    } else if (isKeyboardSelectKey(key)) {
      if (event is KeyDownEvent) {
        if (toolbar == _ToolbarKey.hide) {
          widget.dismiss();
        } else {
          setState(() => _toolbar = null);
          input.submit();
        }
      }
    } else if (key ==
            (above
                ? LogicalKeyboardKey.arrowDown
                : LogicalKeyboardKey.arrowLeft) ||
        key == LogicalKeyboardKey.tab) {
      setState(() => _toolbar = null);
    } else if (key ==
        (above ? LogicalKeyboardKey.arrowLeft : LogicalKeyboardKey.arrowUp)) {
      setState(() => _toolbar = _ToolbarKey.hide);
    } else if (_needsToolbarSubmit &&
        key ==
            (above
                ? LogicalKeyboardKey.arrowRight
                : LogicalKeyboardKey.arrowDown)) {
      setState(() => _toolbar = _ToolbarKey.submit);
    }
  }

  OnScreenInputControl get input => widget.input;

  ButtonStyle? _toolbarStyle(_ToolbarKey key) =>
      widget.remote && _toolbar == key
      ? IconButton.styleFrom(
          side: const BorderSide(color: KalinkaColors.textPrimary, width: 2),
        )
      : null;

  KeyboardType get _type {
    final type = input.configuration.inputType;
    if (type.index == TextInputType.number.index) return KeyboardType.custom;
    if (type == TextInputType.emailAddress) return KeyboardType.emailAddress;
    if (type == TextInputType.url) return KeyboardType.url;
    if (type == TextInputType.phone) return KeyboardType.phone;
    if (input.action == TextInputAction.newline) return KeyboardType.multiline;
    return KeyboardType.text;
  }

  KeyboardLayout get _numbers => [
    for (final row in ['123', '456', '789'])
      [for (final digit in row.split('')) VirtualKey.character(text: digit)],
    [
      if (input.configuration.inputType.signed == true)
        VirtualKey.character(text: '-'),
      VirtualKey.character(text: '0'),
      if (input.configuration.inputType.decimal == true)
        VirtualKey.character(text: '.'),
      VirtualKey.action(action: KeyAction.backSpace),
    ],
  ];

  String get _actionLabel => switch (input.action) {
    TextInputAction.search => 'Search',
    TextInputAction.next => 'Next',
    TextInputAction.previous => 'Previous',
    TextInputAction.go => 'Go',
    TextInputAction.send => 'Send',
    _ => 'Done',
  };

  IconData get _actionIcon => switch (input.action) {
    TextInputAction.search => Icons.search_rounded,
    TextInputAction.next => Icons.keyboard_tab_rounded,
    TextInputAction.previous => Icons.arrow_back_rounded,
    TextInputAction.go => Icons.arrow_forward_rounded,
    TextInputAction.send => Icons.send_rounded,
    _ => Icons.check_rounded,
  };

  @override
  Widget build(BuildContext context) => Material(
    color: KalinkaColors.surfaceDialog,
    borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
    clipBehavior: Clip.antiAlias,
    child: SafeArea(
      top: false,
      // Keep the keypad in the same element slot when changing orientation,
      // preserving Shift, symbol pages and any open picker during resizing.
      child: Flex(
        direction: widget.toolbarAbove ? Axis.vertical : Axis.horizontal,
        verticalDirection: VerticalDirection.up,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: VirtualKeypad(
              type: _type,
              enableDpadNavigation: widget.remote && _toolbar == null,
              dpadController: _grid,
              customLayout: _type == KeyboardType.custom ? _numbers : null,
              inputAction: input.action,
              availableLanguages: KeyboardLayoutProvider.instance.languageCodes
                  .toList(growable: false),
              height: math.max(
                0,
                widget.height -
                    (widget.toolbarAbove ? _keyboardToolbarHeight : 0),
              ),
              accentPicker: (context, options, position) =>
                  showKeyboardAccentPicker(
                    context,
                    options,
                    position,
                    remote: widget.remote,
                  ),
              enableLanguageKey: true,
              languagePicker: widget.languagePicker,
              // Render keys only. The host owns TextInputControl and routes
              // accepted edits, so standalone/scope mode must stay off.
              onKeyPressedWithText: input.onKey,
              feedback: KeyFeedback.none,
              animationDuration: Duration.zero,
              theme: VirtualKeypadTheme(
                backgroundColor: KalinkaColors.surfaceDialog,
                keyColor: KalinkaColors.surfaceElevated,
                actionKeyColor: KalinkaColors.surfaceOverlay,
                keyTextColor: KalinkaColors.textPrimary,
                keyTextStyle: KalinkaTextStyles.trayRowLabel.copyWith(
                  fontSize: _keyboardLabelSize,
                ),
                keyTextSize: _keyboardLabelSize,
                focusBorderColor: KalinkaColors.textPrimary,
                focusBorderWidth: 2,
                focusColor: KalinkaColors.surfaceOverlay,
                keyBorderRadius: 8,
                keyShadow: false,
                horizontalGap: _keyboardColumnGap,
                verticalGap: _keyboardRowGap,
                splashColor: KalinkaColors.textPrimary.withValues(alpha: 0.3),
              ),
            ),
          ),
          SizedBox(
            width: widget.toolbarAbove ? null : _keyboardToolbarWidth,
            height: widget.toolbarAbove ? _keyboardToolbarHeight : null,
            child: Flex(
              direction: widget.toolbarAbove ? Axis.horizontal : Axis.vertical,
              children: [
                IconButton(
                  key: const ValueKey('hide-on-screen-keyboard'),
                  tooltip: 'Hide keyboard',
                  style: _toolbarStyle(_ToolbarKey.hide),
                  onPressed: widget.remote ? widget.dismiss : input.dismiss,
                  icon: const Icon(Icons.keyboard_hide_outlined),
                ),
                if (_needsToolbarSubmit) ...[
                  const Spacer(),
                  IconButton(
                    key: const ValueKey('keyboard-submit'),
                    tooltip: _actionLabel,
                    style: _toolbarStyle(_ToolbarKey.submit),
                    onPressed: input.submit,
                    icon: Icon(_actionIcon),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
