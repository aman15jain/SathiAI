import 'package:elderly_care_app/features/auth/domain/app_user.dart';
import 'package:elderly_care_app/features/care_providers/domain/care_provider.dart';
import 'package:elderly_care_app/features/dashboard/domain/elder_dashboard_row.dart';
import 'package:elderly_care_app/features/medicines/domain/medicine_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../fakes/fake_data_repositories.dart';
import '../helpers/pump_app.dart';

const _elder = AppUser(id: 'e1', email: 'rose@example.com', role: AppRole.elder, preferredLanguage: 'en', fullName: 'Rose');
const _caregiver = AppUser(id: 'cg1', email: 'caregiver@example.com', role: AppRole.caregiver, preferredLanguage: 'en', fullName: 'Alex');

ElderDashboardRow _row() => const ElderDashboardRow(
  elderId: 'e1',
  elderName: 'Grandma Rose',
  elderEmail: 'rose@example.com',
  adherence: AdherenceSummary(from: '2026-01-01', to: '2026-01-30', scheduled: 0, reminded: 0, taken: 9, skipped: 0, missed: 1, totalDue: 10, takenRate: 90),
  activity: ElderActivitySummary(daysInRange: 7, activeDays: 5, medicineInteractionDays: 4, gameSessionDays: 2),
  activeEmergency: false,
);

const _nurse = CareProvider(
  id: 'p1',
  elderId: 'e1',
  serviceType: 'NURSING',
  name: 'Sister Meera',
  phone: '+91 98765 43210',
  organization: 'City Home Nursing',
  visitSchedule: 'Mon, Wed, Fri at 10 am',
  addedByName: 'Alex',
);
const _physio = CareProvider(id: 'p2', elderId: 'e1', serviceType: 'PHYSIOTHERAPY', name: 'Dr. Kapoor', phone: '011 2345 6789');

Future<TestHarness> _caregiverHome(WidgetTester tester, {List<CareProvider> providers = const []}) async {
  final harness = await pumpApp(tester);
  harness.auth.userToReturn = _caregiver;
  harness.dashboard.dashboardToReturn = [_row()];
  harness.careProviders.byElder['e1'] = [...providers];
  await tester.enterText(find.byType(TextFormField).first, 'caregiver@example.com');
  await tester.enterText(find.byType(TextFormField).last, 'correct-horse-1');
  await tester.tap(find.text('Log In'));
  await tester.pumpAndSettle();
  return harness;
}

Finder get _page => find.byType(Scrollable).first;

Future<void> _openFindCare(WidgetTester tester, String tileLabel) async {
  await tester.scrollUntilVisible(find.text('Find Care'), 250, scrollable: _page);
  await tester.pumpAndSettle();
  final tile = find.bySemanticsLabel(RegExp('^$tileLabel'));
  await tester.ensureVisible(tile);
  await tester.tap(tile);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('caregiver home: Find Care is live — per-service counts, no fake listings', (tester) async {
    await _caregiverHome(tester, providers: [_nurse, _physio]);
    await tester.scrollUntilVisible(find.text('Find Care'), 250, scrollable: _page);
    await tester.pumpAndSettle();
    expect(find.text('Coming soon'), findsNothing);
    expect(find.bySemanticsLabel('Nursing Care, 1 saved'), findsOneWidget);
    expect(find.bySemanticsLabel('Physiotherapy, 1 saved'), findsOneWidget);
    expect(find.bySemanticsLabel('Companion Care, Add'), findsOneWidget);
    expect(find.text('See all (2)'), findsOneWidget);
    // The family's own list stays separate from booking verified caregivers.
    expect(find.textContaining('only people your family adds'), findsOneWidget);
    expect(find.textContaining('Find verified caregivers for'), findsOneWidget);
    expect(find.textContaining('₹'), findsNothing);
    expect(find.textContaining('rating'), findsNothing);
  });

  testWidgets('caregiver opens a service from Find Care, then calls and messages the provider', (tester) async {
    final harness = await _caregiverHome(tester, providers: [_nurse, _physio]);
    await _openFindCare(tester, 'Nursing Care');

    expect(find.text('Care Providers · Grandma Rose'), findsOneWidget);
    expect(find.text('Sister Meera'), findsOneWidget);
    // Filtered to nursing: the physio is hidden until "All" is chosen.
    expect(find.text('Dr. Kapoor'), findsNothing);
    expect(find.text('Nursing care · City Home Nursing'), findsOneWidget);
    expect(find.text('Visits: Mon, Wed, Fri at 10 am'), findsOneWidget);
    expect(find.text('Added by Alex'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Call'));
    await tester.pumpAndSettle();
    expect(harness.phone.calls, ['+91 98765 43210']);

    await tester.tap(find.widgetWithText(OutlinedButton, 'WhatsApp'));
    await tester.pumpAndSettle();
    expect(harness.phone.whatsApps, ['919876543210']);

    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    expect(find.text('Dr. Kapoor'), findsOneWidget);
    // A local number (no +country code) gets no WhatsApp button rather than a guessed one.
    expect(find.widgetWithText(OutlinedButton, 'WhatsApp'), findsOneWidget);
  });

  testWidgets('caregiver adds, edits and removes a provider', (tester) async {
    final harness = await _caregiverHome(tester);
    await _openFindCare(tester, 'Companion Care');

    expect(find.textContaining('No care providers saved for Grandma Rose yet'), findsOneWidget);
    await tester.tap(find.widgetWithText(FloatingActionButton, 'Add care provider'));
    await tester.pumpAndSettle();

    // Opened from the Companion tile, so the type is preselected.
    expect(find.text('Companion care'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Please enter your name'), findsOneWidget);
    expect(find.text('Enter a valid phone number'), findsOneWidget);
    expect(harness.careProviders.byElder['e1'] ?? const [], isEmpty);

    await tester.enterText(find.widgetWithText(TextFormField, 'Name'), 'Sunita');
    await tester.enterText(find.widgetWithText(TextFormField, 'Phone number'), '+91 90000 11111');
    await tester.enterText(find.widgetWithText(TextFormField, 'Visit times (optional)'), 'Daily 4-7 pm');
    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(harness.careProviders.byElder['e1']!.single.serviceType, 'COMPANION');
    expect(find.text('Sunita'), findsOneWidget);
    expect(find.text('Visits: Daily 4-7 pm'), findsOneWidget);

    // Edit
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit').last);
    await tester.pumpAndSettle();
    expect(find.text('Edit care provider'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextFormField, 'Visit times (optional)'), '');
    await tester.enterText(find.widgetWithText(TextFormField, 'Name'), 'Sunita Devi');
    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Sunita Devi'), findsOneWidget);
    expect(find.textContaining('Visits:'), findsNothing);

    // Remove (with confirmation)
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove').last);
    await tester.pumpAndSettle();
    expect(find.text('Remove care provider?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    expect(harness.careProviders.byElder['e1'], isEmpty);
    expect(find.text('Sunita Devi'), findsNothing);
  });

  testWidgets('elder sees their care team read-only from Home and can call', (tester) async {
    final harness = await pumpApp(tester, restoredSession: _elder);
    harness.careProviders.byElder[FakeCareProvidersRepository.self] = [_nurse];

    final tile = find.text('My care team');
    await tester.scrollUntilVisible(tile, 250, scrollable: find.byType(Scrollable).first);
    await Scrollable.ensureVisible(tester.element(tile), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(tile);
    await tester.pumpAndSettle();

    expect(find.text('Care Providers'), findsOneWidget);
    expect(find.text('Sister Meera'), findsOneWidget);
    expect(find.textContaining('Your family keeps this list up to date.'), findsOneWidget);
    // Read-only: no add button, no edit/remove menu.
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(find.byType(PopupMenuButton<String>), findsNothing);

    await tester.tap(find.widgetWithText(FilledButton, 'Call'));
    await tester.pumpAndSettle();
    expect(harness.phone.calls, ['+91 98765 43210']);
  });

  testWidgets('elder with no providers sees an honest empty state', (tester) async {
    await pumpApp(tester, restoredSession: _elder);
    final tile = find.text('My care team');
    await tester.scrollUntilVisible(tile, 250, scrollable: find.byType(Scrollable).first);
    await Scrollable.ensureVisible(tester.element(tile), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(find.textContaining('No care providers saved yet'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsNothing);
  });

  test('WhatsApp links only for international-format numbers', () {
    expect(_nurse.whatsAppNumber, '919876543210');
    expect(_physio.whatsAppNumber, isNull);
    expect(const CareProvider(id: 'x', elderId: 'e', serviceType: 'OTHER', name: 'n', phone: '+12').whatsAppNumber, isNull);
  });
}
