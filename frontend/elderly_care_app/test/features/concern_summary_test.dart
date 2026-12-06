import 'package:elderly_care_app/features/medication_safety/domain/medication_safety_models.dart';
import 'package:elderly_care_app/features/medication_safety/presentation/safety_widgets.dart';
import 'package:flutter_test/flutter_test.dart';

MedicationConcern _concern(String type, String title, [Map<String, dynamic> evidence = const {}]) => MedicationConcern.fromJson({
  'id': 'c1',
  'type': type,
  'severity': 'WARNING',
  'status': 'OPEN',
  'title': title,
  'detail': 'A very long explanation that must not appear on the card.',
  'lastDetectedAt': '2026-12-06T10:00:00.000Z',
  'evidence': evidence,
});

void main() {
  test('missed doses collapse to one crisp line', () {
    final c = _concern('REPEATED_MISSED_DOSES', 'Several missed doses of Vicks', {'missedCount': 6, 'windowDays': 7});
    expect(concernSummary(c), '6 doses of Vicks missed in the past 7 days');
  });

  test('a side effect shows a fixed label, then the elder words', () {
    final c = MedicationConcern.fromJson({
      'id': 'c1',
      'type': 'SIDE_EFFECT_REPORTED',
      'severity': 'WARNING',
      'status': 'OPEN',
      'title': 'Side effect reported: stomach pain — contact the doctor or pharmacist today',
      'detail': 'Reported (voice): "My stomach hurts since the morning". This does not prove the medicine caused it. Next step: Call your doctor.',
      'lastDetectedAt': '2026-12-06T10:00:00.000Z',
      'evidence': {},
    });
    expect(concernSummary(c), 'Side effect reported');
    expect(reportedWords(c), 'My stomach hurts since the morning');
  });

  test('emergencies show only that they were reported', () {
    expect(concernSummary(_concern('EMERGENCY_SYMPTOMS_REPORTED', 'Emergency symptoms reported: chest pain')), 'Emergency symptoms reported');
    expect(reportedWords(_concern('REPEATED_MISSED_DOSES', 'x')), isNull);
  });
}
