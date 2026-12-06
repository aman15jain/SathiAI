import 'dart:async';

import 'package:dio/dio.dart';
import 'package:elderly_care_app/features/ai/data/ai_repository.dart';
import 'package:elderly_care_app/features/auth/domain/app_user.dart';
import 'package:elderly_care_app/features/dashboard/domain/elder_dashboard_row.dart';
import 'package:elderly_care_app/features/medication_safety/domain/medication_safety_models.dart';
import 'package:elderly_care_app/features/medicines/domain/medicine_models.dart';
import 'package:elderly_care_app/features/notifications/domain/app_notification.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/pump_app.dart';

// Fixtures below have the exact JSON shape the Node backend returns, parsed through the app's own
// fromJson — the UI under test is the production UI, with the network replaced by fakes.

const _caregiver = AppUser(id: 'cg1', email: 'caregiver@example.com', role: AppRole.caregiver, preferredLanguage: 'en', fullName: 'Alex');

MedicationConcern _concern(String id, String type, String severity, String title, {Map<String, dynamic>? evidence}) => MedicationConcern.fromJson({
  'id': id,
  'medicineId': null,
  'type': type,
  'severity': severity,
  'status': 'OPEN',
  'title': title,
  'detail': 'Please check with the doctor or pharmacist.',
  'evidence': evidence ?? {'rule': 'DUPLICATE_INGREDIENT', 'ingredient': 'paracetamol', 'eventKey': 'x'},
  'lastDetectedAt': '2026-12-02T10:00:00.000Z',
});

SafetySummary _summary({SafetyStatus status = SafetyStatus.concernsFound, List<MedicationConcern>? concerns}) => SafetySummary.fromJson({
  'status': switch (status) {
    SafetyStatus.urgent => 'URGENT',
    SafetyStatus.concernsFound => 'CONCERNS_FOUND',
    SafetyStatus.incomplete => 'INCOMPLETE',
    SafetyStatus.noIssuesDetected => 'NO_ISSUES_DETECTED',
  },
  'statusLabel': 'ignored by the app',
  'caveat': 'Sathi cannot confirm that a medicine is safe.',
  'openConcerns': [],
  'coverage': [
    {'check': 'DAILY_DOSE_LIMIT', 'status': 'PARTIAL', 'notes': ['No verified daily limit is available for: paracetamol.']},
  ],
  'tracking': {
    'windowDays': 7,
    'note': 'Counts only doses confirmed as taken. Reminders are not counted as taken.',
    'medicines': [
      {'medicineId': 'm1', 'name': 'Crocin', 'confirmedLast24h': 2, 'unitsLast24h': 2, 'doseUnit': 'tablet', 'takenInWindow': 9, 'missedInWindow': 3, 'skippedInWindow': 1},
    ],
  },
  'lastCheckedAt': '2026-12-02T10:05:00.000Z',
}).withConcerns(concerns ?? [_concern('c1', 'DUPLICATE_INGREDIENT', 'WARNING', 'Crocin and Dolo contain the same ingredient')]);

extension on SafetySummary {
  SafetySummary withConcerns(List<MedicationConcern> c) => SafetySummary(
    status: status,
    caveat: caveat,
    openConcerns: c,
    coverage: coverage,
    tracking: tracking,
    windowDays: windowDays,
    trackingNote: trackingNote,
    lastCheckedAt: lastCheckedAt,
  );
}

const _crocin = Medicine(
  id: 'm1',
  name: 'Crocin',
  dosage: '1 tablet',
  isActive: true,
  genericName: 'Paracetamol',
  ingredients: [MedicineIngredient(name: 'Paracetamol', strengthAmount: 500, strengthUnit: 'mg')],
);

const _overview = MedicineOverview(status: SafetyStatus.incomplete, caveat: 'Sathi cannot confirm that a medicine is safe.', hasPrescription: false, rows: [], concerns: []);

ElderDashboardRow _row(String id, String name) => ElderDashboardRow(
  elderId: id,
  elderName: name,
  elderEmail: '$id@example.com',
  adherence: const AdherenceSummary(from: '2026-11-01', to: '2026-11-30', scheduled: 0, reminded: 0, taken: 0, skipped: 0, missed: 0, totalDue: 0),
  activity: const ElderActivitySummary(daysInRange: 7, activeDays: 3, medicineInteractionDays: 3, gameSessionDays: 1),
  activeEmergency: false,
);

Future<void> _login(WidgetTester tester, String email) async {
  await tester.enterText(find.byType(TextFormField).first, email);
  await tester.enterText(find.byType(TextFormField).last, 'correct-horse-1');
  await tester.tap(find.text('Log In'));
  await tester.pumpAndSettle();
}

Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(finder, 250, scrollable: find.byType(Scrollable).last);
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<TestHarness> _elder(WidgetTester tester) async {
  final h = await pumpApp(tester);
  h.medicines.medicinesToReturn = const [_crocin];
  h.medicines.adherenceToReturn = const AdherenceSummary(from: '2026-11-03', to: '2026-12-02', scheduled: 0, reminded: 0, taken: 9, skipped: 1, missed: 3, totalDue: 13, takenRate: 69);
  h.safety
    ..summaryToReturn = _summary()
    ..overviewToReturn = _overview
    ..informationUnavailable = true
    ..reportsToReturn = [
      SideEffectReportEntry.fromJson({'id': 'r1', 'description': 'I feel dizzy', 'channel': 'VOICE', 'matchedSymptoms': ['dizziness'], 'isEmergency': false, 'createdAt': '2026-12-02T09:00:00.000Z'}),
    ];
  return h;
}

Future<TestHarness> _caregiverWithElders(WidgetTester tester, List<ElderDashboardRow> rows, {void Function(TestHarness h)? before}) async {
  final h = await pumpApp(tester);
  h.auth.userToReturn = _caregiver;
  h.dashboard.dashboardToReturn = rows;
  h.medicines.medicinesToReturn = const [_crocin];
  h.safety
    ..summaryToReturn = _summary()
    ..overviewToReturn = _overview
    ..informationUnavailable = true;
  before?.call(h);
  await _login(tester, 'caregiver@example.com');
  return h;
}

void main() {
  group('Elder', () {
    testWidgets('home shows the Medicine Safety card, which opens the full dashboard built from backend data', (tester) async {
      final h = await _elder(tester);
      await _login(tester, 'elder@example.com');

      await _scrollTo(tester, find.text('Medicine safety'));
      expect(find.text('Potential concern detected'), findsOneWidget);
      expect(find.text('1 concern needs review by a doctor or pharmacist.'), findsOneWidget);
      expect(find.text('Duplicate ingredient: 1'), findsOneWidget);
      expect(find.textContaining('Last safety check:'), findsOneWidget);
      expect(find.textContaining('100%'), findsNothing);

      await _tap(tester, find.text('Medicine safety'));
      expect(find.text('Medicine Safety'), findsOneWidget);
      expect(find.text('Report a side effect'), findsOneWidget);
      expect(find.text('Health details'), findsOneWidget);
      expect(find.text('Crocin and Dolo contain the same ingredient'), findsOneWidget);

      await _scrollTo(tester, find.text('1 tablet · Paracetamol 500 mg'));
      await _scrollTo(tester, find.text('Last 30 days: 69% of due doses confirmed as taken'));
      expect(find.text('9 taken · 3 missed · 1 skipped'), findsOneWidget);
      await _scrollTo(tester, find.text('I feel dizzy'));
      expect(find.textContaining('by voice'), findsOneWidget);
      await _scrollTo(tester, find.text('What could not be fully checked'));
      await _tap(tester, find.text('Daily maximum'));
      await _scrollTo(tester, find.text('No verified daily limit is available for: paracetamol.'));
      expect(h.safety.summaryElderIds.every((id) => id == null), isTrue);
    });

    testWidgets('a concern opens its details with the reason and supporting evidence', (tester) async {
      await _elder(tester);
      await _login(tester, 'elder@example.com');
      await _scrollTo(tester, find.text('Medicine safety'));
      await _tap(tester, find.text('Medicine safety'));

      await _tap(tester, find.text('View details and reasons'));
      expect(find.text('Why this was flagged'), findsOneWidget);
      expect(find.text('Ingredient: paracetamol'), findsOneWidget);
      expect(find.text('Check: duplicate ingredient'), findsOneWidget);
      expect(find.textContaining('Do not stop or change any medicine without their advice'), findsOneWidget);
    });

    testWidgets('empty state: nothing recorded yet', (tester) async {
      final h = await pumpApp(tester);
      h.safety
        ..summaryToReturn = _summary(status: SafetyStatus.noIssuesDetected, concerns: [])
        ..reportsToReturn = const [];
      await _login(tester, 'elder@example.com');
      await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Medicines')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Medicine safety'));
      await tester.pumpAndSettle();

      expect(find.text('Sathi cannot confirm that a medicine is safe.'), findsNothing);
      expect(find.text('No concerns need professional review right now.'), findsOneWidget);
      await _scrollTo(tester, find.text('No medicines are recorded.'));
      await _scrollTo(tester, find.text('No side effects reported in the last 31 days.'));
    });

    testWidgets('loading, then offline: no stale result is shown in its place', (tester) async {
      final h = await pumpApp(tester);
      await _login(tester, 'elder@example.com');
      h.safety.pendingSummary = Completer<SafetySummary>();
      await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Medicines')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Medicine safety'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(CircularProgressIndicator), findsWidgets);

      h.safety.pendingSummary!.completeError(DioException(requestOptions: RequestOptions(path: '/x'), type: DioExceptionType.connectionError));
      await tester.pumpAndSettle();
      expect(find.textContaining("You're offline, so medicine safety can't be checked right now"), findsOneWidget);
      expect(find.text('Potential concern detected'), findsNothing);
      expect(find.text('No issues found in performed checks'), findsNothing);
    });

    testWidgets('Ask Sathi AI about a medicine uses its generic name and shows the cited answer', (tester) async {
      final h = await _elder(tester);
      h.ai.medicineAnswerToReturn = MedicineAnswer.fromJson({
        'response': 'Common side effects include nausea. This is general information, not medical advice.',
        'confidence': 'medium',
        'conflicts': [],
        'citations': [
          {'sourceId': 'c', 'sourceName': 'SathiAI curated plain-language summaries', 'edition': null, 'page': null, 'section': 'side_effects', 'verificationStatus': 'unverified'},
        ],
      });
      await _login(tester, 'elder@example.com');
      await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Medicines')));
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Crocin'));
      await _scrollTo(tester, find.text('Ask Sathi AI about this medicine'));
      await _tap(tester, find.text('Ask Sathi AI about this medicine'));
      await _tap(tester, find.text('Side effects'));

      expect(h.ai.askedQuestions, ['What are the side effects of Paracetamol?']);
      expect(find.textContaining('Common side effects include nausea'), findsOneWidget);
      expect(find.text('Source: SathiAI curated plain-language summaries · not clinically verified'), findsOneWidget);
    });

    testWidgets('confirming a dose refreshes the safety summary automatically', (tester) async {
      final h = await _elder(tester);
      h.medicines.dosesToReturn = [
        MedicineDose(id: 'd1', medicineId: 'm1', scheduledFor: DateTime.now().subtract(const Duration(minutes: 5)), status: DoseStatus.scheduled),
      ];
      await _login(tester, 'elder@example.com');
      final before = h.safety.summaryElderIds.length;

      await _tap(tester, find.widgetWithText(FilledButton, 'Take Medicine'));
      expect(h.medicines.takenDoseIds, ['d1']);
      expect(h.safety.summaryElderIds.length, greaterThan(before));
    });
  });

  group('Caregiver', () {
    testWidgets('dashboard shows the Medicine Safety section for the selected elder and opens a read-only report', (tester) async {
      final h = await _caregiverWithElders(tester, [_row('e1', 'Grandma Rose')]);

      await _scrollTo(tester, find.text('Medicine Safety'));
      expect(find.text('Potential concern detected'), findsOneWidget);
      expect(h.safety.summaryElderIds, contains('e1'));

      await _tap(tester, find.text('Full report'));
      expect(find.text('Medicine Safety · Grandma Rose'), findsOneWidget);
      expect(find.text('Read-only view: medicines and prescriptions can only be changed by the elder.'), findsOneWidget);
      expect(find.text('Report a side effect'), findsNothing);
      expect(find.text('Health details'), findsNothing);

      await _tap(tester, find.text('Mark as seen'));
      expect(h.safety.acknowledged, ['c1']);
    });

    testWidgets("a caregiver opening an elder's medicine gets a read-only view scoped to that elder", (tester) async {
      await _caregiverWithElders(tester, [_row('e1', 'Grandma Rose')]);
      await _scrollTo(tester, find.text('Full report'));
      await _tap(tester, find.text('Full report'));
      await _scrollTo(tester, find.text('1 tablet · Paracetamol 500 mg'));
      await _tap(tester, find.text('1 tablet · Paracetamol 500 mg'));

      expect(find.text('Contains'), findsOneWidget);
      await _scrollTo(tester, find.text('Prescribed vs recorded'));
      expect(find.text('Edit'), findsNothing);
      expect(find.text('Add'), findsNothing);
      expect(find.text('Ask Sathi AI about this medicine'), findsOneWidget);
      expect(find.text('Report a side effect'), findsNothing);
      expect(find.text('Delete Medicine'), findsNothing);
    });

    testWidgets('with several linked elders, each elder is shown separately and can be switched', (tester) async {
      final h = await _caregiverWithElders(tester, [_row('e1', 'Grandma Rose'), _row('e2', 'Grandpa Joe')]);
      await _scrollTo(tester, find.text('Full report'));
      await _tap(tester, find.text('Full report'));

      expect(find.widgetWithText(ChoiceChip, 'Grandma Rose'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, 'Grandpa Joe'), findsOneWidget);
      await _tap(tester, find.widgetWithText(ChoiceChip, 'Grandpa Joe'));
      expect(find.text('Medicine Safety · Grandpa Joe'), findsOneWidget);
      expect(h.safety.summaryElderIds.last, 'e2');
    });

    testWidgets("the backend's refusal for an unlinked elder is shown, not hidden", (tester) async {
      await _caregiverWithElders(tester, [_row('e1', 'Grandma Rose')], before: (h) => h.safety.summaryError = DioException(
        requestOptions: RequestOptions(path: '/api/medication-safety/summary'),
        response: Response(
          requestOptions: RequestOptions(path: '/api/medication-safety/summary'),
          statusCode: 403,
          data: {'success': false, 'error': {'code': 'FORBIDDEN', 'message': "You do not have access to this elder's information"}},
        ),
      ));
      await _scrollTo(tester, find.text('Full report'));
      await _tap(tester, find.text('Full report'));
      expect(find.text("You do not have access to this elder's information"), findsWidgets);
      expect(find.text('Potential concern detected'), findsNothing);
    });

    testWidgets("a medicine safety notification links to that elder's report", (tester) async {
      final h = await _caregiverWithElders(tester, [_row('e1', 'Grandma Rose')], before: (h) => h.notifications.notificationsToReturn = [
        AppNotification.fromJson({
          'id': 'n1',
          'type': 'MEDICATION_SAFETY',
          'title': 'Several missed doses of Crocin',
          'body': '3 doses were missed.',
          'data': {'elderId': 'e1', 'concernId': 'c1'},
          'createdAt': '2026-12-02T10:00:00.000Z',
          'readAt': null,
        }),
      ]);
      await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Notices')));
      await tester.pumpAndSettle();
      await _tap(tester, find.text('View safety report'));
      expect(find.text('Medicine Safety'), findsOneWidget);
      expect(h.safety.summaryElderIds.last, 'e1');
    });
  });
}
