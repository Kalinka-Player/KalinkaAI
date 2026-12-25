import 'dart:async';

import 'package:material_ui/material_ui.dart';
// Not re-exported through material.dart as of Flutter 3.44.

import '../data_model/presentation_schema.dart';
import '../theme/app_theme.dart';
import 'settings_controls/settings_binding.dart';
import 'settings_controls/settings_action_buttons.dart';
import 'keyboard/keyboard_presentation_scope.dart';
import 'settings_renderer.dart' show buildFieldControl;
import 'configuration_appearance.dart';
import 'settings_controls/settings_row.dart' show SettingsRow;
import 'keyboard/app_keyboard_navigation.dart';

// SelectionArea handles the platform's caret intents even when a switch or
// button has focus. Give controls the shell's arrows before those shortcuts
// run, while leaving the caret and selection alone during text entry.
class _ExpertShortcuts extends ShortcutManager {
  _ExpertShortcuts() : super(shortcuts: directionalFocusShortcuts);

  @override
  KeyEventResult handleKeypress(BuildContext context, KeyEvent event) {
    if (primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>() !=
        null) {
      return KeyEventResult.ignored;
    }
    return super.handleKeypress(context, event);
  }
}

/// About:config-style flat search across every settable field of one store.
///
/// Takes the fields and the [SettingsBinding] behind them rather than reading a
/// provider, so the same list serves the server's settings and a renderer's —
/// two stores with different transports and save semantics, one power-user
/// surface.
///
/// Drawn as the simple page draws its settings — rows in one card, the same
/// colours, gutters and staged marking — with each row's full dotted path in
/// mono under its name, which is what this view is for. Editing semantics are
/// identical to simple settings: same control widgets, same staging flow.
class ExpertFieldList extends StatefulWidget {
  /// Every settable field, both tiers, in the order they should be listed.
  final List<FieldSpec> fields;

  /// The store the rows read and stage against. A new instance means the rows
  /// below should rebuild.
  final SettingsBinding binding;

  final ScrollController? controller;
  final String initialQuery;

  const ExpertFieldList({
    super.key,
    required this.fields,
    required this.binding,
    this.controller,
    this.initialQuery = '',
  });

  @override
  State<ExpertFieldList> createState() => _ExpertFieldListState();
}

class _ExpertFieldListState extends State<ExpertFieldList> {
  // Like the row editors, the search box scrolls horizontally and must not
  // read or overwrite the page's saved vertical scroll position.
  final _searchScroll = ScrollController(keepScrollOffset: false);
  final _searchController = TextEditingController();
  final _searchFocusNode = SettingsEditingFocusNode();
  // Keep the same editor when the filter moves in or out of the list.
  final _filterKey = GlobalKey();

  // Copy paths without adding a separate stop before the editors.
  final _selectionFocus = FocusNode(skipTraversal: true);
  final _arrows = _ExpertShortcuts();
  String _query = '';
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _query = widget.initialQuery;
    _searchController.text = _query;
    _searchController.addListener(_onSearchChanged);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    _searchScroll.dispose();
    _searchFocusNode.dispose();
    _arrows.dispose();
    _selectionFocus.dispose();
    super.dispose();
  }

  /// 150 ms debounce — fast enough to feel live, slow enough to skip
  /// rebuild churn while the user is mid-word. The expert list is at
  /// most a few hundred entries, so filtering itself is cheap; the
  /// debounce mainly avoids tearing down + rebuilding every row's
  /// state on every keystroke.
  void _onSearchChanged() {
    _debounce?.cancel();
    // The controller also reports caret and selection changes. Keep the
    // mounted rows intact when the filter text hasn't changed.
    final query = _searchController.text;
    if (query == _query) return;
    _debounce = Timer(const Duration(milliseconds: 150), () {
      if (!mounted) return;
      setState(() => _query = query);
    });
  }

  /// AND-search across terms: each whitespace-delimited token must
  /// appear somewhere in the field's path, label, or help text.
  /// Substring + case-insensitive — fastest mental model for users
  /// who already know roughly what they're looking for.
  bool _matches(FieldSpec f, List<String> terms) {
    if (terms.isEmpty) return true;
    final haystack = '${f.path} ${f.label} ${f.help ?? ''}'.toLowerCase();
    for (final t in terms) {
      if (!haystack.contains(t)) return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final all = widget.fields;

    final terms = _query
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList();
    final filtered = terms.isEmpty
        ? all
        : all.where((f) => _matches(f, terms)).toList();
    final gutter = ConfigurationAppearance.active(context)
        ? ConfigurationAppearance.gutter(context)
        : 16.0;

    final filter = SelectionContainer.disabled(
      key: _filterKey,
      child: _SearchBar(
        controller: _searchController,
        scrollController: _searchScroll,
        focusNode: _searchFocusNode,
        gutter: gutter,
        matchCount: _query.trim().isEmpty
            ? null
            : '${filtered.length} / ${all.length}',
      ),
    );
    final rows = filtered.isEmpty
        ? SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 48),
              child: _EmptyState(query: _query),
            ),
          )
        // One card, as the simple page groups its rows, drawn around
        // however much of the list is laid out.
        : SliverPadding(
            padding: EdgeInsets.fromLTRB(gutter, 4, gutter, 32),
            sliver: DecoratedSliver(
              decoration: BoxDecoration(
                color: KalinkaColors.surfaceRaised,
                borderRadius: BorderRadius.circular(_cardRadius),
                border: Border.all(color: KalinkaColors.borderSubtle),
              ),
              sliver: SliverList.builder(
                itemCount: filtered.length,
                itemBuilder: (_, i) {
                  final first = i == 0;
                  final last = i == filtered.length - 1;
                  final field = filtered[i];
                  final row = KeyboardScrollTarget(
                    key: ValueKey(field.path),
                    child: _ExpertRow(field: field, binding: widget.binding),
                  );
                  // Keep the divider in the row's repaint boundary. Only the
                  // two rounded ends need to clip a staged row's background.
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (first || last)
                        ClipRRect(
                          borderRadius: BorderRadius.vertical(
                            top: Radius.circular(first ? _cardRadius - 1 : 0),
                            bottom: Radius.circular(last ? _cardRadius - 1 : 0),
                          ),
                          child: row,
                        )
                      else
                        row,
                      if (!last)
                        const Divider(
                          height: 1,
                          thickness: 1,
                          color: KalinkaColors.borderSubtle,
                        ),
                    ],
                  );
                },
              ),
            ),
          );
    return LayoutBuilder(
      builder: (context, constraints) {
        // A pinned sliver can cover focused controls and take Up before
        // earlier rows are reached. Keep the filter outside the viewport
        // unless the keyboard leaves too little room for a row beneath it.
        final scrollFilter = constraints.maxHeight < 140;
        final list = CustomScrollView(
          controller: widget.controller,
          physics: const AlwaysScrollableScrollPhysics(),
          scrollCacheExtent: const ScrollCacheExtent.pixels(600),
          slivers: [
            if (scrollFilter) SliverToBoxAdapter(child: filter),
            rows,
          ],
        );
        return Column(
          children: [
            if (!scrollFilter) filter,
            Expanded(
              child: SelectionArea(
                focusNode: _selectionFocus,
                child: Shortcuts.manager(manager: _arrows, child: list),
              ),
            ),
          ],
        );
      },
    );
  }

  static const _cardRadius = 14.0;
}

// ---------------------------------------------------------------------------
// Search bar
// ---------------------------------------------------------------------------

class _SearchBar extends StatelessWidget {
  final TextEditingController controller;
  final ScrollController scrollController;
  final FocusNode focusNode;
  final String? matchCount;
  final double gutter;
  const _SearchBar({
    required this.controller,
    required this.scrollController,
    required this.focusNode,
    required this.gutter,
    this.matchCount,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      color: KalinkaColors.background,
      padding: EdgeInsets.symmetric(vertical: 12, horizontal: gutter),
      child: Container(
        decoration: BoxDecoration(
          color: KalinkaColors.surfaceElevated,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: KalinkaColors.borderDefault),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            const Icon(
              Icons.search,
              size: 16,
              color: KalinkaColors.textSecondary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: AppKeyboardTextEntry(
                child: TextField(
                  controller: controller,
                  scrollController: scrollController,
                  focusNode: focusNode,
                  autocorrect: false,
                  enableSuggestions: false,
                  style: KalinkaTextStyles.textFieldInput,
                  decoration: InputDecoration(
                    hintText: 'Search settings… (space = AND)',
                    hintStyle: KalinkaTextStyles.searchPlaceholder.copyWith(
                      fontSize: KalinkaTypography.baseSize + 2,
                      color: KalinkaColors.textSecondary,
                    ),
                    isCollapsed: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 12),
                    border: InputBorder.none,
                  ),
                ),
              ),
            ),
            if (matchCount != null) ...[
              const SizedBox(width: 8),
              Text(
                matchCount!,
                style: KalinkaFonts.mono(
                  fontSize: KalinkaTypography.baseSize - 1,
                  color: KalinkaColors.textMuted,
                ),
              ),
            ],
            if (controller.text.isNotEmpty)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  controller.clear();
                  focusNode.requestFocus();
                },
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                  child: Icon(
                    Icons.close,
                    size: 16,
                    color: KalinkaColors.textSecondary,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Empty state
// ---------------------------------------------------------------------------

class _EmptyState extends StatelessWidget {
  final String query;
  const _EmptyState({required this.query});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.search_off,
              size: 32,
              color: KalinkaColors.textMuted,
            ),
            const SizedBox(height: 12),
            Text('No settings match', style: KalinkaTextStyles.cardTitle),
            const SizedBox(height: 6),
            Text(
              query.trim().isEmpty
                  ? 'Nothing to show.'
                  : 'Try fewer or different terms — search uses '
                        'AND across whitespace-separated words.',
              textAlign: TextAlign.center,
              style: KalinkaTextStyles.trayRowSublabel,
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// One expert row
// ---------------------------------------------------------------------------

class _ExpertRow extends StatelessWidget {
  final FieldSpec field;
  final SettingsBinding binding;
  const _ExpertRow({required this.field, required this.binding});

  @override
  Widget build(BuildContext context) {
    final value = binding.effectiveValue(field.path) ?? field.defaultValue;
    final readOnly = field.readonly && field.widget != WidgetKind.speakerMap;
    final actions = settingsActionButtons(
      binding: binding,
      field: field,
      expert: true,
    );
    if (actions != null) return actions;
    final toggle = !readOnly && field.widget == WidgetKind.toggle;
    return SettingsRow(
      label: field.label,
      parameterPath: field.path,
      sublabel: field.help?.isNotEmpty == true ? field.help : null,
      helpDetails: field.helpDetails,
      isStaged: binding.isStaged(field.path),
      enabled: binding.isActive(field),
      issues: binding.issuesFor(field.path),
      splitColumns: true,
      compactControl: toggle,
      control: readOnly
          ? _ReadOnlyValue(value: value)
          // The editor handles its own selection. Registering its scrollable
          // with the path selection area adds work every time a row appears.
          : SelectionContainer.disabled(
              child: buildFieldControl(
                field: field,
                value: value,
                options: binding,
                secretHidden: binding.hasHiddenSecret(field.path),
                onChanged: (v) => binding.stage(field.path, v),
                compact: toggle,
              ),
            ),
    );
  }
}

class _ReadOnlyValue extends StatelessWidget {
  final dynamic value;
  const _ReadOnlyValue({required this.value});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: KalinkaColors.surfaceBase,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: KalinkaColors.borderSubtle),
      ),
      child: Text(
        (value ?? '').toString(),
        style: KalinkaFonts.mono(
          fontSize: KalinkaTypography.baseSize,
          color: KalinkaColors.textSecondary,
        ),
      ),
    );
  }
}
