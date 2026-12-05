import 'package:dio/dio.dart';
import 'package:elderly_care_app/features/auth/domain/app_user.dart';
import 'package:elderly_care_app/features/dashboard/domain/elder_dashboard_row.dart';
import 'package:elderly_care_app/features/medicines/domain/medicine_models.dart';
import 'package:elderly_care_app/features/wearables/application/wearables_providers.dart';
import 'package:elderly_care_app/features/wearables/domain/health_sample_mapping.dart';
import 'package:elderly_care_app/features/wearables/domain/wearable_models.dart';
import 'package:elderly_care_app/features/wearables/presentation/wearables_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../fakes/fake_data_repositories.dart';
import '../helpers/pump_app.dart';

// Backend-shaped fixtures (same JSON the Node API returns), parsed by the app's own fromJson.
Map<String, dynamic> _summaryJson({bool demo = false}) {
  final now = DateTime.now().toUtc();
  String ago(int minutes) => now.subtract(Duration(minutes: minutes)).toIso8601String();
  return {
    'windowDays': 7,
    'latest': {
      'HEART_RATE': {'value': 74, 'unit': 'bpm', 'measuredAt': ago(25), 'startTime': ago(25), 'source': demo ? 'SathiAI Demo Watch (synthetic)' : 'Samsung Health'},
      'BLOOD_OXYGEN': {'value': 97, 'unit': '%', 'measuredAt': ago(90), 'startTime': ago(90), 'source': 'Samsung Health'},
      'STEPS': {'value': 4210, 'unit': 'count', 'measuredAt': ago(5), 'startTime': ago(600), 'source': 'Health Connect'},
    },
    'today': {'date': '2026-12-03', 'steps': 4210, 'distanceMeters': 2600, 'walkingMinutes': 44, 'exerciseMinutes': null, 'activeCalories': 160, 'totalCalories': null, 'floorsClimbed': null},
    'heartRateToday': {
      'min': 61,
      'max': 96,
      'avg': 74.5,
      'readings': 3,
      'series': [
        {'at': ago(300), 'bpm': 61},
        {'at': ago(200), 'bpm': 96},
        {'at': ago(25), 'bpm': 74},
      ],
    },
    'lastSleep': {'start': ago(900), 'end': ago(480), 'totalMinutes': 420, 'stages': {'deep': 70, 'light': 230, 'rem': 95, 'awake': null}, 'source': 'Samsung Health'},
    'daily': [
      for (var i = 6; i >= 0; i--) {'date': '2026-11-${(27 + 6 - i).toString().padLeft(2, '0')}', 'steps': i == 3 ? null : 4000 + i * 100, 'sleepMinutes': 400, 'avgHeartRate': 72},
    ],
    'workouts': [],
    'availableMetrics': ['HEART_RATE', 'BLOOD_OXYGEN', 'STEPS'],
    'missingMetrics': ['BODY_TEMPERATURE', 'BLOOD_GLUCOSE', 'HYDRATION'],
    'demoMode': demo,
    'demoLabel': demo ? 'DEMO DATA – NOT REAL HEALTH READINGS' : null,
    'connections': [
      {'platform': demo ? 'DEMO' : 'HEALTH_CONNECT', 'status': 'CONNECTED', 'grantedMetrics': ['HEART_RATE', 'STEPS'], 'lastSyncAt': ago(3), 'lastSyncStatus': 'SUCCESS', 'sourceNames': ['Samsung Health']},
    ],
    'lastSyncAt': ago(3),
  };
}

WearableStatus _status({bool demo = false, bool connected = true, DateTime? lastSyncAt}) => WearableStatus.fromJson({
  'demoMode': demo,
  'demoLabel': demo ? 'DEMO DATA – NOT REAL HEALTH READINGS' : null,
  'shareWithCaregivers': false,
  'connections': [
    if (connected)
      {'platform': demo ? 'DEMO' : 'HEALTH_CONNECT', 'status': 'CONNECTED', 'grantedMetrics': ['HEART_RATE', 'STEPS'], 'lastSyncAt': lastSyncAt?.toUtc().toIso8601String(), 'lastSyncStatus': 'SUCCESS', 'sourceNames': []},
  ],
  'metrics': [
    {'type': 'HEART_RATE', 'label': 'Heart rate', 'unit': 'bpm', 'category': 'HEART'},
    {'type': 'STEPS', 'label': 'Steps', 'unit': 'count', 'category': 'ACTIVITY'},
    {'type': 'SLEEP_SESSION', 'label': 'Sleep', 'unit': 'min', 'category': 'SLEEP'},
  ],
});

Future<void> _login(WidgetTester tester, String email) async {
  await tester.enterText(find.byType(TextFormField).first, email);
  await tester.enterText(find.byType(TextFormField).last, 'correct-horse-1');
  await tester.tap(find.text('Log In'));
  await tester.pumpAndSettle();
}

Future<void> _scrollTo(WidgetTester tester, Finder f) async {
  await tester.scrollUntilVisible(f, 250, scrollable: find.byType(Scrollable).last);
  await tester.pumpAndSettle();
}

/// Scrolls the wearables screen's own list (other screens stay mounted underneath).
Future<void> _scrollWearables(WidgetTester tester, Finder f) async {
  await tester.scrollUntilVisible(f, 250, scrollable: find.descendant(of: find.byType(WearablesScreen), matching: find.byType(Scrollable)).first);
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

Future<void> _openWearables(WidgetTester tester) async {
  await _scrollTo(tester, find.text('My Health & Wearables'));
  await _tap(tester, find.text('My Health & Wearables'));
}

void main() {
  group('mapping platform samples to backend records', () {
    final t0 = DateTime.utc(2026, 12, 3, 8);
    RawHealthSample s(String type, double? v, String unit, {int minutes = 0, String? uuid = 'u1', String? workout}) =>
        RawHealthSample(type: type, value: v, unit: unit, from: t0, to: t0.add(Duration(minutes: minutes)), uuid: uuid, sourceName: 'Samsung Health', device: 'Galaxy Watch', workoutType: workout);

    test('converts units, keeps the platform id for dedupe, and never guesses', () {
      final out = mapSamplesToRecords(
        [
          s('HEART_RATE', 72, 'BEATS_PER_MINUTE'),
          s('BLOOD_OXYGEN', 0.97, 'PERCENT', uuid: 'u2'), // Apple Health fraction
          s('BODY_TEMPERATURE', 98.6, 'DEGREE_FAHRENHEIT', uuid: 'u3'), // unexpected unit: dropped
          s('BLOOD_GLUCOSE', 110, 'MILLIGRAM_PER_DECILITER', uuid: 'u4'), // not granted: dropped
        ],
        {'HEART_RATE', 'BLOOD_OXYGEN', 'BODY_TEMPERATURE'},
      );
      expect(out.map((r) => (r['metricType'], r['value'], r['unit'])).toList(), [('HEART_RATE', 72.0, 'bpm'), ('BLOOD_OXYGEN', 97.0, '%')]);
      expect(out.first['externalId'], 'u1');
      expect(out.first['sourceDevice'], 'Galaxy Watch');
    });

    test('sleep stages and workouts become durations; steps are daily totals', () {
      final out = mapSamplesToRecords(
        [
          s('SLEEP_DEEP', null, 'MINUTE', minutes: 45, uuid: 'sd'),
          s('WORKOUT', null, 'NO_UNIT', minutes: 32, uuid: 'w', workout: 'WALKING'),
          RawHealthSample(type: 'STEPS_DAILY_TOTAL', value: 5123, unit: 'COUNT', from: t0, to: t0.add(const Duration(hours: 5)), sourceName: 'Health Connect'),
        ],
        {'SLEEP_DEEP', 'WORKOUT', 'EXERCISE_DURATION', 'WALKING_DURATION', 'STEPS'},
      );
      expect(out.map((r) => (r['metricType'], r['value'])).toList(), [
        ('SLEEP_DEEP', 45.0),
        ('WORKOUT', 32.0),
        ('EXERCISE_DURATION', 32.0),
        ('WALKING_DURATION', 32.0),
        ('STEPS', 5123.0),
      ]);
      expect(out[1]['metadata'], {'workoutType': 'WALKING'});
      expect({out[1]['externalId'], out[2]['externalId'], out[3]['externalId']}.length, 3); // distinct dedupe ids
      expect(out.last['aggregate'], true);
    });
  });

  group('sync service', () {
    test('reads incrementally from the last successful sync, with a day of overlap', () async {
      final repo = FakeWearablesRepository();
      final platform = FakeHealthPlatformService()
        ..supported = true
        ..samplesToReturn = [RawHealthSample(type: 'HEART_RATE', value: 70, unit: 'BEATS_PER_MINUTE', from: DateTime.utc(2026, 12, 3), to: DateTime.utc(2026, 12, 3), uuid: 'x')];
      final last = DateTime(2026, 12, 2, 10);
      final now = DateTime(2026, 12, 3, 10);
      final outcome = await WearableSyncService(repo, platform).syncNow(_status(lastSyncAt: last), now: now);
      expect(outcome.failed, isFalse);
      expect(platform.lastReadWindow!.from, last.subtract(const Duration(days: 1)));
      expect(repo.syncCalls.single.records.single['metricType'], 'HEART_RATE');
    });

    test('first sync imports the last 30 days; a failure is reported and nothing is claimed', () async {
      final repo = FakeWearablesRepository()..failSync = true;
      final platform = FakeHealthPlatformService()
        ..supported = true
        ..samplesToReturn = [RawHealthSample(type: 'HEART_RATE', value: 70, unit: 'BEATS_PER_MINUTE', from: DateTime.utc(2026, 12, 3), to: DateTime.utc(2026, 12, 3))];
      final now = DateTime(2026, 12, 3, 10);
      final outcome = await WearableSyncService(repo, platform).syncNow(_status(), now: now);
      expect(platform.lastReadWindow!.from, now.subtract(const Duration(days: 30)));
      expect(outcome.failed, isTrue);
      expect(repo.syncFailures, hasLength(1));
    });

    test('demo mode reloads synthetic data and never touches the platform; web explains it needs the phone app', () async {
      final repo = FakeWearablesRepository();
      final platform = FakeHealthPlatformService();
      final demo = await WearableSyncService(repo, platform).syncNow(_status(demo: true));
      expect(repo.demoReloads, 1);
      expect(demo.message, contains('synthetic'));
      expect(platform.lastReadWindow, isNull);
      final web = await WearableSyncService(repo, platform).syncNow(_status());
      expect(web.failed, isTrue);
      expect(web.message, contains('Android phone or iPhone'));
    });
  });

  group('Elder UI', () {
    testWidgets('nothing connected: Connect Wearable asks for consent first; on web it explains the phone app is needed', (tester) async {
      final h = await pumpApp(tester);
      h.wearables.statusToReturn = _status(connected: false);
      await _login(tester, 'elder@example.com');
      await _scrollTo(tester, find.text('Connect your smartwatch to see your heart rate, steps and sleep here.'));
      await _openWearables(tester);

      expect(find.text('No wearable connected'), findsOneWidget);
      await _tap(tester, find.text('Connect Wearable'));
      final continueButton = find.widgetWithText(FilledButton, 'Continue');
      expect(tester.widget<FilledButton>(continueButton).onPressed, isNull); // consent not given yet
      await _tap(tester, find.text('I agree that Sathi may read the selected health data'));
      await _tap(tester, continueButton);
      expect(find.textContaining('needs the Sathi app on an Android phone'), findsOneWidget);
      expect(h.wearables.connectCalls, isEmpty);
    });

    testWidgets('on a phone, only the metrics actually granted are sent, then it syncs', (tester) async {
      final h = await pumpApp(tester);
      h.healthPlatform
        ..supported = true
        ..grantedToReturn = ['HEART_RATE'];
      h.wearables.statusToReturn = _status(connected: false);
      await _login(tester, 'elder@example.com');
      h.wearables.statusToReturn = _status(connected: false);
      await _openWearables(tester);
      await _tap(tester, find.text('Connect Wearable'));
      await _tap(tester, find.text('Share with my family caregivers').last);
      await _tap(tester, find.text('I agree that Sathi may read the selected health data'));
      await _tap(tester, find.widgetWithText(FilledButton, 'Continue'));

      expect(h.healthPlatform.permissionRequests.single, containsAll(['HEART_RATE', 'STEPS', 'SLEEP_SESSION']));
      expect(h.wearables.connectCalls.single.platform, 'HEALTH_CONNECT');
      expect(h.wearables.connectCalls.single.metrics, ['HEART_RATE']);
      expect(h.wearables.sharingCalls, [true]);
    });

    testWidgets('shows readings with their measurement time, sync time separately, and missing metrics as not available', (tester) async {
      final h = await pumpApp(tester);
      h.wearables
        ..statusToReturn = _status()
        ..summaryToReturn = HealthSummary.fromJson(_summaryJson());
      await _login(tester, 'elder@example.com');
      await _scrollTo(tester, find.textContaining('Heart rate: 74 bpm'));
      expect(find.textContaining('Steps today: 4,210'), findsOneWidget);
      await _openWearables(tester);

      expect(find.textContaining('Last successful sync:'), findsOneWidget);
      expect(find.textContaining('Measured today'), findsWidgets);
      expect(find.text('74 bpm'), findsWidgets);
      await _scrollWearables(tester, find.text('Last night: 7h 0m'));
      expect(find.text('Awake: not reported'), findsOneWidget);
      await _scrollWearables(tester, find.text('Body temperature'));
      expect(find.text(notAvailableText), findsWidgets);
      expect(find.text('0'), findsNothing);
      await _scrollWearables(tester, find.text('Not available from connected device (3)'));
      expect(find.textContaining('does not interpret them or make a diagnosis'), findsOneWidget);
    });

    testWidgets('demo mode is clearly labelled everywhere and Sync Now reloads demo data', (tester) async {
      final h = await pumpApp(tester);
      h.wearables
        ..statusToReturn = _status(demo: true)
        ..summaryToReturn = HealthSummary.fromJson(_summaryJson(demo: true));
      await _login(tester, 'elder@example.com');
      await _scrollTo(tester, find.text('DEMO DATA – NOT REAL HEALTH READINGS'));
      await _openWearables(tester);
      expect(find.text('DEMO DATA – NOT REAL HEALTH READINGS'), findsWidgets);
      await _tap(tester, find.text('Sync Now'));
      expect(h.wearables.demoReloads, 1);
      expect(find.text('Reset demo data'), findsOneWidget);
    });

    testWidgets('offline: says so and shows no older readings', (tester) async {
      final h = await pumpApp(tester);
      h.wearables
        ..statusToReturn = _status()
        ..summaryError = DioException(requestOptions: RequestOptions(path: '/x'), type: DioExceptionType.connectionError);
      await _login(tester, 'elder@example.com');
      await _openWearables(tester);
      expect(find.textContaining("You're offline, so health data can't be loaded right now"), findsWidgets);
      expect(find.text('74 bpm'), findsNothing);
    });

    testWidgets('a metric opens its history with measurement times and sources', (tester) async {
      final h = await pumpApp(tester);
      h.wearables
        ..statusToReturn = _status()
        ..summaryToReturn = HealthSummary.fromJson(_summaryJson())
        ..historyToReturn = MetricHistory.fromJson({
          'metric': 'HEART_RATE',
          'label': 'Heart rate',
          'unit': 'bpm',
          'demoMode': false,
          'records': [
            {'value': 74, 'unit': 'bpm', 'startTime': '2026-12-03T08:30:00.000Z', 'endTime': '2026-12-03T08:30:00.000Z', 'source': 'Samsung Health', 'device': 'Galaxy Watch'},
          ],
        });
      await _login(tester, 'elder@example.com');
      await _openWearables(tester);
      await _tap(tester, find.text('Heart rate (latest)'));
      expect(find.text('74 bpm'), findsOneWidget);
      expect(find.textContaining('Samsung Health · Galaxy Watch'), findsOneWidget);
    });
  });

  group('Caregiver UI', () {
    const caregiver = AppUser(id: 'cg1', email: 'caregiver@example.com', role: AppRole.caregiver, preferredLanguage: 'en', fullName: 'Alex');
    ElderDashboardRow row(String id, String name) => ElderDashboardRow(
      elderId: id,
      elderName: name,
      elderEmail: '$id@example.com',
      adherence: const AdherenceSummary(from: '2026-11-01', to: '2026-11-30', scheduled: 0, reminded: 0, taken: 0, skipped: 0, missed: 0, totalDue: 0),
      activity: const ElderActivitySummary(daysInRange: 7, activeDays: 3, medicineInteractionDays: 3, gameSessionDays: 1),
      activeEmergency: false,
    );

    testWidgets("dashboard shows the selected elder's wearable summary and a read-only detail view", (tester) async {
      final h = await pumpApp(tester);
      h.auth.userToReturn = caregiver;
      h.dashboard.dashboardToReturn = [row('e1', 'Grandma Rose'), row('e2', 'Grandpa Joe')];
      h.wearables
        ..statusToReturn = _status()
        ..summaryToReturn = HealthSummary.fromJson(_summaryJson());
      await _login(tester, 'caregiver@example.com');

      await _scrollTo(tester, find.text('Wearable Health'));
      expect(h.wearables.summaryElderIds, contains('e1'));
      await _tap(tester, find.text('Details'));
      expect(find.text('Wearable Health · Grandma Rose'), findsOneWidget);
      expect(find.textContaining('Read-only: shared by the elder'), findsOneWidget);
      expect(find.text('Sync Now'), findsNothing);
      expect(find.text('Connect Wearable'), findsNothing);
      await _tap(tester, find.widgetWithText(ChoiceChip, 'Grandpa Joe'));
      expect(find.text('Wearable Health · Grandpa Joe'), findsOneWidget);
      expect(h.wearables.summaryElderIds.last, 'e2');
    });

    testWidgets('when the elder has not shared, the refusal is shown and no data appears', (tester) async {
      final h = await pumpApp(tester);
      h.auth.userToReturn = caregiver;
      h.dashboard.dashboardToReturn = [row('e1', 'Grandma Rose')];
      h.wearables.summaryError = DioException(
        requestOptions: RequestOptions(path: '/api/wearables/summary'),
        response: Response(
          requestOptions: RequestOptions(path: '/api/wearables/summary'),
          statusCode: 403,
          data: {'success': false, 'error': {'code': 'FORBIDDEN', 'message': 'This elder has not shared their wearable health data with caregivers.'}},
        ),
      );
      await _login(tester, 'caregiver@example.com');
      await _scrollTo(tester, find.text('This elder has not shared their wearable health data with caregivers.'));
      expect(find.textContaining('Heart rate:'), findsNothing);
    });
  });
}
