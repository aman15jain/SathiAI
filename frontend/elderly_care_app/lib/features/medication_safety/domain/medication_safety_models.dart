/// Medication safety data as reported by the backend's deterministic safety engine and the
/// knowledge-base (RAG) service. The app only displays these — it never computes a safety result,
/// and there is deliberately no "safe" status: the best outcome is "no issues found in the checks
/// that could be done", always shown with its caveat.
library;

enum SafetyStatus { urgent, concernsFound, incomplete, noIssuesDetected }

/// Anything unexpected is treated as incomplete — never as a better outcome than reported.
SafetyStatus safetyStatusFromString(String? value) => switch (value) {
  'URGENT' => SafetyStatus.urgent,
  'CONCERNS_FOUND' => SafetyStatus.concernsFound,
  'NO_ISSUES_DETECTED' => SafetyStatus.noIssuesDetected,
  _ => SafetyStatus.incomplete,
};

extension SafetyStatusText on SafetyStatus {
  String get label => switch (this) {
    SafetyStatus.urgent => 'Urgent escalation required',
    SafetyStatus.concernsFound => 'Potential concern detected',
    SafetyStatus.incomplete => 'Missing information — some checks could not be done',
    SafetyStatus.noIssuesDetected => 'No issues found in performed checks',
  };
}

enum ConcernSeverity { info, warning, urgent }

ConcernSeverity _severity(String? v) => switch (v) {
  'URGENT' => ConcernSeverity.urgent,
  'WARNING' => ConcernSeverity.warning,
  _ => ConcernSeverity.info,
};

enum ConcernStatus { open, acknowledged, resolved }

/// What a concern is about, for grouping and plain-language labels.
enum ConcernCategory { possibleOverdose, duplicateIngredient, interaction, allergy, sideEffect, missedDoses, prescriptionMismatch, healthCaution, missingInformation }

ConcernCategory concernCategoryFromType(String type) => switch (type) {
  'POSSIBLE_OVERDOSE' || 'EXCESS_CONFIRMED_DOSES' => ConcernCategory.possibleOverdose,
  'DUPLICATE_INGREDIENT' => ConcernCategory.duplicateIngredient,
  'POSSIBLE_INTERACTION' => ConcernCategory.interaction,
  'ALLERGY_MATCH' => ConcernCategory.allergy,
  'SIDE_EFFECT_REPORTED' || 'EMERGENCY_SYMPTOMS_REPORTED' => ConcernCategory.sideEffect,
  'REPEATED_MISSED_DOSES' => ConcernCategory.missedDoses,
  'PRESCRIPTION_MISMATCH' || 'DOSE_FREQUENCY_MISMATCH' => ConcernCategory.prescriptionMismatch,
  'HEALTH_CONDITION_CAUTION' => ConcernCategory.healthCaution,
  _ => ConcernCategory.missingInformation,
};

extension ConcernCategoryText on ConcernCategory {
  String get label => switch (this) {
    ConcernCategory.possibleOverdose => 'Possible overdose',
    ConcernCategory.duplicateIngredient => 'Duplicate ingredient',
    ConcernCategory.interaction => 'Interaction warning',
    ConcernCategory.allergy => 'Allergy warning',
    ConcernCategory.sideEffect => 'Side effect reported',
    ConcernCategory.missedDoses => 'Missed doses',
    ConcernCategory.prescriptionMismatch => 'Prescription mismatch',
    ConcernCategory.healthCaution => 'Health caution',
    ConcernCategory.missingInformation => 'Missing information',
  };
}

ConcernStatus _concernStatus(String? v) => switch (v) {
  'ACKNOWLEDGED' => ConcernStatus.acknowledged,
  'RESOLVED' => ConcernStatus.resolved,
  _ => ConcernStatus.open,
};

double? _num(Object? v) => (v as num?)?.toDouble();

/// Where a fact came from. `verified` is true only for clinician-verified sources.
class SourceCitation {
  const SourceCitation({required this.sourceName, required this.verified, this.edition, this.page, this.section});

  final String sourceName;
  final String? edition;
  final String? page;
  final String? section;
  final bool verified;

  String get label => [sourceName, if (edition != null && edition!.isNotEmpty) edition, if (page != null && page!.isNotEmpty) 'page $page'].join(', ');

  /// Citations inside a safety concern come only from VERIFIED reference data.
  factory SourceCitation.fromReference(Map<String, dynamic> json) => SourceCitation(
    sourceName: (json['sourceName'] ?? json['sourceId'] ?? 'Reference') as String,
    edition: json['edition'] as String?,
    page: json['page'] as String?,
    section: json['section'] as String?,
    verified: true,
  );

  factory SourceCitation.fromInformation(Map<String, dynamic> json) => SourceCitation(
    sourceName: json['sourceName'] as String,
    edition: json['edition'] as String?,
    page: json['page'] as String?,
    section: json['section'] as String?,
    verified: json['verificationStatus'] == 'verified',
  );
}

class MedicationConcern {
  const MedicationConcern({
    required this.id,
    required this.type,
    required this.severity,
    required this.status,
    required this.title,
    required this.detail,
    required this.lastDetectedAt,
    this.medicineId,
    this.citations = const [],
    this.resolutionNote,
    this.evidence = const {},
  });

  final String id;
  final String? medicineId;

  /// The rule and inputs the backend's deterministic check recorded (shown as supporting evidence).
  final Map<String, dynamic> evidence;

  ConcernCategory get category => concernCategoryFromType(type);

  /// Warnings and urgent concerns need a doctor or pharmacist to look at them.
  bool get requiresProfessionalReview => severity != ConcernSeverity.info;
  final String type;
  final ConcernSeverity severity;
  final ConcernStatus status;
  final String title;
  final String detail;
  final DateTime lastDetectedAt;
  final List<SourceCitation> citations;
  final String? resolutionNote;

  factory MedicationConcern.fromJson(Map<String, dynamic> json) {
    final evidence = json['evidence'];
    final citation = evidence is Map<String, dynamic> ? evidence['citation'] : null;
    return MedicationConcern(
      id: json['id'] as String,
      medicineId: json['medicineId'] as String?,
      type: json['type'] as String,
      severity: _severity(json['severity'] as String?),
      status: _concernStatus(json['status'] as String?),
      title: json['title'] as String,
      detail: json['detail'] as String,
      lastDetectedAt: DateTime.parse(json['lastDetectedAt'] as String).toLocal(),
      citations: citation is Map<String, dynamic> ? [SourceCitation.fromReference(citation)] : const [],
      resolutionNote: json['resolutionNote'] as String?,
      evidence: evidence is Map<String, dynamic> ? evidence : const {},
    );
  }
}

/// A side effect the elder reported (GET /api/medication-safety/side-effects).
class SideEffectReportEntry {
  const SideEffectReportEntry({
    required this.id,
    required this.description,
    required this.isEmergency,
    required this.createdAt,
    this.symptoms = const [],
    this.viaVoice = false,
  });

  final String id;
  final String description;
  final bool isEmergency;
  final DateTime createdAt;
  final List<String> symptoms;
  final bool viaVoice;

  factory SideEffectReportEntry.fromJson(Map<String, dynamic> json) => SideEffectReportEntry(
    id: json['id'] as String,
    description: json['description'] as String,
    isEmergency: json['isEmergency'] as bool? ?? false,
    createdAt: DateTime.parse(json['createdAt'] as String).toLocal(),
    symptoms: ((json['matchedSymptoms'] as List?) ?? const []).cast<String>(),
    viaVoice: json['channel'] == 'VOICE',
  );
}

class CheckCoverage {
  const CheckCoverage({required this.check, required this.status, required this.notes});

  final String check;
  final String status;
  final List<String> notes;

  bool get incomplete => status == 'PARTIAL' || status == 'NOT_PERFORMED';

  String get label => switch (check) {
    'COMPOSITION' => 'Composition recorded',
    'DUPLICATE_INGREDIENTS' => 'Same ingredient in two medicines',
    'PRESCRIPTION_MATCH' => 'Matches the prescription',
    'DOSE_FREQUENCY' => 'Times a day',
    'DAILY_DOSE_LIMIT' => 'Daily maximum',
    'CONFIRMED_DOSES' => 'Doses confirmed as taken',
    'ALLERGIES' => 'Allergies',
    'INTERACTIONS' => 'Interactions',
    'HEALTH_CONDITIONS' => 'Age, kidney and liver',
    'MISSED_DOSES' => 'Missed doses',
    _ => check,
  };

  factory CheckCoverage.fromJson(Map<String, dynamic> json) =>
      CheckCoverage(check: json['check'] as String, status: json['status'] as String, notes: ((json['notes'] as List?) ?? const []).cast<String>());
}

class MedicineTracking {
  const MedicineTracking({
    required this.medicineId,
    required this.name,
    required this.confirmedLast24h,
    required this.takenInWindow,
    required this.missedInWindow,
    required this.skippedInWindow,
    this.unitsLast24h,
    this.doseUnit,
  });

  final String medicineId;
  final String name;
  final int confirmedLast24h;
  final double? unitsLast24h;
  final String? doseUnit;
  final int takenInWindow;
  final int missedInWindow;
  final int skippedInWindow;

  factory MedicineTracking.fromJson(Map<String, dynamic> json) => MedicineTracking(
    medicineId: json['medicineId'] as String,
    name: json['name'] as String,
    confirmedLast24h: json['confirmedLast24h'] as int,
    unitsLast24h: _num(json['unitsLast24h']),
    doseUnit: json['doseUnit'] as String?,
    takenInWindow: json['takenInWindow'] as int,
    missedInWindow: json['missedInWindow'] as int,
    skippedInWindow: json['skippedInWindow'] as int,
  );
}

List<MedicationConcern> _concerns(Object? list) => ((list as List?) ?? const []).map((e) => MedicationConcern.fromJson(e as Map<String, dynamic>)).toList();

class SafetySummary {
  const SafetySummary({
    required this.status,
    required this.caveat,
    required this.openConcerns,
    required this.coverage,
    required this.tracking,
    required this.windowDays,
    this.trackingNote,
    this.lastCheckedAt,
  });

  final SafetyStatus status;
  final String caveat;
  final List<MedicationConcern> openConcerns;
  final List<CheckCoverage> coverage;
  final List<MedicineTracking> tracking;
  final int windowDays;
  final String? trackingNote;
  final DateTime? lastCheckedAt;

  factory SafetySummary.fromJson(Map<String, dynamic> json) {
    final tracking = (json['tracking'] as Map<String, dynamic>?) ?? const {};
    return SafetySummary(
      status: safetyStatusFromString(json['status'] as String?),
      caveat: json['caveat'] as String,
      openConcerns: _concerns(json['openConcerns']),
      coverage: ((json['coverage'] as List?) ?? const []).map((e) => CheckCoverage.fromJson(e as Map<String, dynamic>)).toList(),
      tracking: ((tracking['medicines'] as List?) ?? const []).map((e) => MedicineTracking.fromJson(e as Map<String, dynamic>)).toList(),
      windowDays: (tracking['windowDays'] as int?) ?? 7,
      trackingNote: tracking['note'] as String?,
      lastCheckedAt: json['lastCheckedAt'] == null ? null : DateTime.parse(json['lastCheckedAt'] as String).toLocal(),
    );
  }
}

/// The safety result returned right after a change (adding a medicine, a prescription...).
/// Null when the check couldn't run — the change itself still succeeded.
class SafetyCheckSnapshot {
  const SafetyCheckSnapshot({required this.status, required this.openConcerns});

  final SafetyStatus status;
  final List<MedicationConcern> openConcerns;

  /// Concerns worth interrupting the user for (warnings and urgent ones).
  List<MedicationConcern> get notable => openConcerns.where((c) => c.severity != ConcernSeverity.info).toList();

  static SafetyCheckSnapshot? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    return SafetyCheckSnapshot(status: safetyStatusFromString(json['status'] as String?), openConcerns: _concerns(json['openConcerns']));
  }
}

class TimelineEntry {
  const TimelineEntry({required this.at, required this.kind, required this.title, this.detail, this.severity});

  final DateTime at;
  final String kind;
  final String title;
  final String? detail;
  final ConcernSeverity? severity;

  factory TimelineEntry.fromJson(Map<String, dynamic> json) => TimelineEntry(
    at: DateTime.parse(json['at'] as String).toLocal(),
    kind: json['kind'] as String,
    title: json['title'] as String,
    detail: json['detail'] as String?,
    severity: json['severity'] == null ? null : _severity(json['severity'] as String?),
  );
}

class SymptomAssociation {
  const SymptomAssociation({required this.medicineName, required this.symptom, required this.detail, required this.verification, this.citations = const []});

  final String medicineName;
  final String symptom;
  final String detail;

  /// VERIFIED, UNVERIFIED or NOT_APPLICABLE (timing-only associations).
  final String verification;
  final List<SourceCitation> citations;

  factory SymptomAssociation.fromJson(Map<String, dynamic> json) => SymptomAssociation(
    medicineName: json['medicineName'] as String,
    symptom: json['symptom'] as String,
    detail: json['detail'] as String,
    verification: json['verification'] as String,
    citations: ((json['citations'] as List?) ?? const [])
        .map((c) => SourceCitation.fromReference(c as Map<String, dynamic>))
        .map((c) => SourceCitation(sourceName: c.sourceName, edition: c.edition, page: c.page, section: c.section, verified: json['verification'] == 'VERIFIED'))
        .toList(),
  );
}

class SideEffectResult {
  const SideEffectResult({
    required this.isEmergency,
    required this.message,
    required this.caveat,
    this.emergencyInstructions,
    this.matchedRedFlags = const [],
    this.symptoms = const [],
    this.associations = const [],
  });

  final bool isEmergency;
  final String? emergencyInstructions;
  final List<String> matchedRedFlags;
  final List<String> symptoms;
  final List<SymptomAssociation> associations;
  final String message;
  final String caveat;

  factory SideEffectResult.fromJson(Map<String, dynamic> json) {
    final emergency = json['emergency'] as Map<String, dynamic>?;
    return SideEffectResult(
      isEmergency: json['isEmergency'] as bool,
      emergencyInstructions: emergency?['instructions'] as String?,
      matchedRedFlags: ((emergency?['matched'] as List?) ?? const []).cast<String>(),
      symptoms: ((json['symptoms'] as List?) ?? const []).cast<String>(),
      associations: ((json['associations'] as List?) ?? const []).map((e) => SymptomAssociation.fromJson(e as Map<String, dynamic>)).toList(),
      message: json['message'] as String,
      caveat: json['caveat'] as String,
    );
  }
}

/// UNKNOWN is the honest default: the safety engine never assumes "normal".
enum OrganFunction { unknown, normal, impaired }

OrganFunction organFunctionFromString(String? v) => switch (v) {
  'NORMAL' => OrganFunction.normal,
  'IMPAIRED' => OrganFunction.impaired,
  _ => OrganFunction.unknown,
};

String organFunctionToApi(OrganFunction f) => switch (f) {
  OrganFunction.normal => 'NORMAL',
  OrganFunction.impaired => 'IMPAIRED',
  OrganFunction.unknown => 'UNKNOWN',
};

class Allergy {
  const Allergy({required this.id, required this.substance, this.reaction});
  final String id;
  final String substance;
  final String? reaction;

  factory Allergy.fromJson(Map<String, dynamic> json) => Allergy(id: json['id'] as String, substance: json['substance'] as String, reaction: json['reaction'] as String?);
}

class HealthProfile {
  const HealthProfile({
    required this.kidneyFunction,
    required this.liverFunction,
    required this.noKnownAllergies,
    required this.allergies,
    this.dateOfBirth,
  });

  /// "YYYY-MM-DD" exactly as recorded (a calendar date, not an instant).
  final String? dateOfBirth;
  final OrganFunction kidneyFunction;
  final OrganFunction liverFunction;
  final bool noKnownAllergies;
  final List<Allergy> allergies;

  factory HealthProfile.fromJson(Map<String, dynamic> json) {
    final profile = json['profile'] as Map<String, dynamic>;
    return HealthProfile(
      dateOfBirth: profile['dateOfBirth'] as String?,
      kidneyFunction: organFunctionFromString(profile['kidneyFunction'] as String?),
      liverFunction: organFunctionFromString(profile['liverFunction'] as String?),
      noKnownAllergies: profile['noKnownAllergies'] as bool? ?? false,
      allergies: ((json['allergies'] as List?) ?? const []).map((e) => Allergy.fromJson(e as Map<String, dynamic>)).toList(),
    );
  }
}

class ComparisonRow {
  const ComparisonRow({required this.field, required this.label, this.prescribed, this.recorded, this.matches});

  final String field;
  final String label;
  final String? prescribed;
  final String? recorded;

  /// null = could not be compared (something not recorded). Never shown as a match.
  final bool? matches;

  factory ComparisonRow.fromJson(Map<String, dynamic> json) => ComparisonRow(
    field: json['field'] as String,
    label: json['label'] as String,
    prescribed: json['prescribed'] as String?,
    recorded: json['recorded'] as String?,
    matches: json['matches'] as bool?,
  );
}

class MedicineOverview {
  const MedicineOverview({
    required this.status,
    required this.caveat,
    required this.hasPrescription,
    required this.rows,
    required this.concerns,
    this.prescriberName,
    this.prescribedOn,
    this.tracking,
  });

  final SafetyStatus status;
  final String caveat;
  final bool hasPrescription;
  final String? prescriberName;
  final String? prescribedOn;
  final List<ComparisonRow> rows;
  final List<MedicationConcern> concerns;
  final MedicineTracking? tracking;

  factory MedicineOverview.fromJson(Map<String, dynamic> json) {
    final comparison = json['comparison'] as Map<String, dynamic>;
    return MedicineOverview(
      status: safetyStatusFromString(json['status'] as String?),
      caveat: json['caveat'] as String,
      hasPrescription: comparison['hasPrescription'] as bool,
      prescriberName: comparison['prescriberName'] as String?,
      prescribedOn: comparison['prescribedOn'] as String?,
      rows: (comparison['rows'] as List).map((e) => ComparisonRow.fromJson(e as Map<String, dynamic>)).toList(),
      concerns: _concerns(json['concerns']),
      tracking: json['tracking'] == null ? null : MedicineTracking.fromJson(json['tracking'] as Map<String, dynamic>),
    );
  }
}

class InformationSection {
  const InformationSection({required this.key, required this.title, required this.available, this.text, this.citations = const [], this.note});

  final String key;
  final String title;
  final bool available;
  final String? text;
  final List<SourceCitation> citations;
  final String? note;

  factory InformationSection.fromJson(Map<String, dynamic> json) => InformationSection(
    key: json['key'] as String,
    title: json['title'] as String,
    available: json['available'] as bool,
    text: json['text'] as String?,
    citations: ((json['citations'] as List?) ?? const []).map((e) => SourceCitation.fromInformation(e as Map<String, dynamic>)).toList(),
    note: json['note'] as String?,
  );
}

class MedicineInformation {
  const MedicineInformation({
    required this.matched,
    required this.ambiguous,
    required this.sections,
    required this.confidence,
    required this.conflicts,
    required this.disclaimer,
    this.candidates = const [],
    this.message,
  });

  final bool matched;
  final bool ambiguous;
  final List<String> candidates;
  final List<InformationSection> sections;
  final String confidence;
  final List<String> conflicts;
  final String disclaimer;
  final String? message;

  factory MedicineInformation.fromJson(Map<String, dynamic> json) => MedicineInformation(
    matched: json['matched'] as bool,
    ambiguous: json['ambiguous'] as bool? ?? false,
    candidates: ((json['candidates'] as List?) ?? const []).cast<String>(),
    sections: ((json['sections'] as List?) ?? const []).map((e) => InformationSection.fromJson(e as Map<String, dynamic>)).toList(),
    confidence: json['confidence'] as String? ?? 'low',
    conflicts: ((json['conflicts'] as List?) ?? const []).cast<String>(),
    disclaimer: json['disclaimer'] as String,
    message: json['message'] as String?,
  );
}
