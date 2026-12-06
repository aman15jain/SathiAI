import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/services/phone_service.dart';
import '../../../core/services/voice_output_service.dart';
import '../../auth/application/auth_controller.dart';
import '../../auth/domain/app_user.dart';
import '../../communication/application/call_controller.dart';
import '../../communication/application/communication_providers.dart';
import '../../communication/domain/communication_models.dart';
import '../../games/data/games_repository.dart';
import '../../games/domain/game_models.dart';
import '../../medicines/application/medicines_providers.dart';
import '../../medicines/data/medicines_repository.dart';
import '../domain/voice_models.dart';

/// Where a NAVIGATE action goes. `go` replaces the tab (shell) location; `push` opens a
/// screen on top of the assistant so "back" returns to it.
class VoiceRoute {
  const VoiceRoute(this.location, {this.push = true});
  final String location;
  final bool push;
}

final _uuid = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
const _metrics = {'STEPS', 'SLEEP_SESSION', 'HEART_RATE'};
const _gameRoutes = {
  GameType.memoryMatch: '/games/memory-match',
  GameType.patternRecognition: '/games/pattern-recognition',
  GameType.attentionExercise: '/games/attention-exercise',
  GameType.sequenceRecall: '/games/sequence-recall',
};

/// Maps a screen name from the assistant to an app route, or null when the screen is
/// unknown, not available for this role, or its id parameter is malformed. Screens that
/// need a loaded object (a medicine, a game) are handled by [VoiceActionExecutor].
VoiceRoute? voiceRouteFor(String screen, Map<String, String> params, AppRole role) {
  String? id(String key) {
    final v = params[key];
    return v != null && _uuid.hasMatch(v) ? v : null;
  }

  if (role == AppRole.caregiver) {
    final elderId = id('elderId');
    return switch (screen) {
      'home' => const VoiceRoute('/caregiver', push: false),
      'family' => const VoiceRoute('/caregiver/family', push: false),
      'alerts' => const VoiceRoute('/caregiver/alerts', push: false),
      'notifications' => const VoiceRoute('/caregiver/notifications', push: false),
      'profile' => const VoiceRoute('/caregiver/profile', push: false),
      'edit_profile' => const VoiceRoute('/profile/edit'),
      'settings' => const VoiceRoute('/settings'),
      'communication' => const VoiceRoute('/connect'),
      'chat' => id('userId') == null ? const VoiceRoute('/connect') : VoiceRoute('/connect/chat/${id('userId')}'),
      'find_caregivers' => const VoiceRoute('/find-caregivers'),
      'booking' when id('bookingId') != null => VoiceRoute('/care-bookings/${id('bookingId')}'),
      'elder_health_tracker' when elderId != null => VoiceRoute('/health/elder/$elderId'),
      'elder_health' when elderId != null => VoiceRoute('/wearables/elder/$elderId'),
      'elder_safety' when elderId != null => VoiceRoute('/safety/$elderId'),
      'elder_care_team' when elderId != null => VoiceRoute('/care-providers/$elderId'),
      _ => null,
    };
  }

  final metric = params['metric'];
  return switch (screen) {
    'home' => const VoiceRoute('/home', push: false),
    'medicines' => const VoiceRoute('/medicines', push: false),
    'family' => const VoiceRoute('/family', push: false),
    'profile' => const VoiceRoute('/profile', push: false),
    'today_schedule' => const VoiceRoute('/medicines/today'),
    'medicine_history' => const VoiceRoute('/medicines/history'),
    'medicine_safety' => const VoiceRoute('/medicines/safety'),
    'side_effect_report' => const VoiceRoute('/medicines/side-effect'),
    'health_profile' => const VoiceRoute('/medicines/health-profile'),
    'add_medicine' => const VoiceRoute('/medicines/add'),
    'health_tracker' => const VoiceRoute('/health'),
    'find_caregivers' => const VoiceRoute('/find-caregivers'),
    'booking' when id('bookingId') != null => VoiceRoute('/care-bookings/${id('bookingId')}'),
    'wearables' => const VoiceRoute('/wearables'),
    'wearable_metric' when metric != null && _metrics.contains(metric) => VoiceRoute('/wearables/metric/$metric'),
    'activity' => const VoiceRoute('/activity'),
    'games' => const VoiceRoute('/games'),
    'emergency_contacts' => const VoiceRoute('/emergency/contacts'),
    'care_team' => const VoiceRoute('/care-providers'),
    'communication' => const VoiceRoute('/connect'),
    'chat' => id('userId') == null ? const VoiceRoute('/connect') : VoiceRoute('/connect/chat/${id('userId')}'),
    'edit_profile' => const VoiceRoute('/profile/edit'),
    'settings' => const VoiceRoute('/settings'),
    _ => null,
  };
}

/// Executes the allow-listed actions of a voice reply. Anything else is ignored. The
/// backend already authorised the action; ids are re-validated here and every protected
/// screen still loads its data through the normal authorised API.
///
/// Never: marks a dose, changes a medicine or reminder, or fires an SOS — TRIGGER_SOS only
/// opens the SOS screen, where a person has to press the button.
class VoiceActionExecutor {
  VoiceActionExecutor(this.ref);
  final WidgetRef ref;

  AppRole get _role => switch (ref.read(authControllerProvider)) {
    AuthAuthenticated(user: final u) => u.role,
    _ => AppRole.elder,
  };

  /// Returns a short message to show if the action could not be done, otherwise null.
  Future<String?> execute(BuildContext context, AssistantAction action) async {
    final router = GoRouter.of(context);
    switch (action.type) {
      case 'NAVIGATE':
        return _navigate(router, action);
      case 'GO_BACK':
        if (router.canPop()) {
          router.pop();
        } else {
          router.go(_role == AppRole.caregiver ? '/caregiver' : '/home');
        }
      case 'TRIGGER_SOS':
        // Only opens the confirmation screen; the person presses the SOS button themselves.
        if (_role == AppRole.elder) unawaited(router.push('/emergency'));
      case 'CALL_CONTACT':
        final phone = action.phone;
        if (phone != null && phone.isNotEmpty) {
          final ok = await ref.read(phoneServiceProvider).call(phone);
          if (!ok) return 'Could not open the phone app.';
        }
      case 'START_CALL':
        final userId = action.userId;
        if (userId == null || !_uuid.hasMatch(userId)) return null;
        final problem = await ref
            .read(callControllerProvider.notifier)
            .startCall(userId: userId, name: action.name ?? 'Family', media: action.isVideo ? CallMedia.video : CallMedia.audio);
        return problem;
      case 'ANSWER_CALL':
        await ref.read(callControllerProvider.notifier).accept();
      case 'REJECT_CALL':
        await ref.read(callControllerProvider.notifier).reject();
      case 'END_CALL':
        await ref.read(callControllerProvider.notifier).hangUp();
      case 'STOP_SPEAKING':
        await ref.read(voiceOutputServiceProvider).stop();
      case 'PROFILE_UPDATED':
        await ref.read(authControllerProvider.notifier).refreshProfile();
    }
    return null;
  }

  /// Reloads data the voice action changed (a dose marked, a message sent, the profile).
  void refresh(List<String> keys) {
    for (final k in keys) {
      switch (k) {
        case 'doses':
          ref.invalidate(todayDosesProvider);
          ref.invalidate(todayScheduleProvider);
          ref.invalidate(adherenceSummaryProvider);
        case 'messages':
          ref.invalidate(unreadMessagesProvider);
          ref.invalidate(chatContactsProvider);
      }
    }
  }

  Future<String?> _navigate(GoRouter router, AssistantAction action) async {
    final screen = action.screen;
    if (screen == null || screen == 'voice') return null;
    final medicineId = action.params['medicineId'];

    if (_role == AppRole.elder && (screen == 'prescription' || screen == 'medicine_detail')) {
      if (medicineId == null || !_uuid.hasMatch(medicineId)) return null;
      final medicines = await ref.read(medicinesRepositoryProvider).listMedicines();
      final medicine = medicines.where((m) => m.id == medicineId).firstOrNull;
      if (medicine == null) return 'That medicine was not found.';
      unawaited(router.push(screen == 'prescription' ? '/medicines/$medicineId/prescription' : '/medicines/$medicineId', extra: medicine));
      return null;
    }

    if (_role == AppRole.elder && screen == 'game') {
      final type = switch (action.params['game']) {
        'MEMORY_MATCH' => GameType.memoryMatch,
        'PATTERN_RECOGNITION' => GameType.patternRecognition,
        'ATTENTION_EXERCISE' => GameType.attentionExercise,
        'SEQUENCE_RECALL' => GameType.sequenceRecall,
        _ => null,
      };
      if (type == null) return null;
      final games = await ref.read(gamesRepositoryProvider).listGames();
      final game = games.where((g) => g.type == type).firstOrNull;
      if (game == null) return 'That game is not available right now.';
      unawaited(router.push(_gameRoutes[type]!, extra: game));
      return null;
    }

    final route = voiceRouteFor(screen, action.params, _role);
    if (route == null) return null;
    if (route.push) {
      unawaited(router.push(route.location));
    } else {
      router.go(route.location);
    }
    return null;
  }
}
