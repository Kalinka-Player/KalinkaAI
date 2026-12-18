import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data_model/settings_destination.dart';
import '../data_model/settings_index.dart';
import '../providers/settings_search_provider.dart';
import 'keyboard/app_keyboard_navigation.dart';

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
  String query = '';
  final focus = FocusNode();
  @override
  void dispose() {
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final results = widget.index.search(query);
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppKeyboardTextEntry(
            child: TextField(
              key: const ValueKey('settings-search-query'),
              autofocus: true,
              focusNode: focus,
              decoration: const InputDecoration(
                hintText: 'Search settings',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (s) => setState(() => query = s),
              onSubmitted: (_) {
                if (results.isNotEmpty) Navigator.pop(context, results.first);
              },
            ),
          ),
          Flexible(
            child: results.isEmpty
                ? ListTile(
                    title: Text(
                      widget.index.loading
                          ? 'Checking settings…'
                          : 'No matching settings',
                    ),
                  )
                : ListView.builder(
                    key: ValueKey(query),
                    shrinkWrap: true,
                    itemCount: results.length,
                    itemBuilder: (context, index) {
                      final result = results[index];
                      return ListTile(
                        leading: Icon(result.section.icon),
                        title: Text(result.title),
                        subtitle: result.isSection
                            ? null
                            : Text(result.location),
                        onTap: () => Navigator.pop(context, result),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
