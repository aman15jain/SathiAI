import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/auth/application/auth_controller.dart';
import '../../features/auth/domain/app_user.dart';
import '../../features/auth/presentation/login_screen.dart';
import '../../features/auth/presentation/register_screen.dart';
import '../../features/auth/presentation/role_selection_screen.dart';
import '../../features/auth/presentation/splash_screen.dart';
import '../../features/care_providers/domain/care_provider.dart';
import '../../features/care_providers/presentation/care_provider_form_screen.dart';
import '../../features/care_providers/presentation/care_providers_screen.dart';
import '../../features/caregiver_onboarding/presentation/caregiver_intro_screen.dart';
import '../../features/find_caregivers/presentation/booking_confirmation_screen.dart';
import '../../features/find_caregivers/presentation/caregiver_profile_screen.dart';
import '../../features/find_caregivers/presentation/find_caregivers_screen.dart';
import '../../features/caregiver_onboarding/presentation/caregiver_welcome_screen.dart';
import '../../features/activity/presentation/activity_screen.dart';
import '../../features/communication/presentation/call_screen.dart';
import '../../features/communication/presentation/chat_screen.dart';
import '../../features/communication/presentation/communication_screen.dart';
import '../../features/emergency/presentation/caregiver_emergency_screen.dart';
import '../../features/emergency/presentation/emergency_contacts_screen.dart';
import '../../features/emergency/presentation/sos_screen.dart';
import '../../features/family/presentation/family_screen.dart';
import '../../features/games/domain/game_models.dart';
import '../../features/games/presentation/attention_exercise_screen.dart';
import '../../features/games/presentation/games_screen.dart';
import '../../features/games/presentation/memory_match_screen.dart';
import '../../features/games/presentation/pattern_recognition_screen.dart';
import '../../features/games/presentation/sequence_recall_screen.dart';
import '../../features/health/presentation/health_screen.dart';
import '../../features/health_tracker/presentation/health_logs_screen.dart';
import '../../features/health_tracker/presentation/health_tracker_screen.dart';
import '../../features/home/presentation/caregiver_home_screen.dart';
import '../../features/home/presentation/elder_home_screen.dart';
import '../../features/medicines/domain/medicine_models.dart';
import '../../features/medicines/presentation/add_medicine_screen.dart';
import '../../features/medicines/presentation/medicine_details_screen.dart';
import '../../features/medicines/presentation/medicine_history_screen.dart';
import '../../features/medicines/presentation/medicines_screen.dart';
import '../../features/medicines/presentation/todays_schedule_screen.dart';
import '../../features/notifications/presentation/notifications_screen.dart';
import '../../features/medication_safety/presentation/edit_prescription_screen.dart';
import '../../features/wearables/presentation/metric_history_screen.dart';
import '../../features/wearables/presentation/wearables_screen.dart';
import '../../features/medication_safety/presentation/health_profile_screen.dart';
import '../../features/medication_safety/presentation/medication_safety_screen.dart';
import '../../features/medication_safety/presentation/report_side_effect_screen.dart';
import '../../features/medicines/presentation/elder_medicines_screen.dart';
import '../../features/profile/presentation/edit_profile_screen.dart';
import '../../features/profile/presentation/profile_screen.dart';
import '../../features/profile/presentation/settings_screen.dart';
import '../../features/voice/presentation/assistant_bubble.dart';
import '../../features/voice/presentation/voice_screen.dart';
import '../../shared/widgets/care/care_page_transition.dart';
import '../storage/token_storage.dart';
import 'app_shell.dart';
import 'router_state.dart';

const _elderTabs = [
  ShellDestination(path: '/home', icon: Icons.home, label: 'Home'),
  ShellDestination(path: '/medicines', icon: Icons.medication, label: 'Medicines'),
  ShellDestination(path: '/family', icon: Icons.diversity_3, label: 'Family'),
  ShellDestination(path: '/profile', icon: Icons.person, label: 'Profile'),
];

const _caregiverTabs = [
  ShellDestination(path: '/caregiver', icon: Icons.home, label: 'Home'),
  ShellDestination(path: '/caregiver/family', icon: Icons.diversity_3, label: 'Elders'),
  ShellDestination(path: '/caregiver/alerts', icon: Icons.warning_amber, label: 'Alerts'),
  ShellDestination(path: '/caregiver/notifications', icon: Icons.notifications_none, label: 'Notices'),
  ShellDestination(path: '/caregiver/profile', icon: Icons.person, label: 'Profile'),
];

const _publicPaths = ['/login', '/role-selection', '/register', '/welcome'];

final openPopupsProvider = Provider<OpenPopups>((ref) {
  final popups = OpenPopups();
  ref.onDispose(popups.dispose);
  return popups;
});

final appRouterProvider = Provider<GoRouter>((ref) {
  final tokenStorage = ref.watch(tokenStorageProvider);
  final popups = ref.watch(openPopupsProvider);

  // Re-run `redirect` whenever the auth state itself changes. Listening only to the token
  // flag isn't enough: on logout the tokens are cleared (flag flips) *before* the controller
  // switches to AuthUnauthenticated, so the redirect would see a stale "authenticated" state
  // and never fire again — leaving the user stuck on the screen they logged out from.
  final authRefresh = ValueNotifier<int>(0);
  ref.listen<AuthState>(authControllerProvider, (_, _) => authRefresh.value++);
  ref.onDispose(authRefresh.dispose);

  return GoRouter(
    initialLocation: '/splash',
    observers: [popups.observer()],
    // A coarse safety net (e.g. logout from anywhere): screens navigate explicitly after
    // login/register/logout themselves, so this mostly guards direct/deep navigation.
    refreshListenable: Listenable.merge([tokenStorage.isAuthenticated, authRefresh]),
    redirect: (context, state) {
      final authState = ref.read(authControllerProvider);
      final loc = state.matchedLocation;

      if (authState is AuthBootstrapping) {
        return loc == '/splash' ? null : '/splash';
      }

      final isPublic = _publicPaths.any(loc.startsWith);
      if (authState is AuthUnauthenticated) {
        return isPublic ? null : '/login';
      }

      final role = (authState as AuthAuthenticated).user.role;
      final home = role == AppRole.caregiver ? '/caregiver' : '/home';
      if (isPublic || loc == '/splash') return home;
      return null;
    },
    routes: [
      GoRoute(path: '/splash', builder: (context, state) => const SplashScreen()),
      GoRoute(path: '/role-selection', builder: (context, state) => const RoleSelectionScreen()),
      GoRoute(
        path: '/register',
        builder: (context, state) => RegisterScreen(role: state.extra as AppRole? ?? AppRole.elder),
      ),
      GoRoute(path: '/login', builder: (context, state) => const LoginScreen()),
      // Caregiver onboarding (2 steps): /welcome → /welcome/intro → the existing /login.
      GoRoute(path: '/welcome', builder: (context, state) => const CaregiverWelcomeScreen()),
      GoRoute(
        path: '/welcome/intro',
        pageBuilder: (context, state) => careOnboardingPage(key: state.pageKey, child: const CaregiverIntroScreen()),
      ),
      GoRoute(path: '/settings', builder: (context, state) => const SettingsScreen()),
      GoRoute(path: '/profile/edit', builder: (context, state) => const EditProfileScreen()),
      // Find Care (Phase 15): the elder's own read-only list, and a linked caregiver's managed view.
      GoRoute(path: '/care-providers', builder: (context, state) => const CareProvidersScreen()),
      GoRoute(
        path: '/care-providers/:elderId',
        builder: (context, state) => CareProvidersScreen(
          elderId: state.pathParameters['elderId'],
          elderName: state.extra as String?,
          initialService: state.uri.queryParameters['service'],
        ),
      ),
      GoRoute(
        path: '/care-providers/:elderId/add',
        builder: (context, state) =>
            CareProviderFormScreen(elderId: state.pathParameters['elderId']!, initialService: state.uri.queryParameters['service']),
      ),
      GoRoute(
        path: '/care-providers/:elderId/edit',
        builder: (context, state) => CareProviderFormScreen(elderId: state.pathParameters['elderId']!, existing: state.extra as CareProvider?),
      ),
      // Find Caregivers: verified professionals, their profile, and a booking's confirmation.
      // ?elderId= is set when a family caregiver books for a linked loved one.
      GoRoute(
        path: '/find-caregivers',
        builder: (context, state) =>
            FindCaregiversScreen(elderId: state.uri.queryParameters['elderId'], initialService: state.uri.queryParameters['service']),
      ),
      GoRoute(
        path: '/find-caregivers/:id',
        builder: (context, state) => CaregiverProfileScreen(professionalId: state.pathParameters['id']!, elderId: state.uri.queryParameters['elderId']),
      ),
      GoRoute(
        path: '/care-bookings/:id',
        builder: (context, state) => BookingConfirmationScreen(bookingId: state.pathParameters['id']!, justBooked: state.uri.queryParameters['confirmed'] == '1'),
      ),
      // Phase 1 connectivity check, kept reachable for diagnostics.
      GoRoute(path: '/diagnostics', builder: (context, state) => const HealthScreen()),

      GoRoute(path: '/voice', builder: (context, state) => const VoiceScreen()),
      // The same assistant as a pop-up, opened by the icon in the corner of every section.
      GoRoute(path: '/assistant', pageBuilder: (context, state) => assistantPopupPage(state)),
      // Family calls & chat (only ACCEPTED family links; the backend enforces it).
      GoRoute(path: '/connect', builder: (context, state) => const CommunicationScreen()),
      GoRoute(path: '/connect/call', builder: (context, state) => const CallScreen()),
      GoRoute(
        path: '/connect/chat/:userId',
        builder: (context, state) => ChatScreen(userId: state.pathParameters['userId']!, name: state.extra as String?),
      ),
      GoRoute(path: '/games', builder: (context, state) => const GamesScreen()),
      GoRoute(
        path: '/games/memory-match',
        builder: (context, state) => MemoryMatchScreen(game: state.extra as CognitiveGame),
      ),
      GoRoute(
        path: '/games/pattern-recognition',
        builder: (context, state) => PatternRecognitionScreen(game: state.extra as CognitiveGame),
      ),
      GoRoute(
        path: '/games/attention-exercise',
        builder: (context, state) => AttentionExerciseScreen(game: state.extra as CognitiveGame),
      ),
      GoRoute(
        path: '/games/sequence-recall',
        builder: (context, state) => SequenceRecallScreen(game: state.extra as CognitiveGame),
      ),
      GoRoute(path: '/activity', builder: (context, state) => const ActivityScreen()),
      GoRoute(path: '/emergency', builder: (context, state) => const SosScreen()),
      GoRoute(path: '/emergency/contacts', builder: (context, state) => const EmergencyContactsScreen()),

      // Declared before /medicines/:id: go_router matches routes in order, and a literal
      // segment must be tried before a param segment can wrongly swallow it.
      GoRoute(path: '/medicines/add', builder: (context, state) => const AddMedicineScreen()),
      GoRoute(path: '/medicines/today', builder: (context, state) => const TodaysScheduleScreen()),
      GoRoute(path: '/medicines/history', builder: (context, state) => const MedicineHistoryScreen()),
      GoRoute(path: '/medicines/safety', builder: (context, state) => const MedicationSafetyScreen()),
      GoRoute(path: '/medicines/side-effect', builder: (context, state) => const ReportSideEffectScreen()),
      GoRoute(path: '/medicines/health-profile', builder: (context, state) => const HealthProfileScreen()),
      GoRoute(
        path: '/medicines/:id/prescription',
        builder: (context, state) => EditPrescriptionScreen(medicine: state.extra as Medicine),
      ),
      // Caregiver view of a linked elder (the backend enforces the accepted family link).
      GoRoute(
        path: '/medicines/elder/:elderId',
        builder: (context, state) => ElderMedicinesScreen(elderId: state.pathParameters['elderId']!, elderName: state.extra as String?),
      ),
      // Wearables (Phase 14): the elder's own data, and a caregiver's read-only view of a linked elder.
      // Health Tracker: the elder's own record, or a linked elder's for a caregiver.
      GoRoute(path: '/health', builder: (context, state) => const HealthTrackerScreen()),
      GoRoute(path: '/health/logs', builder: (context, state) => const HealthLogsScreen()),
      GoRoute(
        path: '/health/elder/:elderId',
        builder: (context, state) => HealthTrackerScreen(elderId: state.pathParameters['elderId']),
      ),
      GoRoute(
        path: '/health/elder/:elderId/logs',
        builder: (context, state) => HealthLogsScreen(elderId: state.pathParameters['elderId']),
      ),
      GoRoute(path: '/wearables', builder: (context, state) => const WearablesScreen()),
      GoRoute(
        path: '/wearables/metric/:metric',
        builder: (context, state) => MetricHistoryScreen(metric: state.pathParameters['metric']!),
      ),
      GoRoute(
        path: '/wearables/elder/:elderId',
        builder: (context, state) => WearablesScreen(elderId: state.pathParameters['elderId'], elderName: state.extra as String?),
      ),
      GoRoute(
        path: '/wearables/elder/:elderId/metric/:metric',
        builder: (context, state) => MetricHistoryScreen(metric: state.pathParameters['metric']!, elderId: state.pathParameters['elderId']),
      ),
      GoRoute(
        path: '/safety/:elderId/medicines/:id',
        builder: (context, state) =>
            MedicineDetailsScreen(medicine: state.extra as Medicine, elderId: state.pathParameters['elderId'], readOnly: true),
      ),
      GoRoute(
        path: '/safety/:elderId',
        builder: (context, state) => MedicationSafetyScreen(elderId: state.pathParameters['elderId'], elderName: state.extra as String?),
      ),
      GoRoute(
        path: '/medicines/:id',
        builder: (context, state) => MedicineDetailsScreen(medicine: state.extra as Medicine),
      ),

      ShellRoute(
        observers: [popups.observer()],
        builder: (context, state, child) => AppShell(currentPath: state.matchedLocation, destinations: _elderTabs, child: child),
        routes: [
          GoRoute(path: '/home', builder: (context, state) => const ElderHomeScreen()),
          GoRoute(path: '/medicines', builder: (context, state) => const MedicinesScreen()),
          GoRoute(path: '/family', builder: (context, state) => const FamilyScreen()),
          GoRoute(path: '/profile', builder: (context, state) => const ProfileScreen()),
        ],
      ),
      ShellRoute(
        observers: [popups.observer()],
        builder: (context, state, child) => AppShell(currentPath: state.matchedLocation, destinations: _caregiverTabs, child: child),
        routes: [
          GoRoute(path: '/caregiver', builder: (context, state) => const CaregiverHomeScreen()),
          GoRoute(path: '/caregiver/family', builder: (context, state) => const FamilyScreen()),
          GoRoute(path: '/caregiver/alerts', builder: (context, state) => const CaregiverEmergencyScreen()),
          GoRoute(path: '/caregiver/notifications', builder: (context, state) => const NotificationsScreen()),
          GoRoute(path: '/caregiver/profile', builder: (context, state) => const ProfileScreen()),
        ],
      ),
    ],
  );
});
