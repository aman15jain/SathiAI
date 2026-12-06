import 'package:elderly_care_app/core/router/app_router.dart';
import 'package:elderly_care_app/features/auth/domain/app_user.dart';
import 'package:elderly_care_app/features/voice/domain/voice_models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers/pump_app.dart';

const _elder = AppUser(id: '00000000-0000-4000-8000-000000000001', email: 'rose@example.com', role: AppRole.elder, fullName: 'Rose', preferredLanguage: 'en');
final _bubble = find.byKey(const Key('assistant-bubble'));
final _mic = find.byKey(const Key('voice-mic-overlay'));
final _popup = find.byKey(const Key('assistant-popup'));

GoRouter _router(WidgetTester tester) => ProviderScope.containerOf(tester.element(find.byType(MaterialApp))).read(appRouterProvider);

void main() {
  testWidgets('the icon is in every section and opens the full assistant over it', (tester) async {
    final h = await pumpApp(tester, restoredSession: _elder);
    expect(_bubble, findsOneWidget);
    for (final path in ['/medicines', '/family', '/profile', '/settings', '/health', '/wearables', '/games', '/connect', '/find-caregivers']) {
      _router(tester).go(path);
      await tester.pumpAndSettle();
      expect(_bubble, findsOneWidget, reason: path);
      // The only floating assistant button, and never on top of an Add button.
      expect(_mic, findsNothing, reason: path);
      final add = find.byType(FloatingActionButton);
      if (add.evaluate().isNotEmpty) expect(tester.getRect(_bubble).overlaps(tester.getRect(add.first)), isFalse, reason: path);
    }

    _router(tester).go('/medicines');
    await tester.pumpAndSettle();
    await tester.tap(_bubble);
    await tester.pumpAndSettle();
    expect(_popup, findsOneWidget);
    expect(_bubble, findsNothing);
    expect(_mic, findsNothing);
    for (final label in ['Medicine information', 'Health check', 'My bookings', 'More services', 'Tap the wave to speak']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    h.voice.replies.add(const AssistantReply(sessionId: 's', response: 'You walked 3,200 steps today.'));
    await tester.enterText(find.descendant(of: _popup, matching: find.byType(TextField)), 'Aaj kitne steps chale?');
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    expect(find.text('You walked 3,200 steps today.'), findsOneWidget);

    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(_popup, findsNothing);
    expect(_bubble, findsOneWidget);
  });

  testWidgets('it stays out of the way on SOS, the assistant, dialogs and when signed out', (tester) async {
    await pumpApp(tester, restoredSession: _elder);
    for (final path in ['/emergency', '/voice']) {
      _router(tester).push(path);
      await tester.pumpAndSettle();
      expect(_bubble, findsNothing, reason: path);
      _router(tester).pop();
      await tester.pumpAndSettle();
      expect(_bubble, findsOneWidget);
    }
    final context = tester.element(find.byType(NavigationBar));
    showDialog<void>(context: context, builder: (_) => const AlertDialog(title: Text('Sure?')));
    await tester.pumpAndSettle();
    expect(_bubble, findsNothing);
    Navigator.of(context, rootNavigator: true).pop();
    await tester.pumpAndSettle();
    expect(_bubble, findsOneWidget);
  });

  testWidgets('no icon before signing in', (tester) async {
    await pumpApp(tester);
    expect(_bubble, findsNothing);
  });
}
