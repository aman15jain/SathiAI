import 'dart:async';

import 'package:dio/dio.dart';
import 'package:elderly_care_app/features/auth/domain/app_user.dart';
import 'package:elderly_care_app/features/care_providers/domain/care_provider.dart';
import 'package:elderly_care_app/features/emergency/domain/emergency_event.dart';
import 'package:elderly_care_app/features/family/domain/family_link.dart';
import 'package:elderly_care_app/features/medicines/domain/medicine_models.dart';
import 'package:elderly_care_app/features/notifications/domain/app_notification.dart';
import 'package:elderly_care_app/features/profile/data/profile_photo_picker.dart';
import 'package:elderly_care_app/features/profile/presentation/profile_screen.dart';
import 'package:elderly_care_app/features/profile/presentation/profile_widgets.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/pump_app.dart';

final _elder = AppUser(
  id: 'e1',
  email: 'rose@example.com',
  role: AppRole.elder,
  preferredLanguage: 'en',
  fullName: 'Rose',
  phone: '+91 98765 43210',
  memberSince: DateTime(2026, 3, 14),
);

const _caregiver = AppUser(id: 'cg1', email: 'alex@example.com', role: AppRole.caregiver, preferredLanguage: 'en', fullName: 'Alex', notifyOnMissedDose: true);

FamilyLink _link(String id, FamilyLinkStatus status, {String elderName = 'Grandma Rose'}) => FamilyLink(
  id: id,
  elderId: 'elder-$id',
  caregiverId: 'cg1',
  invitedBy: 'cg1',
  status: status,
  elderEmail: 'elder-$id@example.com',
  caregiverEmail: 'alex@example.com',
  elderName: elderName,
  caregiverName: 'Alex',
);

Future<void> _openProfile(WidgetTester tester) async {
  await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Profile')));
  await tester.pumpAndSettle();
}

/// Pull to refresh, so the profile reloads everything from the (fake) backend.
Future<void> _pullToRefresh(WidgetTester tester) async {
  final refresh = tester.state<RefreshIndicatorState>(find.descendant(of: find.byType(ProfileScreen), matching: find.byType(RefreshIndicator)));
  unawaited(refresh.show());
  await tester.pumpAndSettle();
}

void _expectStat(String label, String value) {
  final tile = find.ancestor(of: find.text(label), matching: find.byType(ProfileStatTile));
  expect(tile, findsOneWidget, reason: 'stat "$label"');
  expect(
    find.descendant(of: tile, matching: find.text(value)),
    findsOneWidget,
    reason: 'stat "$label" = $value',
  );
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('elder profile shows the real account, statistics and care team — no bookings, ratings or payments', (tester) async {
    final harness = await pumpApp(tester, restoredSession: _elder);
    harness.medicines.medicinesToReturn = const [
      Medicine(id: 'm1', name: 'Metformin', dosage: '500 mg', isActive: true),
      Medicine(id: 'm2', name: 'Amlodipine', dosage: '5 mg', isActive: true),
      Medicine(id: 'm3', name: 'Old', dosage: '1 mg', isActive: false),
    ];
    final now = DateTime.now();
    harness.medicines.dosesToReturn = [
      MedicineDose(id: 'd1', medicineId: 'm1', scheduledFor: now, status: DoseStatus.taken, respondedAt: now),
      MedicineDose(id: 'd2', medicineId: 'm2', scheduledFor: now.add(const Duration(hours: 3)), status: DoseStatus.scheduled),
    ];
    harness.medicines.adherenceToReturn = const AdherenceSummary(
      from: '2026-11-07',
      to: '2026-12-06',
      scheduled: 0,
      reminded: 0,
      taken: 17,
      skipped: 1,
      missed: 2,
      totalDue: 20,
      takenRate: 85,
    );
    harness.family.linksToReturn = [_link('a', FamilyLinkStatus.accepted), _link('b', FamilyLinkStatus.pending)];
    harness.careProviders.byElder['me'] = const [
      CareProvider(id: 'p1', elderId: 'e1', serviceType: 'NURSING', name: 'Nurse Priya', phone: '+919876543210', visitSchedule: 'Mon, Wed at 10 am'),
    ];

    await _openProfile(tester);
    await _pullToRefresh(tester);

    expect(find.text('My Profile'), findsOneWidget);
    expect(find.text('Rose'), findsOneWidget);
    expect(find.text('rose@example.com'), findsOneWidget);
    expect(find.text('+91 98765 43210'), findsOneWidget);
    expect(find.text('Elder account'), findsOneWidget);
    expect(find.textContaining('Member since Mar 2026'), findsOneWidget);

    _expectStat('Active medicines', '2');
    _expectStat('Taken today', '1/2');
    _expectStat('Taken (30 days)', '85%');
    _expectStat('Family caregivers', '1');

    expect(find.text('My care team'), findsOneWidget);
    expect(find.text('Nurse Priya'), findsOneWidget);
    expect(find.text('Visits: Mon, Wed at 10 am'), findsOneWidget);

    for (final fake in ['Booking', 'Rating', 'Payment', 'Verified']) {
      expect(find.textContaining(fake), findsNothing, reason: 'SathiAI has no $fake feature');
    }

    // Elder preferences reach the real health/medicine screens.
    expect(find.text('Health profile'), findsOneWidget);
    expect(find.text('Medicine safety'), findsOneWidget);

    // Help offers the app's own channels, including SOS for an elder.
    await _tapVisible(tester, find.text('Get help'));
    expect(find.text('Talk to Sathi'), findsOneWidget);
    expect(find.text('Message your family'), findsOneWidget);
    expect(find.text('Emergency'), findsOneWidget);
    await tester.tap(find.text('Talk to Sathi'));
    await tester.pumpAndSettle();
    expect(find.text('Tap the wave to speak'), findsOneWidget);
  });

  testWidgets('an elder can add, then remove, a profile photo', (tester) async {
    final harness = await pumpApp(tester, restoredSession: _elder);
    await _openProfile(tester);
    final photoInAvatar = find.descendant(of: find.byType(ProfileAvatar), matching: find.byType(Image));
    expect(photoInAvatar, findsNothing);

    await tester.tap(find.byType(ProfileAvatar));
    await tester.pumpAndSettle();
    expect(find.text('Add photo'), findsOneWidget);
    expect(find.text('Take a photo'), findsOneWidget);
    expect(find.text('Remove photo'), findsNothing);

    await tester.tap(find.text('Choose from gallery'));
    await tester.pumpAndSettle();
    expect(harness.photoPicker.requests, [ProfilePhotoSource.gallery]);
    expect(harness.auth.photoUploads.single.contentType, 'image/png');
    expect(find.text('Photo updated'), findsOneWidget);
    expect(photoInAvatar, findsOneWidget);

    await tester.tap(find.byType(ProfileAvatar));
    await tester.pumpAndSettle();
    expect(find.text('Change photo'), findsOneWidget);
    await tester.tap(find.text('Remove photo'));
    await tester.pumpAndSettle();
    expect(harness.auth.photoDeletes, 1);
    expect(find.text('Photo removed'), findsOneWidget);
    expect(photoInAvatar, findsNothing);
  });

  testWidgets('photo problems are explained, and nothing is uploaded', (tester) async {
    final harness = await pumpApp(tester, restoredSession: _elder);
    harness.photoPicker.camera = false;
    harness.photoPicker.errorToThrow = const UnsupportedPhotoException();
    await _openProfile(tester);

    await tester.tap(find.byType(ProfileAvatar));
    await tester.pumpAndSettle();
    expect(find.text('Take a photo'), findsNothing, reason: 'no camera on this device');
    await tester.tap(find.text('Choose from gallery'));
    await tester.pumpAndSettle();
    expect(find.text('Please choose a JPEG, PNG or WebP photo.'), findsOneWidget);

    harness.photoPicker.errorToThrow = PlatformException(code: 'photo_access_denied');
    await tester.tap(find.byType(ProfileAvatar));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose from gallery'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not open your photos'), findsOneWidget);

    // Backing out of the picker does nothing.
    harness.photoPicker
      ..errorToThrow = null
      ..photoToReturn = null;
    await tester.tap(find.byType(ProfileAvatar));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose from gallery'));
    await tester.pumpAndSettle();
    expect(harness.auth.photoUploads, isEmpty);
  });

  testWidgets('a statistic or section that fails to load says so and recovers on retry', (tester) async {
    final harness = await pumpApp(tester, restoredSession: _elder);
    harness.medicines.medicinesToReturn = const [Medicine(id: 'm1', name: 'Metformin', dosage: '500 mg', isActive: true)];
    harness.medicines.throwNetworkErrorOnFetch = true;
    harness.careProviders.errorToThrow = DioException(
      requestOptions: RequestOptions(path: '/api/care-providers'),
      type: DioExceptionType.connectionError,
    );

    await _openProfile(tester);
    await _pullToRefresh(tester);
    // Riverpod keeps a failing provider loading while it retries automatically (with backoff);
    // the error is shown once those retries are used up.
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(seconds: 10));
    }
    await tester.pumpAndSettle();

    _expectStat('Active medicines', '—');
    expect(find.textContaining('Could not reach the server'), findsOneWidget);

    harness.medicines.throwNetworkErrorOnFetch = false;
    harness.careProviders.errorToThrow = null;
    harness.careProviders.byElder['me'] = const [CareProvider(id: 'p1', elderId: 'e1', serviceType: 'PHYSIOTHERAPY', name: 'Ravi', phone: '555-0100')];

    await tester.tap(find.ancestor(of: find.text('Active medicines'), matching: find.byType(ProfileStatTile)));
    await tester.pumpAndSettle();
    _expectStat('Active medicines', '1');

    await _tapVisible(tester, find.text('Try again'));
    expect(find.text('Ravi'), findsOneWidget);
    expect(find.textContaining('Could not reach the server'), findsNothing);
  });

  testWidgets('caregiver profile shows linked elders, alerts and notices, and saves missed-dose alerts', (tester) async {
    final harness = await pumpApp(tester, restoredSession: _caregiver);
    harness.family.linksToReturn = [_link('a', FamilyLinkStatus.accepted), _link('b', FamilyLinkStatus.pending, elderName: 'Uncle Ben')];
    harness.emergency.eventsToReturn = [
      EmergencyEvent(id: 'ev1', elderId: 'elder-a', status: EmergencyEventStatus.active, triggeredAt: DateTime.now()),
      EmergencyEvent(id: 'ev2', elderId: 'elder-a', status: EmergencyEventStatus.resolved, triggeredAt: DateTime.now().subtract(const Duration(days: 2))),
    ];
    harness.notifications.notificationsToReturn = [
      AppNotification(id: 'n1', type: AppNotificationType.missedDose, title: 'Missed dose', body: 'b', createdAt: DateTime.now()),
      AppNotification(id: 'n2', type: AppNotificationType.missedDose, title: 'Missed dose', body: 'b', createdAt: DateTime.now()),
      AppNotification(id: 'n3', type: AppNotificationType.missedDose, title: 'Missed dose', body: 'b', createdAt: DateTime.now(), readAt: DateTime.now()),
    ];

    await _openProfile(tester);
    await _pullToRefresh(tester);

    expect(find.text('Caregiver account'), findsOneWidget);
    _expectStat('Elders linked', '1');
    _expectStat('Active alerts', '1');
    _expectStat('Unread notices', '2');
    _expectStat('Pending invites', '1');

    expect(find.text('Elders in your care'), findsOneWidget);
    expect(find.text('Grandma Rose'), findsOneWidget);
    expect(find.text('Uncle Ben'), findsNothing, reason: 'a pending invite is not a linked elder');
    // Elder-only items are not offered to a caregiver.
    expect(find.text('Health profile'), findsNothing);
    expect(find.text('My care team'), findsNothing);

    final alertsSwitch = find.byType(Switch);
    await tester.ensureVisible(alertsSwitch);
    await tester.pumpAndSettle();
    await tester.tap(alertsSwitch);
    await tester.pumpAndSettle();
    expect(harness.auth.userToReturn.notifyOnMissedDose, false);
    expect(tester.widget<Switch>(alertsSwitch).value, false);

    await _tapVisible(tester, find.text('Get help'));
    expect(find.text('Talk to Sathi'), findsOneWidget);
    expect(find.text('Emergency'), findsNothing, reason: 'SOS is the elder’s action');
  });

  testWidgets('the profile is readable in Hindi', (tester) async {
    await pumpApp(tester, restoredSession: _elder.copyWith(preferredLanguage: 'hi'));
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('प्रोफ़ाइल')));
    await tester.pumpAndSettle();
    expect(find.text('मेरी प्रोफ़ाइल'), findsOneWidget);
    expect(find.text('बुज़ुर्ग खाता'), findsOneWidget);
    expect(find.text('प्रोफ़ाइल बदलें'), findsOneWidget);
  });
}
