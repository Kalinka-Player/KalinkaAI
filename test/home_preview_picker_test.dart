import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kalinka/data_model/browse_filters.dart';
import 'package:kalinka/data_model/data_model.dart';
import 'package:kalinka/providers/connection_settings_provider.dart';
import 'package:kalinka/providers/connection_state_provider.dart';
import 'package:kalinka/providers/pinned_catalogs_provider.dart';
import 'package:kalinka/providers/search_session_provider.dart';
import 'package:kalinka/providers/source_modules_provider.dart';
import 'package:kalinka/screens/customise_home_screen.dart';
import 'package:kalinka/theme/app_theme.dart';
import 'package:kalinka/widgets/browse_rows_shimmer.dart' show LoadingSpinner;
import 'package:kalinka/widgets/home/catalog_pin_button.dart';
import 'package:kalinka/widgets/home/home_preview_illustration.dart';
import 'package:kalinka/widgets/keyboard/app_keyboard_navigation.dart';
import 'package:kalinka/widgets/sheet_anchor.dart';

import 'support/focus.dart';
import 'support/home_shell.dart' show SettableConnection;
import 'support/server_answer.dart';

class _Connected extends ConnectionStateNotifier {
  @override
  ConnectionStatus build() => ConnectionStatus.connected;
}

final _page = CatalogPage.category(
  id: 'kalinka:example:catalog:recent',
  title: 'Recently added',
  provider: 'Example Music',
);

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  Size size = const Size(375, 812),
  double textScale = 1,
  ServersByHost? servers,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({
    'Kalinka.host': 'localhost',
    'Kalinka.port': 8080,
    'Kalinka.name': 'Test',
  });
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [
      sharedPrefsProvider.overrideWithValue(prefs),
      if (servers == null) ...[
        connectionStateProvider.overrideWith(_Connected.new),
        serverAnswering('box-1'),
      ] else ...[
        connectionStateProvider.overrideWith(SettableConnection.new),
        servers.client,
      ],
      sourceModulesProvider.overrideWith(
        (ref) => [
          ModuleInfo(
            name: 'example',
            title: 'Example Music',
            enabled: true,
            state: ModuleState.ready,
            capabilities: const [ModuleCapability.catalogs],
          ),
        ],
      ),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppTheme.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: true,
          ),
          child: child!,
        ),
        home: Scaffold(
          body: Row(
            children: [
              if (size.width >= 900) const Expanded(child: SizedBox()),
              Expanded(
                child: SheetAnchor(
                  child: Center(
                    child: CatalogPinButton(
                      page: _page,
                      filter: const BrowseFilterQuery(),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

void main() {
  testWidgets('Customise Home edits a name and each preview preference', (
    tester,
  ) async {
    final container = await _pump(tester);
    await tester.tap(find.byTooltip('Pin catalog to Home'));
    await tester.pumpAndSettle();
    final original = container.read(pinnedCatalogsProvider)!.single;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const CustomiseHomeScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Recently added'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'My discoveries');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(
      container.read(pinnedCatalogsProvider)!.single.title,
      'My discoveries',
    );
    expect(container.read(pinnedCatalogsProvider)!.single.key, original.key);
    for (final type in HomePreviewType.choices) {
      await tester.tap(find.byTooltip('Preview for My discoveries'));
      await tester.pumpAndSettle();
      final option = find.byKey(ValueKey('home-preview-option-${type.name}'));
      await tester.ensureVisible(option);
      await tester.tap(option);
      await tester.pumpAndSettle();
      expect(container.read(pinnedCatalogsProvider)!.single.preview, type);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('My discoveries'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(
      container.read(pinnedCatalogsProvider)!.single.title,
      'Recently added',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('the remote moves into the preview choices and back out', (
    tester,
  ) async {
    final container = await _pump(tester, size: const Size(800, 600));
    await tester.tap(find.byTooltip('Pin catalog to Home'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: AppKeyboardNavigation(
            controller: AppKeyboardNavigationController(localKiosk: true),
            child: const CustomiseHomeScreen(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final trigger = find.byTooltip('Preview for Recently added');
    Finder option(HomePreviewType type) =>
        find.byKey(ValueKey('home-preview-option-${type.name}'));
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pump();
      await tester.pump();
    }

    await press(LogicalKeyboardKey.tab);
    for (var i = 0; i < 6 && !focusIsOn(trigger); i++) {
      await press(
        focusIsOn(find.widgetWithText(TextButton, 'Recently added'))
            ? LogicalKeyboardKey.arrowRight
            : LogicalKeyboardKey.arrowDown,
      );
    }
    expect(focusIsOn(trigger), isTrue);

    // Opening puts focus on the current choice, and arrows stay among them.
    await press(LogicalKeyboardKey.enter);
    expect(focusIsOn(option(HomePreviewType.automatic)), isTrue);
    await press(LogicalKeyboardKey.arrowRight);
    expect(focusIsOn(option(HomePreviewType.preview)), isTrue);
    await press(LogicalKeyboardKey.enter);
    expect(
      container.read(pinnedCatalogsProvider)!.single.preview,
      HomePreviewType.preview,
    );
    expect(focusIsOn(option(HomePreviewType.preview)), isTrue);
    // The choices' edges keep focus in them, off the rows behind.
    await press(LogicalKeyboardKey.arrowRight);
    await press(LogicalKeyboardKey.arrowRight);
    await press(LogicalKeyboardKey.arrowRight);
    await press(LogicalKeyboardKey.arrowDown);
    await press(LogicalKeyboardKey.arrowUp);
    expect(focusIsOn(option(HomePreviewType.compact)), isTrue);

    // Back closes the choices and returns to the button that opened them.
    await press(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(option(HomePreviewType.automatic), findsNothing);
    expect(focusIsOn(trigger), isTrue);

    // So does leaving them alone until they close.
    await press(LogicalKeyboardKey.enter);
    expect(focusIsOn(option(HomePreviewType.preview)), isTrue);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(option(HomePreviewType.automatic), findsNothing);
    expect(focusIsOn(trigger), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the Home name sits inside its face, over the line under it', (
    tester,
  ) async {
    final container = await _pump(tester);
    await tester.tap(find.byTooltip('Pin catalog to Home'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const CustomiseHomeScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final face = tester.getRect(
      find.widgetWithText(TextButton, 'Recently added'),
    );
    final name = tester.getRect(find.text('Recently added'));
    final pencil = tester.getRect(find.byIcon(Icons.edit_outlined));
    expect(name.left - face.left, 8);
    expect(face.right - pencil.right, 8);
    expect(tester.getRect(find.textContaining('Automatic')).left, name.left);

    // A keyboard or remote sees the face's own rounded outline.
    final focus = Focus.of(tester.element(find.text('Recently added')));
    focus.requestFocus();
    await tester.sendKeyEvent(LogicalKeyboardKey.shift);
    await tester.pump();
    final outline = find.descendant(
      of: find.widgetWithText(TextButton, 'Recently added'),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is DecoratedBox &&
            widget.decoration is ShapeDecoration &&
            (widget.decoration as ShapeDecoration).shape
                is RoundedRectangleBorder,
      ),
    );
    expect(outline, findsOneWidget);
    expect(tester.getRect(outline), face);
  });

  testWidgets('a tap opens the preview choices without focusing one', (
    tester,
  ) async {
    final container = await _pump(tester);
    await tester.tap(find.byTooltip('Pin catalog to Home'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const CustomiseHomeScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // Shift held for a Shift-click is still a click.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tap(find.byTooltip('Preview for Recently added'));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(
      focusIsOn(find.byKey(const ValueKey('home-preview-switch-menu'))),
      isFalse,
    );
  });

  for (final (size, scale) in [
    (const Size(390, 844), 1.0),
    (const Size(320, 700), 2.0),
    (const Size(812, 375), 2.0),
  ]) {
    testWidgets(
      'four preview choices stay selectable at $size and text scale $scale',
      (tester) async {
        final container = await _pump(tester, size: size);
        await container
            .read(pinnedCatalogsProvider.notifier)
            .pin(
              PinnedCatalog(
                page: _page,
                filter: const BrowseFilterQuery(),
                preview: HomePreviewType.automatic,
              ),
            );
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.dark(),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(scale),
                  disableAnimations: true,
                ),
                child: child!,
              ),
              home: const CustomiseHomeScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final trigger = find.byTooltip('Preview for Recently added');
        await tester.scrollUntilVisible(
          trigger,
          100,
          scrollable: find
              .descendant(
                of: find.byType(ReorderableListView),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(trigger);
        await tester.pumpAndSettle();
        await tester.tap(trigger);
        await tester.pumpAndSettle();
        expect(find.byType(HomePreviewIllustration), findsNWidgets(4));
        for (final type in [HomePreviewType.large, HomePreviewType.compact]) {
          final option = find.byKey(
            ValueKey('home-preview-option-${type.name}'),
          );
          await tester.ensureVisible(option);
          await tester.tap(option);
          await tester.pumpAndSettle();
          expect(container.read(pinnedCatalogsProvider)!.single.preview, type);
        }
        expect(tester.takeException(), isNull);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      },
    );
  }

  for (final size in [
    const Size(375, 812),
    const Size(812, 375),
    const Size(1200, 800),
  ]) {
    testWidgets('one tap pins Automatic at $size and another unpins', (
      tester,
    ) async {
      final container = await _pump(tester, size: size, textScale: 2);
      await tester.tap(find.byTooltip('Pin catalog to Home'));
      await tester.pumpAndSettle();
      expect(
        container.read(pinnedCatalogsProvider)!.single.preview,
        HomePreviewType.automatic,
      );
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.byType(HomePreviewIllustration), findsNothing);
      await tester.tap(find.byTooltip('Unpin catalog'));
      await tester.pumpAndSettle();
      expect(container.read(pinnedCatalogsProvider), isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('pinning waits for the server to be known', (tester) async {
    final servers = ServersByHost()
      ..ids['localhost'] = 'box-a'
      ..silent.add('localhost');
    await _pump(tester, servers: servers);
    VoidCallback? pin() =>
        tester.widget<IconButton>(find.byType(IconButton)).onPressed;
    expect(pin(), isNull);

    servers.silent.clear();
    await tester.pump(const Duration(seconds: 10));
    await tester.pump(const Duration(milliseconds: 1));
    expect(pin(), isNotNull);
  });

  testWidgets('Customise Home waits for the server to be known', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'Kalinka.host': 'localhost',
      'Kalinka.port': 8080,
      'Kalinka.pinnedCatalogs.v1:id:box-a': jsonEncode([
        PinnedCatalog(
          page: _page,
          filter: const BrowseFilterQuery(),
          preview: HomePreviewType.list,
        ).toJson(),
      ]),
    });
    final prefs = await SharedPreferences.getInstance();
    final servers = ServersByHost()
      ..ids['localhost'] = 'box-a'
      ..silent.add('localhost');
    final container = ProviderContainer(
      overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        connectionStateProvider.overrideWith(SettableConnection.new),
        servers.client,
        sourceModulesProvider.overrideWith((ref) => const []),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const CustomiseHomeScreen(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.byType(LoadingSpinner), findsOneWidget);
    expect(find.text('Nothing pinned yet'), findsNothing);
    expect(find.text('Recently added'), findsNothing);

    servers.silent.clear();
    await tester.pump(const Duration(seconds: 10));
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.byType(LoadingSpinner), findsNothing);
    expect(find.text('Recently added'), findsOneWidget);
  });

  testWidgets('one-tap pins stay on their server after another answers', (
    tester,
  ) async {
    final servers = ServersByHost()..ids['localhost'] = 'box-a';
    final container = await _pump(tester, servers: servers);
    await tester.tap(find.byTooltip('Pin catalog to Home'));
    await tester.pumpAndSettle();
    expect(container.read(pinnedCatalogsProvider), hasLength(1));
    servers.ids['localhost'] = 'box-b';
    final connection =
        container.read(connectionStateProvider.notifier) as SettableConnection;
    connection.set(ConnectionStatus.reconnecting);
    connection.set(ConnectionStatus.connected);
    await tester.pump(const Duration(milliseconds: 1));
    expect(container.read(pinnedCatalogsProvider), isEmpty);
    expect(
      container
          .read(sharedPrefsProvider)
          .getString('Kalinka.pinnedCatalogs.v1:id:box-a'),
      isNotNull,
    );
  });
}
