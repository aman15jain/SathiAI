import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/pump_app.dart';

Future<void> _loginAsElder(WidgetTester tester) async {
  await tester.enterText(find.byType(TextFormField).first, 'elder@example.com');
  await tester.enterText(find.byType(TextFormField).last, 'correct-horse-1');
  await tester.tap(find.text('Log In'));
  await tester.pumpAndSettle();
}

/// Home -> Profile tab -> Settings -> Log Out -> confirm.
Future<void> _logOut(WidgetTester tester) async {
  await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Profile')));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('Settings'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Settings'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Log Out'));
  await tester.pumpAndSettle();
  // The confirm dialog's own button (the screen's button is underneath it).
  await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Log Out')));
}

void _expectOnLoginScreen() {
  expect(find.text('Settings'), findsNothing);
  expect(find.widgetWithText(FilledButton, 'Log In'), findsOneWidget);
}

void main() {
  testWidgets('logging out from Settings lands on the login screen (the screen used to get stuck)', (tester) async {
    await pumpApp(tester);
    await _loginAsElder(tester);
    await _logOut(tester);
    await tester.pumpAndSettle();
    _expectOnLoginScreen();
  });

  testWidgets('a slow server on logout shows a spinner, then still lands on the login screen', (tester) async {
    final harness = await pumpApp(tester);
    await _loginAsElder(tester);
    harness.auth.logoutDelay = const Duration(seconds: 5);

    await _logOut(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    _expectOnLoginScreen();
  });

  testWidgets('even if clearing local storage fails, logout does not strand the user on Settings', (tester) async {
    final harness = await pumpApp(tester);
    await _loginAsElder(tester);
    harness.auth.logoutError = Exception('keystore unavailable');

    await _logOut(tester);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull); // handled, not an unhandled crash
    _expectOnLoginScreen();
  });
}
