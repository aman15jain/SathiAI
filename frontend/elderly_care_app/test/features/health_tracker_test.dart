import 'package:dio/dio.dart';
import 'package:elderly_care_app/features/auth/domain/app_user.dart';
import 'package:elderly_care_app/features/dashboard/domain/elder_dashboard_row.dart';
import 'package:elderly_care_app/features/health_tracker/domain/health_tracker_models.dart';
import 'package:elderly_care_app/features/health_tracker/presentation/health_tracker_screen.dart';
import 'package:elderly_care_app/features/medicines/domain/medicine_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/pump_app.dart';

const _elder = AppUser(id: 'e1', email: 'rose@example.com', role: AppRole.elder, preferredLanguage: 'en', fullName: 'Rose');
const _caregiver = AppUser(id: 'cg1', email: 'alex@example.com', role: AppRole.caregiver, preferredLanguage: 'en', fullName: 'Alex');

ElderDashboardRow _row() => const ElderDashboardRow(
  elderId: 'e1',
  elderName: 'Rose',
  elderEmail: 'rose@example.com',
  adherence: AdherenceSummary(from: '2026-01-01', to: '2026-01-30', scheduled: 0, reminded: 0, taken: 9, skipped: 0, missed: 1, totalDue: 10, takenRate: 90),
  activity: ElderActivitySummary(daysInRange: 7, activeDays: 5, medicineInteractionDays: 4, gameSessionDays: 2),
  activeEmergency: false,
);

DateTime _ago(Duration d) => DateTime.now().subtract(d);

void _seedMedicines(TestHarness h) {
  final today = DateTime.now();
  DateTime at(int hour) => DateTime(today.year, today.month, today.day, hour);
  h.medicines.medicinesToReturn = const [
    Medicine(id: 'm1', name: 'Amlodipine', dosage: '5 mg', isActive: true),
    Medicine(id: 'm2', name: 'Metformin', dosage: '500 mg', isActive: true),
    Medicine(id: 'm3', name: 'Vitamin D', dosage: '1 tablet', isActive: true),
  ];
  h.medicines.dosesToReturn = [
    MedicineDose(id: 'd1', medicineId: 'm1', scheduledFor: at(0), status: DoseStatus.taken),
    MedicineDose(id: 'd2', medicineId: 'm2', scheduledFor: at(1), status: DoseStatus.missed),
    MedicineDose(id: 'd3', medicineId: 'm3', scheduledFor: at(23), status: DoseStatus.scheduled),
  ];
}

void _seedVitals(TestHarness h) {
  h.healthTracker
    ..seed(TrackerKind.bloodPressure, _ago(const Duration(minutes: 30)), systolic: 120, diastolic: 80)
    ..seed(TrackerKind.bloodGlucose, _ago(const Duration(minutes: 40)), value: 96)
    ..seed(TrackerKind.heartRate, _ago(const Duration(minutes: 50)), value: 72)
    ..seed(TrackerKind.bodyTemperature, _ago(const Duration(minutes: 60)), value: 36.9);
}

Future<void> _open(WidgetTester tester, String path) async {
  GoRouter.of(tester.element(find.byType(NavigationBar))).push(path);
  await tester.pumpAndSettle();
}

Finder _inVital(TrackerKind kind, String text) => find.descendant(of: find.byKey(Key('vital-${kind.api}')), matching: find.text(text));

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  group('Health Tracker (elder)', () {
    testWidgets('opens from Home and shows vitals, reminders and logs from the backend, by source, with no verdicts', (tester) async {
      final h = await pumpApp(tester, restoredSession: _elder);
      _seedVitals(h);
      _seedMedicines(h);

      final tile = find.text('Health Tracker');
      await tester.scrollUntilVisible(tile, 250, scrollable: find.byType(Scrollable).first);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -200)); // clear of the tab bar
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(find.byType(HealthTrackerScreen), findsOneWidget);
      expect(find.text('Rose'), findsOneWidget);
      expect(find.text('Age 72'), findsOneWidget);
      expect(find.text('View Profile'), findsOneWidget);

      expect(_inVital(TrackerKind.bloodPressure, '120/80 mmHg'), findsOneWidget);
      expect(_inVital(TrackerKind.bloodGlucose, '96 mg/dL'), findsOneWidget);
      expect(_inVital(TrackerKind.heartRate, '72 bpm'), findsOneWidget);
      expect(_inVital(TrackerKind.bodyTemperature, '98.4 °F'), findsOneWidget); // stored 36.9 °C
      expect(find.descendant(of: find.byKey(const Key('vital-BLOOD_PRESSURE')), matching: find.text('Manual')), findsOneWidget);
      expect(find.text('Normal'), findsNothing);
      expect(find.text('Abnormal'), findsNothing);

      expect(find.byKey(const Key('health-trend-chart')), findsOneWidget);

      final reminders = find.byKey(const Key('medication-reminders'));
      for (final t in ['Amlodipine', 'Metformin', 'Vitamin D', 'Taken', 'Missed', 'Pending']) {
        expect(
          find.descendant(of: reminders, matching: find.text(t)),
          findsOneWidget,
          reason: t,
        );
      }
      // Only a dose still to take has the ⋮ menu.
      expect(find.byKey(const Key('dose-menu-d1')), findsNothing);
      expect(find.byKey(const Key('dose-menu-d2')), findsNothing);
      await _tap(tester, find.byKey(const Key('dose-menu-d3')));
      await tester.tap(find.text('Mark as taken'));
      await tester.pumpAndSettle();
      expect(h.medicines.takenDoseIds, ['d3']);
      expect(find.text('Medicine updated'), findsOneWidget);

      final logs = find.byKey(const Key('recent-health-logs'));
      expect(find.descendant(of: logs, matching: find.text('120/80 mmHg')), findsOneWidget);
      expect(find.descendant(of: logs, matching: find.text('96 mg/dL')), findsOneWidget);
    });

    testWidgets('adds a reading by hand; temperature typed in °F is saved in °C', (tester) async {
      final h = await pumpApp(tester, restoredSession: _elder);
      await _open(tester, '/health');

      // Blood sugar.
      await _tap(tester, find.byKey(const Key('add-health-record')));
      await tester.tap(find.byKey(const Key('kind-BLOOD_GLUCOSE')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('save-reading')));
      await tester.pumpAndSettle();
      expect(find.text('Please enter a number.'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('field-value')), '104');
      await tester.enterText(find.byKey(const Key('field-note')), 'before breakfast');
      await _tap(tester, find.byKey(const Key('save-reading')));
      expect(h.healthTracker.added.single.draft.kind, TrackerKind.bloodGlucose);
      expect(h.healthTracker.added.single.draft.value, 104);
      expect(h.healthTracker.added.single.draft.note, 'before breakfast');
      expect(h.healthTracker.added.single.elderId, isNull);
      expect(find.text('Reading saved'), findsOneWidget);
      expect(_inVital(TrackerKind.bloodGlucose, '104 mg/dL'), findsOneWidget);

      // Temperature: an out-of-range °F value is caught before sending.
      await _tap(tester, find.byKey(const Key('add-health-record')));
      await tester.tap(find.byKey(const Key('kind-BODY_TEMPERATURE')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('field-value')), '200');
      await _tap(tester, find.byKey(const Key('save-reading')));
      expect(find.text('Please check the value. It should be between 86 and 113 °F.'), findsOneWidget);
      expect(h.healthTracker.added, hasLength(1));
      await tester.enterText(find.byKey(const Key('field-value')), '98.6');
      await _tap(tester, find.byKey(const Key('save-reading')));
      expect(h.healthTracker.added.last.draft.value, closeTo(37.0, 0.001));
      expect(_inVital(TrackerKind.bodyTemperature, '98.6 °F'), findsOneWidget);
    });

    testWidgets('edits and deletes a hand-typed reading; device readings have no menu', (tester) async {
      final h = await pumpApp(tester, restoredSession: _elder);
      final mine = h.healthTracker.seed(TrackerKind.bloodPressure, _ago(const Duration(minutes: 20)), systolic: 140, diastolic: 90);
      final device = h.healthTracker.seed(TrackerKind.bloodGlucose, _ago(const Duration(hours: 2)), value: 110, source: ReadingSource.device);
      await _open(tester, '/health');

      expect(find.byKey(Key('log-menu-${device.id}')), findsNothing);
      await _tap(tester, find.byKey(Key('log-menu-${mine.id}')));
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      expect(find.text('Edit reading'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, '140'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('field-systolic')), '135');
      await _tap(tester, find.byKey(const Key('save-reading')));
      expect(h.healthTracker.updated.single.id, mine.id);
      expect(h.healthTracker.updated.single.draft.systolic, 135);
      expect(find.text('Reading updated'), findsOneWidget);
      expect(_inVital(TrackerKind.bloodPressure, '135/90 mmHg'), findsOneWidget);

      await _tap(tester, find.byKey(Key('log-menu-${mine.id}')));
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Delete this reading?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('confirm-delete-reading')));
      await tester.pumpAndSettle();
      expect(h.healthTracker.deleted, [mine.id]);
      expect(find.text('Reading deleted'), findsOneWidget);
      expect(_inVital(TrackerKind.bloodPressure, 'No reading yet'), findsOneWidget);
    });

    testWidgets('switches between 7 and 30 days and between metrics', (tester) async {
      final h = await pumpApp(tester, restoredSession: _elder);
      _seedVitals(h);
      await _open(tester, '/health');
      expect(h.healthTracker.overviewCalls.last.days, 7);

      await _tap(tester, find.byKey(const Key('trend-range')));
      await tester.tap(find.text('Last 30 Days').last);
      await tester.pumpAndSettle();
      expect(h.healthTracker.overviewCalls.last.days, 30);
      expect(find.text('Rose'), findsOneWidget); // the page stayed up while loading

      await _tap(tester, find.byKey(const Key('trend-HEART_RATE')));
      final chart = find.byKey(const Key('health-trend-chart'));
      await tester.ensureVisible(chart);
      await tester.tapAt(tester.getBottomRight(chart) - const Offset(16, 40));
      await tester.pumpAndSettle();
      // Tapping a vital card picks its trend too.
      await _tap(tester, find.byKey(const Key('vital-BLOOD_GLUCOSE')));
      final chip = tester.widget<ChoiceChip>(find.byKey(const Key('trend-BLOOD_GLUCOSE')));
      expect(chip.selected, isTrue);
    });

    testWidgets('empty: says so, offers a labelled local example that is never saved', (tester) async {
      final h = await pumpApp(tester, restoredSession: _elder);
      await _open(tester, '/health');

      expect(find.text('No reading yet'), findsNWidgets(4));
      expect(find.text('No readings in this period yet.'), findsOneWidget);
      expect(find.text('No readings recorded yet. Tap Add Record to write one down.'), findsOneWidget);
      expect(find.text('No smartwatch connected. Readings can still be added by hand.'), findsOneWidget);

      await _tap(tester, find.byKey(const Key('see-example')));
      expect(find.text('DEMO DATA – NOT REAL HEALTH READINGS'), findsOneWidget);
      expect(find.byKey(const Key('add-health-record')), findsNothing);
      expect(find.text('No reading yet'), findsNothing);
      expect(find.text('Demo'), findsWidgets);
      expect(find.byKey(const Key('view-all-logs')), findsNothing);

      await _tap(tester, find.text('Back to real readings'));
      expect(find.text('DEMO DATA – NOT REAL HEALTH READINGS'), findsNothing);
      expect(find.text('No reading yet'), findsNWidgets(4));
      expect(h.healthTracker.added, isEmpty);
    });

    testWidgets('server demo mode: loads the labelled demo watch instead of offering a local example', (tester) async {
      final h = await pumpApp(tester, restoredSession: _elder);
      h.healthTracker.demoMode = true;
      await _open(tester, '/health');
      expect(find.text('DEMO DATA – NOT REAL HEALTH READINGS'), findsOneWidget);
      expect(find.byKey(const Key('see-example')), findsNothing);
      await _tap(tester, find.byKey(const Key('load-demo-watch')));
      expect(h.wearables.demoConnects, 1);
    });

    testWidgets('shows the watch readings it has, and a dash (not 0) for the rest', (tester) async {
      final h = await pumpApp(tester, restoredSession: _elder);
      h.healthTracker
        ..wearableConnected = true
        ..smartwatch = SmartwatchSnapshot(
          heartRate: Reading(value: 68, unit: 'bpm', measuredAt: _ago(const Duration(minutes: 5)), source: ReadingSource.device),
          steps: 4200,
        );
      await _open(tester, '/health');
      final card = find.byKey(const Key('smartwatch-card'));
      await tester.ensureVisible(card);
      expect(find.descendant(of: card, matching: find.text('68 bpm')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('4,200')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('—')), findsNWidgets(3));
      expect(find.descendant(of: card, matching: find.text('0')), findsNothing);
    });

    testWidgets('error: explains, and Try again reloads', (tester) async {
      final h = await pumpApp(tester, restoredSession: _elder);
      _seedVitals(h);
      h.healthTracker.overviewError = DioException(
        requestOptions: RequestOptions(path: '/api/health-tracker/overview'),
        type: DioExceptionType.connectionError,
      );
      await _open(tester, '/health');
      expect(find.textContaining('Could not load health readings.'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);

      h.healthTracker.overviewError = null;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(_inVital(TrackerKind.bloodPressure, '120/80 mmHg'), findsOneWidget);
    });
  });

  testWidgets('View All lists every log by day and loads more pages', (tester) async {
    final h = await pumpApp(tester, restoredSession: _elder);
    for (var i = 0; i < 25; i++) {
      h.healthTracker.seed(TrackerKind.heartRate, _ago(Duration(hours: 2 + i * 6)), value: 60.0 + i);
    }
    await _open(tester, '/health');
    expect(find.descendant(of: find.byKey(const Key('recent-health-logs')), matching: find.text('Heart Rate')), findsNWidgets(5));

    await _tap(tester, find.byKey(const Key('view-all-logs')));
    expect(find.text('All Health Logs'), findsOneWidget);
    expect(find.text('Today'), findsWidgets);
    await tester.scrollUntilVisible(find.byKey(const Key('load-more-logs')), 400, scrollable: find.byType(Scrollable).last);
    await tester.tap(find.byKey(const Key('load-more-logs')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('load-more-logs')), findsNothing);
    await tester.scrollUntilVisible(find.text('60 bpm'), 400, scrollable: find.byType(Scrollable).last);
    expect(find.text('60 bpm'), findsOneWidget); // the oldest reading, from the second page
  });

  group('Health Tracker (caregiver)', () {
    testWidgets('elder has not shared: no readings or Add Record, medicines still shown, read-only', (tester) async {
      final h = await pumpApp(tester, restoredSession: _caregiver);
      h.dashboard.dashboardToReturn = [_row()];
      h.healthTracker.shared = false;
      _seedMedicines(h);
      await _open(tester, '/health/elder/e1');

      expect(h.healthTracker.overviewCalls.last.elderId, 'e1');
      expect(find.byKey(const Key('health-not-shared')), findsOneWidget);
      expect(find.textContaining('Rose has not chosen to share health readings'), findsOneWidget);
      expect(find.byKey(const Key('add-health-record')), findsNothing);
      expect(find.byKey(const Key('recent-health-logs')), findsNothing);
      expect(find.byKey(const Key('vital-BLOOD_PRESSURE')), findsNothing);
      await tester.ensureVisible(find.byKey(const Key('medication-reminders')));
      expect(find.text('Amlodipine'), findsOneWidget);
      expect(find.byKey(const Key('dose-menu-d3')), findsNothing); // only the elder marks doses
      expect(h.medicines.lastDosesElderId, 'e1');
    });

    testWidgets('shared: adds a reading for the linked elder; can change only what they entered', (tester) async {
      final h = await pumpApp(tester, restoredSession: _caregiver);
      h.dashboard.dashboardToReturn = [_row()];
      h.healthTracker
        ..authorId = 'cg1'
        ..authorIsCaregiver = true;
      final elders = h.healthTracker.seed(TrackerKind.heartRate, _ago(const Duration(hours: 1)), value: 70, editable: false);
      await _open(tester, '/health/elder/e1');

      expect(find.byKey(Key('log-menu-${elders.id}')), findsNothing);
      await _tap(tester, find.byKey(const Key('add-health-record')));
      await tester.enterText(find.byKey(const Key('field-systolic')), '130');
      await tester.enterText(find.byKey(const Key('field-diastolic')), '85');
      await _tap(tester, find.byKey(const Key('save-reading')));
      expect(h.healthTracker.added.single.elderId, 'e1');
      expect(h.healthTracker.added.single.draft.kind, TrackerKind.bloodPressure);
      final logs = find.byKey(const Key('recent-health-logs'));
      expect(find.descendant(of: logs, matching: find.text('Added by Alex')), findsOneWidget);
      expect(find.byKey(Key('log-menu-${h.healthTracker.logsStore.last.id}')), findsOneWidget);
    });
  });
}
