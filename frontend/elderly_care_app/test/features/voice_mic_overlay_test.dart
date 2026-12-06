import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/pump_app.dart';

void main() {
  testWidgets('there is no floating mic: the SathiAI icon is the only assistant button', (tester) async {
    await pumpApp(tester);
    // Not signed in: no mic on the login screen.
    expect(find.byKey(const Key('voice-mic-overlay')), findsNothing);

    await tester.enterText(find.byType(TextFormField).first, 'elder@example.com');
    await tester.enterText(find.byType(TextFormField).last, 'correct-horse-1');
    await tester.tap(find.text('Log In'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('voice-mic-overlay')), findsNothing);

    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Medicines')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('voice-mic-overlay')), findsNothing);
    expect(find.byKey(const Key('assistant-bubble')), findsOneWidget);
  });
}
