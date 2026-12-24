import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/settings_destination.dart';
import '../data_model/settings_index.dart';
import '../providers/settings_search_provider.dart';
import '../theme/app_theme.dart';
import 'keyboard/app_keyboard_navigation.dart';
import 'overlay_card.dart';
import 'settings_controls/settings_text_input.dart'
    show settingsSearchDecoration;

/// Only watch the active catalog and renderer while the sheet is open.
/// Typing filters local titles without asking providers for new data.
class SettingsSearch extends ConsumerWidget {
  const SettingsSearch({super.key, required this.entries, this.rendererId});
  final List<SettingsDestination> entries;
  final String? rendererId;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      _Results(index: settingsIndex(ref, entries, rendererId));
}

class _Results extends StatefulWidget {
  const _Results({required this.index});
  final SettingsIndex index;
  @override
  State<_Results> createState() => _ResultsState();
}

class _ResultsState extends State<_Results> {
  // Keep the same input client when the keyboard changes the available space.
  final _headerKey = GlobalKey();
  final _scroll = ScrollController(keepScrollOffset: false);
  String query = '';

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final results = widget.index.search(query);
    final header = Padding(
      key: _headerKey,
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      child: Row(
        children: [
          Expanded(
            child: AppKeyboardTextEntry(
              child: TextField(
                key: const ValueKey('settings-search-query'),
                autofocus: true,
                textInputAction: TextInputAction.search,
                style: KalinkaTextStyles.textFieldInput,
                decoration: settingsSearchDecoration('Search settings'),
                onChanged: (s) {
                  if (_scroll.hasClients && _scroll.offset != 0) {
                    _scroll.jumpTo(0);
                  }
                  setState(() => query = s);
                },
                onSubmitted: (value) {
                  final first = widget.index.search(value).firstOrNull;
                  if (first != null) Navigator.pop(context, first);
                },
              ),
            ),
          ),
          const SizedBox(width: 8),
          OverlayCloseButton(
            label: 'Close search',
            onTap: () => Navigator.pop(context),
          ),
        ],
      ),
    );
    final matches = results.isEmpty
        ? SliverToBoxAdapter(
            child: ListTile(
              title: Text(
                widget.index.loading
                    ? 'Checking settings…'
                    : 'No matching settings',
                style: KalinkaTextStyles.trayRowSublabel,
              ),
            ),
          )
        : SliverList.builder(
            itemCount: results.length,
            itemBuilder: (context, index) => _tile(results[index]),
          );
    return LayoutBuilder(
      builder: (context, box) {
        // The sheet has already cleared the keyboard and system bars.
        final height = (box.maxHeight * .8).clamp(160.0, 400.0);
        // If a field and one result won't fit, let both scroll together.
        final scrollHeader = box.maxHeight < 140;
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: height),
          child: Padding(
            padding: const EdgeInsets.only(left: 16, right: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!scrollHeader) header,
                Flexible(
                  child: CustomScrollView(
                    controller: _scroll,
                    shrinkWrap: true,
                    slivers: [
                      if (scrollHeader) SliverToBoxAdapter(child: header),
                      matches,
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _tile(SettingsSearchResult result) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 12),
    minLeadingWidth: 24,
    minTileHeight: 48,
    leading: Icon(result.section.icon, size: 20),
    title: Text(result.title, style: KalinkaTextStyles.trayRowLabel),
    subtitle: result.location.isEmpty
        ? null
        : Text(result.location, style: KalinkaTextStyles.trayRowSublabel),
    onTap: () => Navigator.pop(context, result),
  );
}
