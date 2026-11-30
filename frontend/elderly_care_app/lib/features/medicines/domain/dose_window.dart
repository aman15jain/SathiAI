import 'medicine_models.dart';

/// When a dose can be marked, relative to its scheduled time T. Mirrors the backend rule in
/// backend/src/modules/adherence/doseWindow.ts — the server enforces it; the app only uses it
/// to enable/disable buttons and explain why.
///
///   before T-15m       upcoming — button disabled ("Available from …")
///   T-15m .. T+15m     open     — taken on time
///   T+15m .. T+60m     late     — still allowed, recorded as "taken late"
///   after  T+60m       missed   — nothing can be recorded
const doseEarlyWindow = Duration(minutes: 15);
const doseOnTimeWindow = Duration(minutes: 15);
const doseMissedAfter = Duration(minutes: 60);

enum DoseWindow { upcoming, open, late, missed }

DoseWindow doseWindowAt(DateTime scheduledFor, DateTime now) {
  final diff = now.difference(scheduledFor);
  if (diff < -doseEarlyWindow) return DoseWindow.upcoming;
  if (diff <= doseOnTimeWindow) return DoseWindow.open;
  if (diff <= doseMissedAfter) return DoseWindow.late;
  return DoseWindow.missed;
}

/// The moment the "Take" button turns on for a dose.
DateTime doseOpensAt(DateTime scheduledFor) => scheduledFor.subtract(doseEarlyWindow);

extension DoseWindowX on MedicineDose {
  bool get isPending => status == DoseStatus.scheduled || status == DoseStatus.reminded;

  /// Pending doses whose window has closed are shown as missed right away, even before the
  /// server's periodic sweep flips their status.
  bool isEffectivelyMissed(DateTime now) =>
      status == DoseStatus.missed || (isPending && doseWindowAt(scheduledFor, now) == DoseWindow.missed);

  bool canRespond(DateTime now) {
    if (!isPending) return false;
    final w = doseWindowAt(scheduledFor, now);
    return w == DoseWindow.open || w == DoseWindow.late;
  }

  bool get isTakenLate =>
      status == DoseStatus.taken && respondedAt != null && respondedAt!.difference(scheduledFor) > doseOnTimeWindow;
}
