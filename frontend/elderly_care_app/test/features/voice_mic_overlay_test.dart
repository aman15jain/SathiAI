import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/pump_app.dart';

void main() {
  testWidgets('the elder gets a small mic on every page, which opens the voice screen (and is not doubled there)', (tester) async {
    await pumpApp(tester);
    // Not signed in: no mic on the login screen.
    expect(find.byKey(const Key('voice-mic-overlay')), findsNothing);

    await tester.enterText(find.byType(TextFormField).first, 'elder@example.com');
    await tester.enterText(find.byType(TextFormField).last, 'correct-horse-1');
    await tester.tap(find.text('Log In'));
    await tester.pumpAndSettle();
    // Home has its own big Talk card, so only that one mic is there (no second, small one).
    expect(find.byKey(const Key('voice-mic-overlay')), findsNothing);

    // The small mic appears on the other pages...
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Medicines')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('voice-mic-overlay')), findsOneWidget);

    // ...and tapping it opens the voice screen, where the small one is gone.
    await tester.tap(find.byKey(const Key('voice-mic-overlay')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('voice-mic-overlay')), findsNothing);
    expect(find.byIcon(Icons.mic), findsOneWidget);
  });
}
