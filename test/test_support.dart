import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Bildschirmgröße für diesen Test, in logischen Pixeln.
void setScreen(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Öffnet die Einstellungen (ohne Passwort).
Future<void> openSettings(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Einstellungen'));
  await tester.pumpAndSettle();
}

/// Text des ersten Widgets mit diesem Schlüssel.
String textOf(WidgetTester tester, String key) =>
    tester.widget<Text>(find.byKey(ValueKey(key)).first).data!;
