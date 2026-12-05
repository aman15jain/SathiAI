import 'package:elderly_care_app/features/medication_safety/domain/medication_safety_models.dart';
import 'package:elderly_care_app/features/medicines/domain/medicine_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/pump_app.dart';


MedicationConcern _concern({String id = 'c1', String severity = 'WARNING', String title = 'Crocin and Dolo 650 contain the same ingredient', Map<String, dynamic>? evidence}) =>
    MedicationConcern.fromJson({
      'id': id,
      'medicineId': null,
      'type': 'DUPLICATE_INGREDIENT',
      'severity': severity,
      'status': 'OPEN',
      'title': title,
      'detail': 'Taking them together may mean taking more paracetamol than intended. Please check with the doctor or pharmacist.',
      'evidence': evidence,
      'lastDetectedAt': '2026-12-01T10:00:00.000Z',
      'resolutionNote': null,
    });

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _loginAsElder(WidgetTester tester) async {
  await tester.enterText(find.byType(TextFormField).first, 'elder@example.com');
  await tester.enterText(find.byType(TextFormField).last, 'correct-horse-1');
  await tester.tap(find.text('Log In'));
  await tester.pumpAndSettle();
}

Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(finder, 200, scrollable: find.byType(Scrollable).last);
  await tester.pumpAndSettle();
}

Future<void> _openSafetyScreen(WidgetTester tester) async {
  await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Medicines')));
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip('Medicine safety'));
  await tester.pumpAndSettle();
}

void main() {
  group('models', () {
    test('an unknown status is treated as incomplete, never as a better outcome', () {
      expect(safetyStatusFromString('SAFE'), SafetyStatus.incomplete);
      expect(safetyStatusFromString(null), SafetyStatus.incomplete);
      expect(safetyStatusFromString('URGENT'), SafetyStatus.urgent);
    });

    test('no status label ever says "safe"', () {
      for (final s in SafetyStatus.values) {
        expect(s.label.toLowerCase(), isNot(contains('safe')));
      }
    });

    test('citations in a concern come from verified reference data, and info-only concerns are not interruptions', () {
      final c = _concern(evidence: {'citation': {'sourceId': 'x', 'sourceName': 'Test Formulary', 'edition': '1st', 'page': '533'}});
      expect(c.citations.single.label, 'Test Formulary, 1st, page 533');
      expect(c.citations.single.verified, isTrue);
      final snapshot = SafetyCheckSnapshot.fromJson({
        'status': 'CONCERNS_FOUND',
        'openConcerns': [
          {'id': 'a', 'type': 'MISSING_CLINICAL_INFO', 'severity': 'INFO', 'status': 'OPEN', 'title': 't', 'detail': 'd', 'lastDetectedAt': '2026-12-01T10:00:00.000Z'},
          {'id': 'b', 'type': 'DUPLICATE_INGREDIENT', 'severity': 'WARNING', 'status': 'OPEN', 'title': 't', 'detail': 'd', 'lastDetectedAt': '2026-12-01T10:00:00.000Z'},
        ],
      })!;
      expect(snapshot.notable.map((c) => c.id), ['b']);
    });

    test('a medicine without the new fields still parses (older backend / cached data)', () {
      final m = Medicine.fromJson({'id': 'm1', 'name': 'Dolo', 'dosage': '1 tab', 'isActive': true});
      expect(m.ingredients, isEmpty);
      expect(m.prescription, isNull);
    });
  });

  testWidgets('safety screen shows the status with its caveat, concerns, and lets the elder mark one as seen', (tester) async {
    final harness = await pumpApp(tester);
    harness.safety.summaryToReturn = SafetySummary(
      status: SafetyStatus.concernsFound,
      caveat: 'Sathi cannot confirm that a medicine is safe.',
      openConcerns: [_concern()],
      coverage: const [CheckCoverage(check: 'INTERACTIONS', status: 'NOT_PERFORMED', notes: ['No verified interaction data is loaded, so interactions could not be checked.'])],
      tracking: const [],
      windowDays: 7,
    );
    await _loginAsElder(tester);
    await _openSafetyScreen(tester);

    expect(find.text('Potential concern detected'), findsOneWidget);
    expect(find.text('Sathi cannot confirm that a medicine is safe.'), findsOneWidget);
    expect(find.text('Crocin and Dolo 650 contain the same ingredient'), findsOneWidget);
    await _tapVisible(tester, find.text('Mark as seen'));
    expect(harness.safety.acknowledged, ['c1']);
    await _scrollTo(tester, find.text('No verified interaction data is loaded, so interactions could not be checked.'));
    expect(find.text('What could not be fully checked'), findsOneWidget);
  });

  testWidgets('reporting a possible overdose shows emergency instructions immediately, with SOS and 112', (tester) async {
    final harness = await pumpApp(tester);
    harness.safety.sideEffectResultToReturn = const SideEffectResult(
      isEmergency: true,
      emergencyInstructions: 'This could be a medical emergency. Call 112 now (or 108 for an ambulance), or go to the nearest hospital.',
      matchedRedFlags: ['possible overdose'],
      message: 'This could be a medical emergency.',
      caveat: 'These are possible links only.',
    );
    await _loginAsElder(tester);
    await _openSafetyScreen(tester);
    await _tapVisible(tester, find.text('Report a side effect'));

    await tester.enterText(find.byType(TextField), 'I took too many tablets');
    await _tapVisible(tester, find.text('Send'));

    expect(harness.safety.lastSideEffectDescription, 'I took too many tablets');
    expect(find.text('Get help now'), findsOneWidget);
    expect(find.textContaining('Call 112 now'), findsOneWidget);
    expect(find.text('Call 112'), findsOneWidget);

    await _tapVisible(tester, find.text('Open SOS to alert family'));
    // The SOS confirm screen opens; nothing is sent until the elder confirms there.
    expect(find.text('If you need help right now, press the button below.'), findsOneWidget);
    expect(harness.emergency.eventsToReturn, isEmpty);
  });

  testWidgets('a non-emergency report lists possible links with their verification status and the no-causation caveat', (tester) async {
    final harness = await pumpApp(tester);
    harness.safety.sideEffectResultToReturn = SideEffectResult(
      isEmergency: false,
      symptoms: const ['nausea'],
      associations: [
        SymptomAssociation.fromJson({
          'medicineName': 'Glycomet',
          'symptom': 'nausea',
          'detail': 'nausea is mentioned among the side effects listed for Glycomet (from a summary that has not been clinically verified).',
          'verification': 'UNVERIFIED',
          'citations': [
            {'sourceId': '', 'sourceName': 'SathiAI curated plain-language summaries'},
          ],
        }),
      ],
      message: "Thank you for telling me. Don't stop or change any medicine on your own.",
      caveat: 'These are possible links only — they do not mean the medicine caused the symptom.',
    );
    await _loginAsElder(tester);
    await _openSafetyScreen(tester);
    await _tapVisible(tester, find.text('Report a side effect'));
    await _tapVisible(tester, find.text('Feeling sick'));
    await _tapVisible(tester, find.text('Send'));

    expect(harness.safety.lastSideEffectDescription, 'I feel feeling sick');
    expect(find.text('Possible links to your medicines'), findsOneWidget);
    expect(find.textContaining('not clinically verified'), findsWidgets);
    expect(find.text('These are possible links only — they do not mean the medicine caused the symptom.'), findsOneWidget);
    expect(find.text('Get help now'), findsNothing);
  });

  testWidgets('medicine details show the prescription comparison, cited information, and survive the AI being down', (tester) async {
    final harness = await pumpApp(tester);
    harness.medicines.medicinesToReturn = const [
      Medicine(id: 'm1', name: 'Glycomet 500', dosage: '1 tablet', isActive: true, ingredients: [MedicineIngredient(name: 'Metformin', strengthAmount: 500, strengthUnit: 'mg')]),
    ];
    harness.safety
      ..overviewToReturn = const MedicineOverview(
        status: SafetyStatus.concernsFound,
        caveat: 'Sathi cannot confirm that a medicine is safe.',
        hasPrescription: true,
        rows: [
          ComparisonRow(field: 'TIMES_PER_DAY', label: 'Times a day', prescribed: '1', recorded: '2 (scheduled)', matches: false),
          ComparisonRow(field: 'DAILY_MAXIMUM', label: 'Daily maximum', matches: null),
        ],
        concerns: [],
      )
      ..informationUnavailable = true;
    await _loginAsElder(tester);

    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Medicines')));
    await tester.pumpAndSettle();
    await _tapVisible(tester, find.text('Glycomet 500'));

    expect(find.text('Metformin 500 mg'), findsOneWidget);
    await _scrollTo(tester, find.text('Times a day'));
    expect(find.text('Different'), findsOneWidget);
    await _scrollTo(tester, find.text("Can't compare"));
    expect(find.text('Prescription: not recorded'), findsOneWidget);
    await _scrollTo(tester, find.textContaining("isn't available right now"));
    expect(find.textContaining('Your safety check above is not affected'), findsOneWidget);
  });

  testWidgets('information sections show source text with citations; missing dosage is labelled unavailable', (tester) async {
    final harness = await pumpApp(tester);
    harness.medicines.medicinesToReturn = const [Medicine(id: 'm1', name: 'Glycomet 500', dosage: '1 tablet', isActive: true)];
    harness.safety
      ..overviewToReturn = const MedicineOverview(status: SafetyStatus.incomplete, caveat: 'caveat', hasPrescription: false, rows: [], concerns: [])
      ..informationToReturn = MedicineInformation.fromJson({
        'matched': true,
        'ambiguous': false,
        'confidence': 'medium',
        'conflicts': [],
        'disclaimer': 'General information from the sources listed, not medical advice.',
        'sections': [
          {
            'key': 'side_effects',
            'title': 'Side effects',
            'available': true,
            'text': 'Common side effects include nausea.',
            'citations': [
              {'sourceId': 'nfi', 'sourceName': 'Test Formulary', 'edition': '6th', 'page': '533', 'section': 'side_effects', 'verificationStatus': 'verified'},
            ],
            'note': null,
          },
          {'key': 'dosage', 'title': 'Dosage', 'available': false, 'text': null, 'citations': [], 'note': 'No verified dosage information is available.'},
        ],
      });
    await _loginAsElder(tester);

    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Medicines')));
    await tester.pumpAndSettle();
    await _tapVisible(tester, find.text('Glycomet 500'));

    await _scrollTo(tester, find.text('Side effects'));
    await _tapVisible(tester, find.text('Side effects'));
    expect(find.text('Common side effects include nausea.'), findsOneWidget);
    expect(find.text('Source: Test Formulary, 6th, page 533 · verified'), findsOneWidget);
    await _tapVisible(tester, find.widgetWithText(ExpansionTile, 'Dosage'));
    expect(find.text('No verified dosage information is available.'), findsOneWidget);
    expect(find.text('Not available'), findsOneWidget);
  });

  testWidgets('adding a medicine sends strip details and shows a warning found by the safety check', (tester) async {
    final harness = await pumpApp(tester);
    harness.medicines.safetyAfterAdd = SafetyCheckSnapshot(status: SafetyStatus.concernsFound, openConcerns: [_concern()]);
    await _loginAsElder(tester);

    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Medicines')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add Medicine'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Medicine Name'), 'Dolo 650');
    await tester.enterText(find.widgetWithText(TextFormField, 'Dosage'), '1 tab');
    await _tapVisible(tester, find.text('Details from the strip (optional)'));
    await tester.enterText(find.widgetWithText(TextFormField, 'Active ingredient'), 'Paracetamol');
    await tester.enterText(find.widgetWithText(TextFormField, 'Strength'), '650');
    await tester.enterText(find.widgetWithText(TextFormField, 'How many each time'), '1');
    await _tapVisible(tester, find.text('Save Medicine'));

    final sent = harness.medicines.addedDetails.single;
    expect(sent.ingredients.single.label, 'Paracetamol 650 mg');
    expect(sent.unitsPerDose, 1);
    expect(find.text('Saved — please check this'), findsOneWidget);
    expect(find.text('Crocin and Dolo 650 contain the same ingredient'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Saved — please check this'), findsNothing);
  });
}
