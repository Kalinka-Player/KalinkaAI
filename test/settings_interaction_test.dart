import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalinka/data_model/settings_destination.dart';
import 'package:kalinka/widgets/settings_controls/settings_action_row.dart';
import 'package:kalinka/widgets/settings_controls/settings_jump_target.dart';
import 'package:kalinka/widgets/settings_controls/settings_section.dart';
import 'package:kalinka/widgets/settings_search_anchor.dart';

void main() {
  testWidgets('moving across settings rows leaves no hover animation running', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              SettingsActionRow(label: 'Room EQ', onTap: () {}),
              const SettingsSection(
                title: 'Signal path',
                child: Text('Source'),
              ),
            ],
          ),
        ),
      ),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(600, 500));
    addTearDown(mouse.removePointer);
    await tester.pumpAndSettle();
    for (final label in ['Room EQ', 'Signal path', 'Room EQ']) {
      await mouse.moveTo(tester.getCenter(find.text(label)));
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0, reason: label);
    }
  });

  testWidgets(
    'repeating a search highlights only its target and preserves other editors',
    (tester) async {
      const result = SettingsSearchResult(
        SettingsDestination.server,
        'Diagnostics',
        anchor: 'Diagnostics',
      );
      final rows = Column(
        children: const [
          SettingsSearchAnchor.heading(
            'Diagnostics',
            child: Text('Diagnostics'),
          ),
          SettingsSearchAnchor('Name', child: TextField()),
        ],
      );
      Future<void> show(SettingsSearchResult? selection) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SettingsSearchScope(result: selection, child: rows),
            ),
          ),
        );
        await tester.pump();
      }

      await show(null);
      final editor = find.ancestor(
        of: find.byType(TextField),
        matching: find.byType(SettingsHighlight),
      );
      final initial = tester.widget<SettingsHighlight>(editor);
      final active = find.byWidgetPredicate(
        (w) => w is SettingsHighlight && w.active,
      );
      await tester.enterText(find.byType(TextField), 'Draft');
      for (var i = 0; i < 2; i++) {
        await show(result);
        expect(active, findsOneWidget);
        expect(tester.widget<SettingsHighlight>(editor), same(initial));
        await tester.pump(SettingsHighlight.duration);
        expect(active, findsNothing);
        expect(tester.widget<SettingsHighlight>(editor), same(initial));
        await show(null);
      }
      expect(find.text('Draft'), findsOneWidget);
    },
  );
}
