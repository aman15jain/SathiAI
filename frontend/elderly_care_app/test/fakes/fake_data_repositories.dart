import 'dart:async';

import 'package:dio/dio.dart';
import 'package:elderly_care_app/features/activity/data/activity_repository.dart';
import 'package:elderly_care_app/features/activity/domain/daily_activity.dart';
import 'package:elderly_care_app/features/ai/data/ai_repository.dart';
import 'package:elderly_care_app/features/care_providers/data/care_providers_repository.dart';
import 'package:elderly_care_app/features/care_providers/domain/care_provider.dart';
import 'package:elderly_care_app/core/services/phone_service.dart';
import 'package:elderly_care_app/features/dashboard/data/dashboard_repository.dart';
import 'package:elderly_care_app/features/dashboard/domain/elder_dashboard_row.dart';
import 'package:elderly_care_app/features/emergency/data/emergency_repository.dart';
import 'package:elderly_care_app/features/emergency/domain/emergency_contact.dart';
import 'package:elderly_care_app/features/emergency/domain/emergency_event.dart';
import 'package:elderly_care_app/features/family/data/family_repository.dart';
import 'package:elderly_care_app/features/family/domain/family_link.dart';
import 'package:elderly_care_app/features/games/data/games_repository.dart';
import 'package:elderly_care_app/features/games/domain/game_models.dart';
import 'package:elderly_care_app/features/medicines/data/medicines_repository.dart';
import 'package:elderly_care_app/features/medication_safety/data/medication_safety_repository.dart';
import 'package:elderly_care_app/features/medication_safety/domain/medication_safety_models.dart';
import 'package:elderly_care_app/features/wearables/data/health_platform_service.dart';
import 'package:elderly_care_app/features/wearables/data/wearables_repository.dart';
import 'package:elderly_care_app/features/wearables/domain/health_sample_mapping.dart';
import 'package:elderly_care_app/features/wearables/domain/wearable_models.dart';
import 'package:elderly_care_app/features/medicines/domain/medicine_models.dart';
import 'package:elderly_care_app/features/notifications/data/notifications_repository.dart';
import 'package:elderly_care_app/features/notifications/domain/app_notification.dart';

/// Empty by default — enough for screens that only need "nothing due / nothing linked
/// yet" without a real backend.
class FakeMedicinesRepository extends MedicinesRepository {
  FakeMedicinesRepository() : super(Dio());

  List<Medicine> medicinesToReturn = const [];
  List<MedicineDose> dosesToReturn = const [];
  bool throwNetworkErrorOnFetch = false;

  /// The elderId of the most recent caregiver-scoped dose request (null for elder calls).
  String? lastDosesElderId;

  DioException _networkError() => DioException(
    requestOptions: RequestOptions(path: '/api/doses'),
    type: DioExceptionType.connectionError,
  );

  @override
  Future<List<Medicine>> listMedicines({String? elderId}) async {
    if (throwNetworkErrorOnFetch) throw _networkError();
    return medicinesToReturn;
  }

  /// Returned for ranged requests (from/to set) — e.g. Home's "tomorrow" lookup. Defaults to [dosesToReturn].
  List<MedicineDose>? upcomingDosesToReturn;

  @override
  Future<List<MedicineDose>> listDoses({DateTime? from, DateTime? to, String? elderId}) async {
    lastDosesElderId = elderId;
    if (throwNetworkErrorOnFetch) throw _networkError();
    if (from != null && upcomingDosesToReturn != null) return upcomingDosesToReturn!;
    return dosesToReturn;
  }

  /// Every createSchedule request, as the app sent it.
  final List<({String medicineId, List<String> timesOfDay, List<int> daysOfWeek, DateTime startDate})> createdSchedules = [];

  /// Simulates the server generating doses for a new schedule; whatever it returns is added to
  /// [dosesToReturn]. Defaults to none.
  List<MedicineDose> Function(Medicine medicine, List<String> timesOfDay) generateDoses = (_, _) => const [];

  @override
  Future<Medicine> createMedicine({required String name, required String dosage, String? instructions}) async {
    final medicine = Medicine(id: 'm${medicinesToReturn.length + 1}', name: name, dosage: dosage, instructions: instructions, isActive: true);
    medicinesToReturn = [...medicinesToReturn, medicine];
    return medicine;
  }

  /// Every addMedicine request's strip details, as the app sent them.
  final List<({String name, List<MedicineIngredient> ingredients, double? unitsPerDose, String? doseUnit})> addedDetails = [];

  /// The safety result the fake "server" returns after adding a medicine (none by default).
  SafetyCheckSnapshot? safetyAfterAdd;

  @override
  Future<({Medicine medicine, SafetyCheckSnapshot? safety})> addMedicine({
    required String name,
    required String dosage,
    String? instructions,
    String? genericName,
    String? doseUnit,
    double? unitsPerDose,
    List<MedicineIngredient> ingredients = const [],
  }) async {
    addedDetails.add((name: name, ingredients: ingredients, unitsPerDose: unitsPerDose, doseUnit: doseUnit));
    final medicine = await createMedicine(name: name, dosage: dosage, instructions: instructions);
    return (medicine: medicine, safety: safetyAfterAdd);
  }

  MedicinePrescription? lastPrescription;

  @override
  Future<SafetyCheckSnapshot?> updatePrescription(String medicineId, MedicinePrescription prescription) async {
    lastPrescription = prescription;
    return null;
  }

  @override
  Future<MedicineSchedule> createSchedule({
    required String medicineId,
    required List<String> timesOfDay,
    List<int> daysOfWeek = const [],
    required DateTime startDate,
  }) async {
    createdSchedules.add((medicineId: medicineId, timesOfDay: timesOfDay, daysOfWeek: daysOfWeek, startDate: startDate));
    final medicine = medicinesToReturn.firstWhere((m) => m.id == medicineId);
    dosesToReturn = [...dosesToReturn, ...generateDoses(medicine, timesOfDay)];
    return MedicineSchedule(
      id: 's${createdSchedules.length}',
      medicineId: medicineId,
      timesOfDay: timesOfDay,
      daysOfWeek: daysOfWeek,
      startDate: startDate,
      isActive: true,
    );
  }

  /// Dose ids marked taken, in order.
  final List<String> takenDoseIds = [];

  @override
  Future<void> markTaken(String doseId) async => takenDoseIds.add(doseId);

  /// Dose ids marked skipped, in order.
  final List<String> skippedDoseIds = [];

  @override
  Future<void> markSkipped(String doseId) async => skippedDoseIds.add(doseId);

  AdherenceSummary adherenceToReturn = const AdherenceSummary(from: '2026-01-01', to: '2026-01-30', scheduled: 0, reminded: 0, taken: 0, skipped: 0, missed: 0, totalDue: 0);

  /// elderId of the most recent caregiver-scoped medicines/adherence request.
  String? lastScopedElderId;

  @override
  Future<AdherenceSummary> adherenceSummary({DateTime? from, DateTime? to, String? elderId}) async {
    lastScopedElderId = elderId ?? lastScopedElderId;
    return adherenceToReturn;
  }

  @override
  Future<List<MedicineSchedule>> listSchedules({String? medicineId, String? elderId}) async => const [];
}

class FakeFamilyRepository extends FamilyRepository {
  FakeFamilyRepository() : super(Dio());

  List<FamilyLink> linksToReturn = [];

  @override
  Future<List<FamilyLink>> listLinks() async => linksToReturn;
}

class FakeGamesRepository extends GamesRepository {
  FakeGamesRepository() : super(Dio());

  List<CognitiveGame> gamesToReturn = const [
    CognitiveGame(id: 'g1', type: GameType.memoryMatch, name: 'Memory Match', description: 'Find the pairs', suggestedDifficulty: 1),
    CognitiveGame(id: 'g2', type: GameType.patternRecognition, name: 'Pattern Recognition', description: 'What comes next', suggestedDifficulty: 1),
    CognitiveGame(id: 'g3', type: GameType.attentionExercise, name: 'Attention Exercise', description: 'Find the odd one', suggestedDifficulty: 1),
    CognitiveGame(id: 'g4', type: GameType.sequenceRecall, name: 'Sequence Recall', description: 'Repeat it back', suggestedDifficulty: 1),
  ];
  GameSessionResult? lastRecorded;

  @override
  Future<List<CognitiveGame>> listGames() async => gamesToReturn;

  @override
  Future<void> recordSession(String gameId, GameSessionResult result) async {
    lastRecorded = result;
  }
}

class FakeActivityRepository extends ActivityRepository {
  FakeActivityRepository() : super(Dio());

  List<DailyActivity> daysToReturn = const [];
  int appOpenedCallCount = 0;
  bool get appOpenedCalled => appOpenedCallCount > 0;
  bool throwNetworkErrorOnAppOpened = false;

  @override
  Future<List<DailyActivity>> weeklySummary() async => daysToReturn;

  @override
  Future<void> recordAppOpened() async {
    if (throwNetworkErrorOnAppOpened) {
      throw DioException(
        requestOptions: RequestOptions(path: '/api/activity/app-opened'),
        type: DioExceptionType.connectionError,
      );
    }
    appOpenedCallCount++;
  }
}

class FakeEmergencyRepository extends EmergencyRepository {
  FakeEmergencyRepository() : super(Dio());

  List<EmergencyContact> contactsToReturn = const [
    EmergencyContact(id: 'c1', name: 'Daughter Jane', phone: '555-123-4567', relationship: 'Daughter', priority: 1),
  ];
  List<EmergencyEvent> eventsToReturn = const [];
  ({double? latitude, double? longitude})? lastSosLocation;

  @override
  Future<List<EmergencyContact>> listContacts() async => contactsToReturn;

  @override
  Future<void> deleteContact(String id) async {
    contactsToReturn = contactsToReturn.where((c) => c.id != id).toList();
  }

  @override
  Future<EmergencyContact> createContact({required String name, required String phone, String? relationship}) async {
    final contact = EmergencyContact(
      id: 'new-${contactsToReturn.length + 1}',
      name: name,
      phone: phone,
      relationship: relationship,
      priority: contactsToReturn.length + 1,
    );
    contactsToReturn = [...contactsToReturn, contact];
    return contact;
  }

  @override
  Future<SosResult> triggerSOS({double? latitude, double? longitude}) async {
    lastSosLocation = (latitude: latitude, longitude: longitude);
    final event = EmergencyEvent(
      id: 'e1',
      elderId: 'elder1',
      status: EmergencyEventStatus.active,
      triggeredAt: DateTime.now(),
      latitude: latitude,
      longitude: longitude,
    );
    eventsToReturn = [event];
    return SosResult(event: event, contacts: contactsToReturn);
  }

  @override
  Future<List<EmergencyEvent>> listEvents({String? elderId}) async => eventsToReturn;

  @override
  Future<void> resolve(String eventId) async {
    eventsToReturn = eventsToReturn.map((e) {
      if (e.id != eventId) return e;
      return EmergencyEvent(
        id: e.id,
        elderId: e.elderId,
        status: EmergencyEventStatus.resolved,
        triggeredAt: e.triggeredAt,
        latitude: e.latitude,
        longitude: e.longitude,
      );
    }).toList();
  }
}

class FakeDashboardRepository extends DashboardRepository {
  FakeDashboardRepository() : super(Dio());

  List<ElderDashboardRow> dashboardToReturn = const [];
  List<DailyAdherencePoint> trendToReturn = const [];
  Object? errorToThrow;

  @override
  Future<List<ElderDashboardRow>> getDashboard() async {
    if (errorToThrow != null) throw errorToThrow!;
    return dashboardToReturn;
  }

  @override
  Future<List<DailyAdherencePoint>> getAdherenceTrend(String elderId) async => trendToReturn;
}

class FakeNotificationsRepository extends NotificationsRepository {
  FakeNotificationsRepository() : super(Dio());

  List<AppNotification> notificationsToReturn = const [];
  String? lastMarkedReadId;

  @override
  Future<List<AppNotification>> list({bool unreadOnly = false}) async => notificationsToReturn;

  @override
  Future<void> markRead(String id) async {
    lastMarkedReadId = id;
    notificationsToReturn = notificationsToReturn
        .map((n) => n.id == id ? AppNotification(id: n.id, type: n.type, title: n.title, body: n.body, createdAt: n.createdAt, readAt: DateTime.now()) : n)
        .toList();
  }
}

class FakeAiRepository extends AiRepository {
  FakeAiRepository() : super(Dio());

  MedicineAnswer medicineAnswerToReturn = const MedicineAnswer(response: 'No answer configured.');
  final List<String> askedQuestions = [];
  String? lastAskElderId;

  @override
  Future<MedicineAnswer> askMedicineQuestion(String query, {String? elderId, String? medicineName}) async {
    askedQuestions.add(query);
    lastAskElderId = elderId;
    return medicineAnswerToReturn;
  }

  CaregiverInsight insightToReturn = const CaregiverInsight(response: 'Medicines were taken on time this week.', sources: []);
  Object? errorToThrow;
  final requestedElderIds = <String>[];

  @override
  Future<CaregiverInsight> getCaregiverInsight(String elderId) async {
    requestedElderIds.add(elderId);
    if (errorToThrow != null) throw errorToThrow!;
    return insightToReturn;
  }
}

/// Medication safety backend stand-in. Defaults describe an elder with nothing recorded yet.
class FakeMedicationSafetyRepository extends MedicationSafetyRepository {
  FakeMedicationSafetyRepository() : super(Dio());

  SafetySummary summaryToReturn = const SafetySummary(
    status: SafetyStatus.incomplete,
    caveat: 'Sathi cannot confirm that a medicine is safe.',
    openConcerns: [],
    coverage: [],
    tracking: [],
    windowDays: 7,
  );
  List<TimelineEntry> timelineToReturn = const [];
  List<SideEffectReportEntry> reportsToReturn = const [];

  /// Thrown by summary() when set (e.g. a 403 for an unlinked elder, or a network error).
  Object? summaryError;
  final List<String?> summaryElderIds = [];

  /// When set, summary() stays loading until the test completes it.
  Completer<SafetySummary>? pendingSummary;

  @override
  Future<List<SideEffectReportEntry>> sideEffectReports({String? elderId}) async => reportsToReturn;
  SideEffectResult? sideEffectResultToReturn;
  String? lastSideEffectDescription;
  final List<String> acknowledged = [];
  final List<({String id, String? note})> resolved = [];
  MedicineOverview? overviewToReturn;
  MedicineInformation? informationToReturn;
  bool informationUnavailable = false;
  String? lastSummaryElderId;
  HealthProfile profileToReturn = const HealthProfile(kidneyFunction: OrganFunction.unknown, liverFunction: OrganFunction.unknown, noKnownAllergies: false, allergies: []);

  @override
  Future<SafetySummary> summary({String? elderId}) async {
    lastSummaryElderId = elderId;
    summaryElderIds.add(elderId);
    if (summaryError != null) throw summaryError!;
    if (pendingSummary != null) return pendingSummary!.future;
    return summaryToReturn;
  }

  @override
  Future<List<TimelineEntry>> timeline({String? elderId}) async => timelineToReturn;

  @override
  Future<SafetyCheckSnapshot?> runCheck({String? elderId}) async => null;

  @override
  Future<void> acknowledge(String concernId) async => acknowledged.add(concernId);

  @override
  Future<void> resolve(String concernId, {String? note}) async => resolved.add((id: concernId, note: note));

  @override
  Future<SideEffectResult> reportSideEffect(String description) async {
    lastSideEffectDescription = description;
    return sideEffectResultToReturn!;
  }

  @override
  Future<MedicineOverview> medicineOverview(String medicineId, {String? elderId}) async => overviewToReturn!;

  @override
  Future<MedicineInformation> medicineInformation(String medicineId, {String? elderId}) async {
    if (informationUnavailable) {
      throw DioException(requestOptions: RequestOptions(path: '/info'), response: Response(requestOptions: RequestOptions(path: '/info'), statusCode: 503));
    }
    return informationToReturn!;
  }

  @override
  Future<HealthProfile> healthProfile({String? elderId}) async => profileToReturn;
}

/// Wearable backend stand-in. Defaults: nothing connected, no data.
class FakeWearablesRepository extends WearablesRepository {
  FakeWearablesRepository() : super(Dio());

  WearableStatus statusToReturn = const WearableStatus(demoMode: false, connections: [], shareWithCaregivers: false, metrics: []);
  HealthSummary? summaryToReturn;
  MetricHistory? historyToReturn;
  Object? summaryError;
  final List<String?> summaryElderIds = [];
  final List<({String platform, List<Map<String, dynamic>> records})> syncCalls = [];
  final List<String> syncFailures = [];
  final List<({String platform, List<String> metrics})> connectCalls = [];
  final List<bool> sharingCalls = [];
  int demoConnects = 0;
  int demoReloads = 0;
  bool failSync = false;

  @override
  Future<WearableStatus> status({String? elderId}) async => statusToReturn;

  @override
  Future<HealthSummary> summary({String? elderId, int days = 7}) async {
    summaryElderIds.add(elderId);
    if (summaryError != null) throw summaryError!;
    return summaryToReturn ?? HealthSummary.fromJson(<String, dynamic>{'windowDays': days, 'latest': <String, dynamic>{}, 'today': <String, dynamic>{}, 'daily': [], 'workouts': [], 'availableMetrics': [], 'missingMetrics': [], 'demoMode': false, 'connections': []});
  }

  @override
  Future<MetricHistory> history(String metric, {String? elderId, int days = 7}) async =>
      historyToReturn ?? MetricHistory(metric: metric, label: metric, unit: '', records: const [], demoMode: false);

  @override
  Future<void> setSharing(bool share) async => sharingCalls.add(share);

  @override
  Future<void> connect(String platform, List<String> grantedMetrics) async => connectCalls.add((platform: platform, metrics: grantedMetrics));

  @override
  Future<void> disconnect(String platform) async {}

  @override
  Future<({int inserted, int updated, int duplicates, int rejected})> sync(String platform, List<Map<String, dynamic>> records) async {
    if (failSync) throw DioException(requestOptions: RequestOptions(path: '/api/wearables/sync'), type: DioExceptionType.connectionError);
    syncCalls.add((platform: platform, records: records));
    return (inserted: records.length, updated: 0, duplicates: 0, rejected: 0);
  }

  @override
  Future<void> reportSyncFailure(String platform, String error) async => syncFailures.add(error);

  @override
  Future<void> demoConnect() async => demoConnects++;

  @override
  Future<void> demoReload({bool reset = false}) async => demoReloads++;
}

/// Platform health store stand-in (no Health Connect / HealthKit in tests).
class FakeHealthPlatformService extends HealthPlatformService {
  bool supported = false;
  HealthPlatformAvailability availabilityToReturn = HealthPlatformAvailability.available;
  List<String>? grantedToReturn;
  List<RawHealthSample> samplesToReturn = const [];
  final List<List<String>> permissionRequests = [];
  ({DateTime from, DateTime to})? lastReadWindow;

  @override
  bool get isSupported => supported;

  @override
  String get platformId => 'HEALTH_CONNECT';

  @override
  String get platformLabel => 'Health Connect';

  @override
  Future<HealthPlatformAvailability> availability() async => supported ? availabilityToReturn : HealthPlatformAvailability.unavailable;

  @override
  Future<List<String>> requestPermissions(List<String> metrics) async {
    permissionRequests.add(metrics);
    return grantedToReturn ?? metrics;
  }

  @override
  Future<List<RawHealthSample>> read(Set<String> granted, DateTime from, DateTime to) async {
    lastReadWindow = (from: from, to: to);
    return samplesToReturn;
  }

  @override
  Future<void> revokePermissions() async {}
}

/// Find Care: in-memory care providers keyed by elder ('me' = the signed-in elder's own list).
class FakeCareProvidersRepository extends CareProvidersRepository {
  FakeCareProvidersRepository() : super(Dio());

  final Map<String, List<CareProvider>> byElder = {};
  Object? errorToThrow;
  int _next = 1;

  /// The elder's own list (no elderId) reads this key.
  static const self = 'me';

  @override
  Future<List<CareProvider>> list({String? elderId}) async {
    if (errorToThrow != null) throw errorToThrow!;
    return List.of(byElder[elderId ?? self] ?? const []);
  }

  CareProvider _build(String id, String elderId, CareProviderInput input, {String? addedByName}) {
    String? opt(String v) => v.trim().isEmpty ? null : v.trim();
    return CareProvider(
      id: id,
      elderId: elderId,
      serviceType: input.serviceType,
      name: input.name.trim(),
      phone: input.phone.trim(),
      organization: opt(input.organization),
      visitSchedule: opt(input.visitSchedule),
      notes: opt(input.notes),
      addedByName: addedByName,
    );
  }

  @override
  Future<CareProvider> create(String elderId, CareProviderInput input) async {
    if (errorToThrow != null) throw errorToThrow!;
    final p = _build('cp${_next++}', elderId, input, addedByName: 'Alex');
    byElder.putIfAbsent(elderId, () => []).add(p);
    return p;
  }

  @override
  Future<CareProvider> update(String id, CareProviderInput input) async {
    if (errorToThrow != null) throw errorToThrow!;
    for (final list in byElder.values) {
      final i = list.indexWhere((p) => p.id == id);
      if (i >= 0) return list[i] = _build(id, list[i].elderId, input, addedByName: list[i].addedByName);
    }
    throw StateError('not found');
  }

  @override
  Future<void> delete(String id) async {
    if (errorToThrow != null) throw errorToThrow!;
    for (final list in byElder.values) {
      list.removeWhere((p) => p.id == id);
    }
  }
}

/// Records dialer / WhatsApp launches instead of opening anything.
class FakePhoneService extends PhoneService {
  FakePhoneService();

  final List<String> calls = [];
  final List<String> whatsApps = [];

  @override
  Future<bool> call(String phoneNumber) async {
    calls.add(phoneNumber);
    return true;
  }

  @override
  Future<bool> openWhatsApp(String internationalDigits) async {
    whatsApps.add(internationalDigits);
    return true;
  }
}
