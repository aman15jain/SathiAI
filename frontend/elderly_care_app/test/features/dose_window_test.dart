import 'package:elderly_care_app/features/medicines/domain/dose_window.dart';
import 'package:elderly_care_app/features/medicines/domain/medicine_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final t = DateTime(2026, 11, 30, 21); // 9:00 PM dose
  DateTime at(int minutes) => t.add(Duration(minutes: minutes));
  MedicineDose dose({DoseStatus status = DoseStatus.scheduled, DateTime? respondedAt}) =>
      MedicineDose(id: 'd1', medicineId: 'm1', scheduledFor: t, status: status, respondedAt: respondedAt);

  test('window boundaries match the 8:45 / 9:15 / 10:00 PM rule', () {
    expect(doseWindowAt(t, at(-6 * 60)), DoseWindow.upcoming); // afternoon
    expect(doseWindowAt(t, at(-16)), DoseWindow.upcoming);
    expect(doseWindowAt(t, at(-15)), DoseWindow.open); // 8:45 PM
    expect(doseWindowAt(t, at(15)), DoseWindow.open); // 9:15 PM
    expect(doseWindowAt(t, at(16)), DoseWindow.late);
    expect(doseWindowAt(t, at(60)), DoseWindow.late); // 10:00 PM
    expect(doseWindowAt(t, at(61)), DoseWindow.missed);
  });

  test('a pending dose can only be responded to inside the window', () {
    expect(dose().canRespond(at(-30)), isFalse);
    expect(dose().canRespond(at(0)), isTrue);
    expect(dose().canRespond(at(45)), isTrue);
    expect(dose().canRespond(at(90)), isFalse);
    expect(dose(status: DoseStatus.missed).canRespond(at(0)), isFalse);
  });

  test('a pending dose past the window is shown as missed before the server sweep runs', () {
    expect(dose().isEffectivelyMissed(at(61)), isTrue);
    expect(dose().isEffectivelyMissed(at(30)), isFalse);
  });

  test('taken late only after the on-time window', () {
    expect(dose(status: DoseStatus.taken, respondedAt: at(10)).isTakenLate, isFalse);
    expect(dose(status: DoseStatus.taken, respondedAt: at(40)).isTakenLate, isTrue);
  });

  test('opens 15 minutes before the scheduled time', () {
    expect(doseOpensAt(t), DateTime(2026, 11, 30, 20, 45));
  });
}
