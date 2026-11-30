import 'package:elderly_care_app/features/medicines/domain/medicine_models.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/pump_app.dart';

Future<void> _loginAsElder(WidgetTester tester) async {
  await tester.enterText(find.byType(TextFormField).first, 'elder@example.com');
  await tester.enterText(find.byType(TextFormField).last, 'correct-horse-1');
  await tester.tap(find.text('Log In'));
  await tester.pumpAndSettle();
}

const _medicines = [
  Medicine(id: 'm1', name: 'Dolo 650', dosage: '1 tab', isActive: true),
  Medicine(id: 'm2', name: 'Metformin', dosage: '500mg', isActive: true),
  Medicine(id: 'm3', name: 'Amlodipine', dosage: '5mg', isActive: true),
];

FilledButton _buttonFor(WidgetTester tester, Finder card) =>
    tester.widget<FilledButton>(find.descendant(of: card, matching: find.byType(FilledButton)));

void main() {
  testWidgets('two medicines added for 2 minutes from now both appear on Home, each with its own working Take button', (tester) async {
    final harness = await pumpApp(tester);
    final now = DateTime.now();
    final in2min = now.add(const Duration(minutes: 2));
    harness.medicines
      ..medicinesToReturn = _medicines
      ..dosesToReturn = [
        MedicineDose(id: 'd1', medicineId: 'm1', scheduledFor: in2min, status: DoseStatus.scheduled),
        MedicineDose(id: 'd2', medicineId: 'm2', scheduledFor: in2min, status: DoseStatus.scheduled),
        // Later today: not due yet, so it must not be mixed into the "take now" group.
        MedicineDose(id: 'd3', medicineId: 'm3', scheduledFor: now.add(const Duration(hours: 3)), status: DoseStatus.scheduled),
      ];

    await _loginAsElder(tester);

    expect(find.text('2 medicines to take now'), findsOneWidget);
    expect(find.text('Dolo 650'), findsOneWidget);
    expect(find.text('Metformin'), findsOneWidget);
    expect(find.text('Amlodipine'), findsNothing);
    expect(find.text('Take Medicine'), findsNWidgets(2));

    final dolo = find.ancestor(of: find.text('Dolo 650'), matching: find.byType(Card));
    final metformin = find.ancestor(of: find.text('Metformin'), matching: find.byType(Card));
    expect(_buttonFor(tester, dolo).onPressed, isNotNull);
    expect(_buttonFor(tester, metformin).onPressed, isNotNull);

    final metforminButton = find.descendant(of: metformin, matching: find.text('Take Medicine'));
    await tester.ensureVisible(metforminButton);
    await tester.pumpAndSettle();
    await tester.tap(metforminButton);
    await tester.pumpAndSettle();
    expect(harness.medicines.takenDoseIds, ['d2']);
  });

  testWidgets('when nothing is due, the next medicines are shown together with disabled buttons', (tester) async {
    final harness = await pumpApp(tester);
    final later = DateTime.now().add(const Duration(hours: 3));
    harness.medicines
      ..medicinesToReturn = _medicines
      ..dosesToReturn = [
        MedicineDose(id: 'd1', medicineId: 'm1', scheduledFor: later, status: DoseStatus.scheduled),
        MedicineDose(id: 'd2', medicineId: 'm2', scheduledFor: later, status: DoseStatus.scheduled),
      ];

    await _loginAsElder(tester);

    expect(find.text('2 medicines coming up'), findsOneWidget);
    expect(find.textContaining('Available at'), findsNWidgets(2));
    expect(find.text('Take Medicine'), findsNothing);
    final dolo = find.ancestor(of: find.text('Dolo 650'), matching: find.byType(Card));
    expect(_buttonFor(tester, dolo).onPressed, isNull);
  });
}
