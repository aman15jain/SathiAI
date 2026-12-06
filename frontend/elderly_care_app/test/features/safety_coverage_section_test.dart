import 'package:elderly_care_app/features/medication_safety/presentation/safety_coverage_section.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a medicine note becomes a name plus chips for what is missing', () {
    final n = parseCoverageNote('Vicks: composition (active ingredients), amount taken each time, prescription details not recorded.');
    expect(n.medicine, 'Vicks');
    expect(n.missing, ['composition (active ingredients)', 'amount taken each time', 'prescription details']);
    expect(parseCoverageNote('Dolo: prescription details not recorded.').missing, ['prescription details']);
    expect(parseCoverageNote('Augumintin 650: composition (active ingredients), amount taken each time not recorded.').missing, ['composition (active ingredients)', 'amount taken each time']);
  });

  test('anything else stays as plain text so no wording is lost', () {
    for (final raw in [
      'Not checked (composition not recorded): Pantocid DSR, Crocin, Vicks.',
      'No verified interaction data is loaded, so interactions could not be checked.',
      'Allergies have not been recorded.',
    ]) {
      final n = parseCoverageNote(raw);
      expect(n.medicine, isNull, reason: raw);
      expect(n.raw, raw);
    }
  });
}
