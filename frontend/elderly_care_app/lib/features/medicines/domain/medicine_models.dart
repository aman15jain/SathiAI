enum DoseStatus { scheduled, reminded, taken, skipped, missed }

DoseStatus doseStatusFromString(String value) {
  switch (value) {
    case 'SCHEDULED':
      return DoseStatus.scheduled;
    case 'REMINDED':
      return DoseStatus.reminded;
    case 'TAKEN':
      return DoseStatus.taken;
    case 'SKIPPED':
      return DoseStatus.skipped;
    case 'MISSED':
      return DoseStatus.missed;
    default:
      return DoseStatus.scheduled;
  }
}

/// One active ingredient as printed on the strip/label (amount per tablet/capsule/ml).
class MedicineIngredient {
  const MedicineIngredient({required this.name, this.strengthAmount, this.strengthUnit});

  final String name;
  final double? strengthAmount;
  final String? strengthUnit;

  String get label => strengthAmount == null ? name : '$name ${_trim(strengthAmount!)} ${strengthUnit ?? ''}'.trim();

  factory MedicineIngredient.fromJson(Map<String, dynamic> json) => MedicineIngredient(
    name: json['name'] as String,
    strengthAmount: (json['strengthAmount'] as num?)?.toDouble(),
    strengthUnit: json['strengthUnit'] as String?,
  );

  Map<String, dynamic> toJson() => {'name': name, 'strengthAmount': ?strengthAmount, 'strengthUnit': ?strengthUnit};
}

String _trim(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();

/// What the prescriber wrote, recorded separately from what is taken so the backend can compare
/// them. Every field is optional: unknown stays null (it is never guessed).
class MedicinePrescription {
  const MedicinePrescription({
    this.prescribedName,
    this.prescribedStrengthAmount,
    this.prescribedStrengthUnit,
    this.unitsPerDose,
    this.timesPerDay,
    this.maxUnitsPerDay,
    this.prescriberName,
    this.prescribedOn,
    this.notes,
  });

  final String? prescribedName;
  final double? prescribedStrengthAmount;
  final String? prescribedStrengthUnit;
  final double? unitsPerDose;
  final int? timesPerDay;
  final double? maxUnitsPerDay;
  final String? prescriberName;

  /// "YYYY-MM-DD".
  final String? prescribedOn;
  final String? notes;

  factory MedicinePrescription.fromJson(Map<String, dynamic> json) => MedicinePrescription(
    prescribedName: json['prescribedName'] as String?,
    prescribedStrengthAmount: (json['prescribedStrengthAmount'] as num?)?.toDouble(),
    prescribedStrengthUnit: json['prescribedStrengthUnit'] as String?,
    unitsPerDose: (json['unitsPerDose'] as num?)?.toDouble(),
    timesPerDay: json['timesPerDay'] as int?,
    maxUnitsPerDay: (json['maxUnitsPerDay'] as num?)?.toDouble(),
    prescriberName: json['prescriberName'] as String?,
    prescribedOn: (json['prescribedOn'] as String?)?.substring(0, 10),
    notes: json['notes'] as String?,
  );

  Map<String, dynamic> toJson() => {
    'prescribedName': prescribedName,
    'prescribedStrengthAmount': prescribedStrengthAmount,
    'prescribedStrengthUnit': prescribedStrengthUnit,
    'unitsPerDose': unitsPerDose,
    'timesPerDay': timesPerDay,
    'maxUnitsPerDay': maxUnitsPerDay,
    'prescriberName': prescriberName,
    'prescribedOn': prescribedOn,
    'notes': notes,
  };
}

class Medicine {
  const Medicine({
    required this.id,
    required this.name,
    required this.dosage,
    required this.isActive,
    this.instructions,
    this.genericName,
    this.brandName,
    this.doseUnit,
    this.unitsPerDose,
    this.ingredients = const [],
    this.prescription,
  });

  final String id;
  final String name;
  final String dosage;
  final String? instructions;
  final bool isActive;

  // Phase 13: optional structured details (null / empty = not recorded).
  final String? genericName;
  final String? brandName;
  final String? doseUnit;
  final double? unitsPerDose;
  final List<MedicineIngredient> ingredients;
  final MedicinePrescription? prescription;

  factory Medicine.fromJson(Map<String, dynamic> json) => Medicine(
    id: json['id'] as String,
    name: json['name'] as String,
    dosage: json['dosage'] as String,
    instructions: json['instructions'] as String?,
    isActive: json['isActive'] as bool,
    genericName: json['genericName'] as String?,
    brandName: json['brandName'] as String?,
    doseUnit: json['doseUnit'] as String?,
    unitsPerDose: (json['unitsPerDose'] as num?)?.toDouble(),
    ingredients: ((json['ingredients'] as List?) ?? const []).map((e) => MedicineIngredient.fromJson(e as Map<String, dynamic>)).toList(),
    prescription: json['prescription'] == null ? null : MedicinePrescription.fromJson(json['prescription'] as Map<String, dynamic>),
  );
}

class MedicineSchedule {
  const MedicineSchedule({
    required this.id,
    required this.medicineId,
    required this.timesOfDay,
    required this.daysOfWeek,
    required this.startDate,
    required this.isActive,
    this.endDate,
  });

  final String id;
  final String medicineId;
  final List<String> timesOfDay;
  final List<int> daysOfWeek;
  final DateTime startDate;
  final DateTime? endDate;
  final bool isActive;

  factory MedicineSchedule.fromJson(Map<String, dynamic> json) => MedicineSchedule(
    id: json['id'] as String,
    medicineId: json['medicineId'] as String,
    timesOfDay: (json['timesOfDay'] as List).cast<String>(),
    daysOfWeek: (json['daysOfWeek'] as List).cast<int>(),
    startDate: DateTime.parse(json['startDate'] as String),
    endDate: json['endDate'] == null ? null : DateTime.parse(json['endDate'] as String),
    isActive: json['isActive'] as bool,
  );
}

class MedicineDose {
  const MedicineDose({required this.id, required this.medicineId, required this.scheduledFor, required this.status, this.respondedAt});

  final String id;
  final String medicineId;
  final DateTime scheduledFor;
  final DoseStatus status;

  /// When the elder marked it taken/skipped — used to tell "taken" from "taken late".
  final DateTime? respondedAt;

  factory MedicineDose.fromJson(Map<String, dynamic> json) => MedicineDose(
    id: json['id'] as String,
    medicineId: json['medicineId'] as String,
    scheduledFor: DateTime.parse(json['scheduledFor'] as String).toLocal(),
    status: doseStatusFromString(json['status'] as String),
    respondedAt: json['respondedAt'] == null ? null : DateTime.parse(json['respondedAt'] as String).toLocal(),
  );
}

/// A dose joined with its medicine, assembled client-side for display
/// (see features/medicines/application/dose_view.dart).
class DoseView {
  const DoseView({required this.dose, this.medicine});
  final MedicineDose dose;
  final Medicine? medicine;

  String get medicineName => medicine?.name ?? 'Medicine';
  String get dosage => medicine?.dosage ?? '';
}

class AdherenceSummary {
  const AdherenceSummary({
    required this.from,
    required this.to,
    required this.scheduled,
    required this.reminded,
    required this.taken,
    required this.skipped,
    required this.missed,
    required this.totalDue,
    this.takenRate,
  });

  final String from;
  final String to;
  final int scheduled;
  final int reminded;
  final int taken;
  final int skipped;
  final int missed;
  final int totalDue;
  final int? takenRate;

  factory AdherenceSummary.fromJson(Map<String, dynamic> json) => AdherenceSummary(
    from: json['from'] as String,
    to: json['to'] as String,
    scheduled: json['scheduled'] as int,
    reminded: json['reminded'] as int,
    taken: json['taken'] as int,
    skipped: json['skipped'] as int,
    missed: json['missed'] as int,
    totalDue: json['totalDue'] as int,
    takenRate: json['takenRate'] as int?,
  );
}
