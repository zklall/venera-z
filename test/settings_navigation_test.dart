import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'support/test_translations.dart';

void main() {
  setUpAll(ensureTestTranslations);

  testWidgets('wide settings opens the selected category and switches panes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(960, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    appdata.settings['language'] = 'en-US';
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: App.rootNavigatorKey,
        home: const SettingsPage(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ExploreSettings), findsOneWidget);
    expect(find.text('Start page and tabs'), findsOneWidget);
    await tester.tap(find.text('Reader settings'));
    await tester.pumpAndSettle();
    expect(find.byType(ExploreSettings), findsNothing);
    expect(find.byType(ReaderSettings), findsOneWidget);
    expect(find.text('Page layout'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
