import 'package:elderly_care_app/app.dart';
import 'package:elderly_care_app/core/services/connectivity_service.dart';
import 'package:elderly_care_app/core/services/location_service.dart';
import 'package:elderly_care_app/core/services/phone_service.dart';
import 'package:elderly_care_app/features/care_providers/data/care_providers_repository.dart';
import 'package:elderly_care_app/features/communication/data/call_media_engine.dart';
import 'package:elderly_care_app/features/communication/data/chat_media.dart';
import 'package:elderly_care_app/features/communication/data/communication_repository.dart';
import 'package:elderly_care_app/features/communication/data/realtime_service.dart';
import 'package:elderly_care_app/core/services/voice_input_service.dart';
import 'package:elderly_care_app/core/services/voice_output_service.dart';
import 'package:elderly_care_app/core/storage/local_cache.dart';
import 'package:elderly_care_app/core/storage/token_storage.dart';
import 'package:elderly_care_app/features/activity/data/activity_repository.dart';
import 'package:elderly_care_app/features/ai/data/ai_repository.dart';
import 'package:elderly_care_app/features/auth/data/auth_repository.dart';
import 'package:elderly_care_app/features/auth/domain/app_user.dart';
import 'package:elderly_care_app/features/dashboard/data/dashboard_repository.dart';
import 'package:elderly_care_app/features/emergency/data/emergency_repository.dart';
import 'package:elderly_care_app/features/family/data/family_repository.dart';
import 'package:elderly_care_app/features/games/data/games_repository.dart';
import 'package:elderly_care_app/features/health_tracker/data/health_tracker_repository.dart';
import 'package:elderly_care_app/features/medicines/data/medicines_repository.dart';
import 'package:elderly_care_app/features/medication_safety/data/medication_safety_repository.dart';
import 'package:elderly_care_app/features/wearables/data/health_platform_service.dart';
import 'package:elderly_care_app/features/wearables/data/wearables_repository.dart';
import 'package:elderly_care_app/features/notifications/data/notifications_repository.dart';
import 'package:elderly_care_app/features/profile/data/profile_photo_picker.dart';
import 'package:elderly_care_app/features/voice/data/voice_repository.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fakes/fake_auth_repository.dart';
import '../fakes/fake_communication.dart';
import '../fakes/fake_data_repositories.dart';
import '../fakes/fake_health_tracker.dart';
import '../fakes/fake_location_service.dart';
import '../fakes/fake_offline_infra.dart';
import '../fakes/fake_profile_photo_picker.dart';
import '../fakes/fake_voice_services.dart';
import '../fakes/in_memory_secure_store.dart';

typedef TestHarness = ({
  FakeAuthRepository auth,
  FakeMedicinesRepository medicines,
  FakeFamilyRepository family,
  FakeGamesRepository games,
  FakeActivityRepository activity,
  FakeEmergencyRepository emergency,
  FakeVoiceRepository voice,
  FakeVoiceInputService voiceInput,
  FakeVoiceOutputService voiceOutput,
  FakeDashboardRepository dashboard,
  FakeNotificationsRepository notifications,
  FakeConnectivityService connectivity,
  FakeAiRepository ai,
  FakeMedicationSafetyRepository safety,
  FakeWearablesRepository wearables,
  FakeHealthPlatformService healthPlatform,
  FakeCareProvidersRepository careProviders,
  FakePhoneService phone,
  FakeRealtimeService realtime,
  FakeCommunicationRepository communication,
  FakeCallMediaEngines callEngines,
  FakeProfilePhotoPicker photoPicker,
  FakeChatMediaPicker mediaPicker,
  FakeVoiceNoteRecorder voiceRecorder,
  FakeHealthTrackerRepository healthTracker,
});

/// Pumps the full app with every network-touching repository replaced by an in-memory
/// fake, so router/auth-bootstrap/navigation wiring can be tested without a live backend.
///
/// A logged-out start lands on the welcome screen (/welcome). By default this then taps its
/// Sign In link, as a returning user would, so callers begin on the login form; pass
/// `openLogin: false` to stay on the welcome screen.
///
/// [restoredSession] simulates a returning user with tokens already stored: the app boots
/// straight into that user's home, and [openLogin] is ignored.
Future<TestHarness> pumpApp(WidgetTester tester, {bool openLogin = true, AppUser? restoredSession}) async {
  // flutter_test's default surface (800x600, landscape-ish) does not match this app's
  // phone-only layouts: bottom-of-screen buttons on Home ended up obscured by the bottom
  // nav bar and taps silently hit the wrong tab instead. Use a realistic phone viewport.
  tester.view.physicalSize = const Size(480, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final tokenStorage = TokenStorage(InMemorySecureStore());
  final harness = (
    auth: FakeAuthRepository(tokenStorage),
    medicines: FakeMedicinesRepository(),
    family: FakeFamilyRepository(),
    games: FakeGamesRepository(),
    activity: FakeActivityRepository(),
    emergency: FakeEmergencyRepository(),
    voice: FakeVoiceRepository(),
    voiceInput: FakeVoiceInputService(),
    voiceOutput: FakeVoiceOutputService(),
    dashboard: FakeDashboardRepository(),
    notifications: FakeNotificationsRepository(),
    connectivity: FakeConnectivityService(),
    ai: FakeAiRepository(),
    safety: FakeMedicationSafetyRepository(),
    wearables: FakeWearablesRepository(),
    healthPlatform: FakeHealthPlatformService(),
    careProviders: FakeCareProvidersRepository(),
    phone: FakePhoneService(),
    realtime: FakeRealtimeService(),
    communication: FakeCommunicationRepository(),
    callEngines: FakeCallMediaEngines(),
    photoPicker: FakeProfilePhotoPicker(),
    mediaPicker: FakeChatMediaPicker(),
    voiceRecorder: FakeVoiceNoteRecorder(),
    healthTracker: FakeHealthTrackerRepository(),
  );
  if (restoredSession != null) {
    harness.auth.userToReturn = restoredSession;
    await tokenStorage.save(accessToken: 'fake-access', refreshToken: 'fake-refresh');
  }

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        tokenStorageProvider.overrideWithValue(tokenStorage),
        authRepositoryProvider.overrideWithValue(harness.auth),
        medicinesRepositoryProvider.overrideWithValue(harness.medicines),
        familyRepositoryProvider.overrideWithValue(harness.family),
        gamesRepositoryProvider.overrideWithValue(harness.games),
        activityRepositoryProvider.overrideWithValue(harness.activity),
        emergencyRepositoryProvider.overrideWithValue(harness.emergency),
        locationServiceProvider.overrideWithValue(const FakeLocationService()),
        voiceRepositoryProvider.overrideWithValue(harness.voice),
        voiceInputServiceProvider.overrideWithValue(harness.voiceInput),
        voiceOutputServiceProvider.overrideWithValue(harness.voiceOutput),
        dashboardRepositoryProvider.overrideWithValue(harness.dashboard),
        notificationsRepositoryProvider.overrideWithValue(harness.notifications),
        connectivityServiceProvider.overrideWithValue(harness.connectivity),
        aiRepositoryProvider.overrideWithValue(harness.ai),
        medicationSafetyRepositoryProvider.overrideWithValue(harness.safety),
        wearablesRepositoryProvider.overrideWithValue(harness.wearables),
        healthPlatformServiceProvider.overrideWithValue(harness.healthPlatform),
        careProvidersRepositoryProvider.overrideWithValue(harness.careProviders),
        phoneServiceProvider.overrideWithValue(harness.phone),
        realtimeServiceProvider.overrideWithValue(harness.realtime),
        communicationRepositoryProvider.overrideWithValue(harness.communication),
        callMediaEngineFactoryProvider.overrideWithValue(harness.callEngines.create),
        profilePhotoPickerProvider.overrideWithValue(harness.photoPicker),
        chatMediaPickerProvider.overrideWithValue(harness.mediaPicker),
        voiceNoteRecorderProvider.overrideWithValue(harness.voiceRecorder),
        healthTrackerRepositoryProvider.overrideWithValue(harness.healthTracker),
        localCacheProvider.overrideWithValue(LocalCache(InMemoryKeyValueStore())),
      ],
      child: const ElderlyCareApp(),
    ),
  );
  await tester.pumpAndSettle();

  if (openLogin && restoredSession == null) {
    final signIn = find.text('Sign In');
    await tester.ensureVisible(signIn);
    await tester.tap(signIn);
    await tester.pumpAndSettle();
  }
  return harness;
}
