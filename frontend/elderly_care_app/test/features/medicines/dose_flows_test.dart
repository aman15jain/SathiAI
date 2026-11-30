import 'package:elderly_care_app/features/medicines/domain/medicine_models.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

import '../../helpers/pump_app.dart';

Future<void> _loginAsElder(WidgetTester tester) async {
  await tester.enterText(find.byType(TextFormField).first, 'elder@example.com');
  await tester.enterText(find.byType(TextFormField).last, 'correct-horse-1');
  await tester.tap(find.text('Log In'));
  await tester.pumpAndSettle();
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Finder _navTab(String label) => find.descendant(of: find.byType(NavigationBar), matching: find.text(label));

const _dolo = Medicine(id: 'm1', name: 'Dolo 650', dosage: '1 tab', isActive: true);

void main() {
  testWidgets('adding a medicine due in 2 minutes: the app sends the time in UTC and the dose shows up on Home, ready to take', (tester) async {
    final harness = await pumpApp(tester);
    // Stand-in for the server: the new schedule produces a dose 2 minutes from now.
    harness.medicines.generateDoses = (medicine, _) => [
      MedicineDose(id: 'new-dose', medicineId: medicine.id, scheduledFor: DateTime.now().add(const Duration(minutes: 2)), status: DoseStatus.scheduled),
    ];
    await _loginAsElder(tester);
    expect(find.text('All caught up! No medicines due right now.'), findsOneWidget);

    await tester.tap(_navTab('Medicines'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add Medicine'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextFormField, 'Medicine Name'), 'Dolo 650');
    await tester.enterText(find.widgetWithText(TextFormField, 'Dosage'), '1 tab');
    await _tapVisible(tester, find.text('Save Medicine'));

    // The default time is 8:00 AM local; the app must send it converted to UTC, for today.
    final sent = harness.medicines.createdSchedules.single;
    final now = DateTime.now();
    final eightAmUtc = DateTime(now.year, now.month, now.day, 8).toUtc();
    expect(sent.timesOfDay, ['${eightAmUtc.hour.toString().padLeft(2, '0')}:${eightAmUtc.minute.toString().padLeft(2, '0')}']);
    expect(DateUtils.isSameDay(sent.startDate, now), isTrue);

    await tester.tap(_navTab('Home'));
    await tester.pumpAndSettle();

    expect(find.text('Dolo 650'), findsOneWidget);
    expect(find.text('Take Now'), findsOneWidget);
    final take = find.widgetWithText(FilledButton, 'Take Medicine');
    expect(tester.widget<FilledButton>(take).onPressed, isNotNull);
  });

  testWidgets("today's schedule shows Taken, Taken late, Missed and a not-yet-open dose correctly", (tester) async {
    final harness = await pumpApp(tester);
    final now = DateTime.now();
    harness.medicines
      ..medicinesToReturn = const [
        _dolo,
        Medicine(id: 'm2', name: 'Metformin', dosage: '500mg', isActive: true),
        Medicine(id: 'm3', name: 'Amlodipine', dosage: '5mg', isActive: true),
        Medicine(id: 'm4', name: 'Vitamin D', dosage: '1 cap', isActive: true),
      ]
      ..dosesToReturn = [
        // Taken 5 minutes after its time -> on time.
        MedicineDose(
          id: 'd1',
          medicineId: 'm1',
          scheduledFor: now.subtract(const Duration(hours: 4)),
          status: DoseStatus.taken,
          respondedAt: now.subtract(const Duration(hours: 4) - const Duration(minutes: 5)),
        ),
        // Taken 40 minutes after its time -> late.
        MedicineDose(
          id: 'd2',
          medicineId: 'm2',
          scheduledFor: now.subtract(const Duration(hours: 3)),
          status: DoseStatus.taken,
          respondedAt: now.subtract(const Duration(hours: 3) - const Duration(minutes: 40)),
        ),
        // Still "scheduled" on the server (sweep hasn't run), but 2 hours past -> shown as missed, no buttons.
        MedicineDose(id: 'd3', medicineId: 'm3', scheduledFor: now.subtract(const Duration(hours: 2)), status: DoseStatus.scheduled),
        // 3 hours away -> buttons disabled with the opening time.
        MedicineDose(id: 'd4', medicineId: 'm4', scheduledFor: now.add(const Duration(hours: 3)), status: DoseStatus.scheduled),
      ];
    await _loginAsElder(tester);

    await _tapVisible(tester, find.textContaining("See today's full schedule"));

    Finder card(String name) => find.ancestor(of: find.text(name), matching: find.byType(Card));
    Finder inCard(String name, Finder f) => find.descendant(of: card(name), matching: f);

    expect(inCard('Dolo 650', find.text('Taken')), findsOneWidget);
    expect(inCard('Metformin', find.text('Taken late')), findsOneWidget);
    expect(inCard('Amlodipine', find.text('Missed')), findsOneWidget);
    expect(inCard('Amlodipine', find.text('Take')), findsNothing);

    await tester.ensureVisible(card('Vitamin D'));
    await tester.pumpAndSettle();
    final opensAt = DateFormat.jm().format(now.add(const Duration(hours: 3)).subtract(const Duration(minutes: 15)));
    expect(inCard('Vitamin D', find.text('You can mark this from $opensAt.')), findsOneWidget);
    final take = tester.widget<FilledButton>(find.descendant(of: card('Vitamin D'), matching: find.byWidgetPredicate((w) => w is FilledButton)));
    expect(take.onPressed, isNull);
  });

  testWidgets("when everything today is done, Home shows tomorrow's first medicine with its button disabled", (tester) async {
    final harness = await pumpApp(tester);
    final now = DateTime.now();
    final tomorrow9am = DateTime(now.year, now.month, now.day + 1, 9);
    harness.medicines
      ..medicinesToReturn = const [_dolo]
      ..dosesToReturn = [
        MedicineDose(
          id: 'today',
          medicineId: 'm1',
          scheduledFor: now.subtract(const Duration(hours: 1)),
          status: DoseStatus.taken,
          respondedAt: now.subtract(const Duration(hours: 1)),
        ),
      ]
      ..upcomingDosesToReturn = [MedicineDose(id: 'tomorrow', medicineId: 'm1', scheduledFor: tomorrow9am, status: DoseStatus.scheduled)];
    await _loginAsElder(tester);

    expect(find.text('Next Medicine'), findsOneWidget);
    expect(find.textContaining('Tomorrow, ${DateFormat.jm().format(tomorrow9am)}'), findsOneWidget);
    final button = find.widgetWithText(FilledButton, 'Available at Tomorrow, ${DateFormat.jm().format(DateTime(now.year, now.month, now.day + 1, 8, 45))}');
    expect(button, findsOneWidget);
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
  });
}
