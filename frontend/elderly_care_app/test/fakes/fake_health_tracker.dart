import 'package:dio/dio.dart';
import 'package:elderly_care_app/features/health_tracker/data/health_tracker_repository.dart';
import 'package:elderly_care_app/features/health_tracker/domain/health_tracker_models.dart';

/// In-memory stand-in for `/api/health-tracker`. Readings added, edited or deleted here change
/// what the overview and logs return, like the real server. Nothing is classified.
class FakeHealthTrackerRepository extends HealthTrackerRepository {
  FakeHealthTrackerRepository() : super(Dio());

  String elderName = 'Rose';
  int? elderAge = 72;

  /// False plays a caregiver whose elder has not shared health readings.
  bool shared = true;
  bool demoMode = false;
  bool wearableConnected = false;
  SmartwatchSnapshot? smartwatch;
  Object? overviewError;

  final List<HealthLog> logsStore = [];
  final List<({String? elderId, int days})> overviewCalls = [];
  final List<({HealthEntryDraft draft, String? elderId})> added = [];
  final List<({String id, HealthEntryDraft draft})> updated = [];
  final List<String> deleted = [];
  int _ids = 0;

  /// The id of the signed-in user, recorded as the author of readings they add.
  String authorId = 'e1';
  bool authorIsCaregiver = false;

  HealthLog seed(
    TrackerKind kind,
    DateTime at, {
    double? value,
    double? systolic,
    double? diastolic,
    ReadingSource source = ReadingSource.manual,
    bool editable = true,
    String? note,
  }) {
    final log = HealthLog(
      id: source == ReadingSource.manual ? 'h${++_ids}' : 'device:${++_ids}',
      kind: kind,
      value: value,
      systolic: systolic,
      diastolic: diastolic,
      unit: _unit(kind),
      measuredAt: at,
      source: source,
      sourceName: source == ReadingSource.manual ? 'Entered manually' : 'Omron Connect',
      note: note,
      editable: source == ReadingSource.manual && editable,
    );
    logsStore.add(log);
    return log;
  }

  static String _unit(TrackerKind k) => switch (k) {
    TrackerKind.bloodPressure => 'mmHg',
    TrackerKind.bloodGlucose => 'mg/dL',
    TrackerKind.heartRate => 'bpm',
    TrackerKind.bodyTemperature => '°C',
    TrackerKind.bloodOxygen => '%',
  };

  List<HealthLog> get _sorted => [...logsStore]..sort((a, b) => b.measuredAt.compareTo(a.measuredAt));

  @override
  Future<TrackerOverview> overview({String? elderId, int days = 7}) async {
    overviewCalls.add((elderId: elderId, days: days));
    if (overviewError != null) throw overviewError!;
    final elder = TrackerElder(id: elderId ?? authorId, name: elderName, age: elderAge);
    if (!shared) {
      return TrackerOverview(
        elder: elder,
        canView: false,
        canAdd: false,
        notSharedReason: 'NOT_SHARED',
        days: days,
        demoMode: demoMode,
        wearableConnected: wearableConnected,
      );
    }
    HealthLog? latest(TrackerKind k) => _sorted.where((l) => l.kind == k).firstOrNull;
    Reading? reading(TrackerKind k) {
      final l = latest(k);
      return l == null ? null : Reading(value: l.value!, unit: l.unit, measuredAt: l.measuredAt, source: l.source);
    }

    final bp = latest(TrackerKind.bloodPressure);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final dates = [for (var i = days - 1; i >= 0; i--) today.subtract(Duration(days: i))];
    List<TrendPoint> series(TrackerKind k) => [
      for (final d in dates)
        () {
          final onDay = logsStore.where((l) => l.kind == k && DateTime(l.measuredAt.year, l.measuredAt.month, l.measuredAt.day) == d).toList();
          if (onDay.isEmpty) return TrendPoint(d, null);
          double avg(double? Function(HealthLog) f) => onDay.map(f).whereType<double>().reduce((a, b) => a + b) / onDay.length;
          return k == TrackerKind.bloodPressure ? TrendPoint(d, avg((l) => l.systolic), avg((l) => l.diastolic)) : TrendPoint(d, avg((l) => l.value));
        }(),
    ];

    return TrackerOverview(
      elder: elder,
      canView: true,
      canAdd: true,
      days: days,
      demoMode: demoMode,
      demoLabel: demoMode ? 'DEMO DATA – NOT REAL HEALTH READINGS' : null,
      wearableConnected: wearableConnected,
      vitals: TrackerVitals(
        bloodPressure: bp == null ? null : BloodPressureReading(systolic: bp.systolic!, diastolic: bp.diastolic!, measuredAt: bp.measuredAt, source: bp.source),
        bloodGlucose: reading(TrackerKind.bloodGlucose),
        heartRate: reading(TrackerKind.heartRate),
        bodyTemperature: reading(TrackerKind.bodyTemperature),
        bloodOxygen: reading(TrackerKind.bloodOxygen),
      ),
      trends: TrackerTrends(
        bloodPressure: series(TrackerKind.bloodPressure),
        bloodGlucose: series(TrackerKind.bloodGlucose),
        heartRate: series(TrackerKind.heartRate),
        bodyTemperature: series(TrackerKind.bodyTemperature),
      ),
      smartwatch: smartwatch ?? const SmartwatchSnapshot(),
    );
  }

  @override
  Future<HealthLogPage> logs({String? elderId, int limit = 20, DateTime? before}) async {
    if (!shared) {
      throw DioException(
        requestOptions: RequestOptions(path: '/api/health-tracker/logs'),
        response: Response(requestOptions: RequestOptions(path: ''), statusCode: 403),
      );
    }
    final all = _sorted.where((l) => before == null || l.measuredAt.isBefore(before)).toList();
    return HealthLogPage(all.take(limit).toList(), all.length > limit);
  }

  @override
  Future<HealthLog> add(HealthEntryDraft draft, {String? elderId}) async {
    added.add((draft: draft, elderId: elderId));
    final log = HealthLog(
      id: 'h${++_ids}',
      kind: draft.kind,
      value: draft.value,
      systolic: draft.systolic,
      diastolic: draft.diastolic,
      unit: _unit(draft.kind),
      measuredAt: draft.measuredAt,
      source: ReadingSource.manual,
      note: draft.toJson()['note'] as String?,
      enteredBy: LogAuthor(id: authorId, name: authorIsCaregiver ? 'Alex' : null, isCaregiver: authorIsCaregiver),
      editable: true,
    );
    logsStore.add(log);
    return log;
  }

  @override
  Future<HealthLog> update(String id, HealthEntryDraft draft, {String? elderId}) async {
    updated.add((id: id, draft: draft));
    final i = logsStore.indexWhere((l) => l.id == id);
    final old = logsStore[i];
    final log = HealthLog(
      id: id,
      kind: old.kind,
      value: draft.value ?? old.value,
      systolic: draft.systolic ?? old.systolic,
      diastolic: draft.diastolic ?? old.diastolic,
      unit: old.unit,
      measuredAt: draft.measuredAt,
      source: old.source,
      note: draft.toJson()['note'] as String?,
      enteredBy: old.enteredBy,
      editable: true,
    );
    logsStore[i] = log;
    return log;
  }

  @override
  Future<void> delete(String id, {String? elderId}) async {
    deleted.add(id);
    logsStore.removeWhere((l) => l.id == id);
  }
}
