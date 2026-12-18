import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/data_model/presentation_schema.dart';
import 'package:kalinka/data_model/settings_destination.dart';
import 'package:kalinka/data_model/settings_index.dart';

void main() {
  const page = SettingsDestination.sources;
  test(
    'indexes normal titles, groups and collections without private data',
    () {
      final index = SettingsIndex()
        ..add(page, page.title)
        ..schema(
          page,
          parents: ['My Library'],
          sections: const [
            SectionSpec(
              id: 'library',
              title: 'Library options',
              fields: [
                FieldSpec(
                  path: 'server.scan',
                  label: 'Scan interval',
                  widget: WidgetKind.text,
                  type: 'str',
                  heading: 'Indexing',
                  defaultValue: 'private default',
                ),
                FieldSpec(
                  path: 'server.legacy',
                  label: 'Old folders',
                  widget: WidgetKind.text,
                  type: 'str',
                ),
                FieldSpec(
                  path: 'server.debug',
                  label: 'Debug logging',
                  widget: WidgetKind.toggle,
                  type: 'bool',
                  importance: Importance.expert,
                ),
              ],
              collections: [
                CollectionSpec(
                  path: 'library.folders',
                  title: 'Music folders',
                  replaces: ['server.legacy'],
                ),
              ],
              sections: [
                SectionSpec(
                  id: 'more',
                  title: 'Internal settings',
                  importance: Importance.expert,
                  fields: [
                    FieldSpec(
                      path: 'debug',
                      label: 'Hidden',
                      widget: WidgetKind.text,
                      type: 'str',
                    ),
                  ],
                ),
              ],
            ),
          ],
        );
      expect(index.search('').single.title, page.title);
      expect(index.search('library options').single.title, 'Library options');
      expect(index.search('music folders').single.title, 'Music folders');
      expect(index.search('indexing').single.title, 'Indexing');
      final scan = index.search('my library scan').single;
      expect(scan.title, 'Scan interval');
      expect(
        scan.location,
        'Music sources › My Library › Library options › Indexing',
      );
      for (final query in [
        'server.scan',
        'private default',
        'Old folders',
        'Debug logging',
        'Internal settings',
        'Hidden',
      ]) {
        expect(index.search(query), isEmpty, reason: query);
      }
    },
  );

  test('exact titles precede partial and alias matches, without duplicate children', () {
    const output = SettingsDestination.output;
    final index = SettingsIndex()
      ..add(output, output.title, aliases: 'volume')
      ..add(output, 'Volume control', parents: ['Volume'])
      ..add(output, 'Volume')
      ..add(output, 'ReplayGain', parents: ['Volume'])
      ..add(output, 'Device & speakers')
      ..add(output, 'Wi-Fi region');
    expect(index.search(' VOLUME ').map((r) => r.title), [
      'Volume',
      'Volume control',
      'Audio output',
    ]);
    expect(index.search('volume replay').single.title, 'ReplayGain');
    expect(
      index.search('device and speakers').single.title,
      'Device & speakers',
    );
    expect(index.search('wifi').single.title, 'Wi-Fi region');
  });
}
