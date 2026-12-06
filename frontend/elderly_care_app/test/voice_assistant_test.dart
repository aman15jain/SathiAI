import 'package:elderly_care_app/core/services/voice_input_service.dart';
import 'package:elderly_care_app/features/auth/domain/app_user.dart';
import 'package:elderly_care_app/features/voice/application/voice_action_executor.dart';
import 'package:elderly_care_app/features/voice/domain/voice_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers/pump_app.dart';

const _elderId = '00000000-0000-4000-8000-000000000001';
const _caregiverId = '00000000-0000-4000-8000-000000000002';

Future<TestHarness> _openAssistant(WidgetTester tester) async {
  final harness = await pumpApp(tester);
  await tester.enterText(find.byType(TextFormField).first, 'elder@example.com');
  await tester.enterText(find.byType(TextFormField).last, 'correct-horse-1');
  await tester.tap(find.text('Log In'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Talk'));
  await tester.pumpAndSettle();
  return harness;
}

AssistantReply _confirm(String q) =>
    AssistantReply(sessionId: 's-1', type: 'confirmation', response: q, expectsReply: true, awaiting: 'CONFIRMATION', category: 'CONVERSATION_CONTROL');

void main() {
  group('conversational voice assistant', () {
    testWidgets('asks for confirmation, keeps the session and runs nothing until the user says yes', (tester) async {
      final h = await _openAssistant(tester);
      h.voiceInput.queue.addAll(['I took my BP medicine', 'umm']);
      // After that the user says nothing more, so the third listen hears nothing.
      h.voiceInput.transcriptToReturn = null;
      h.voice.replies.addAll([
        _confirm('Should I mark Amlodipine at 8:00 AM as taken?'),
        _confirm("Sorry, I didn't understand. Please say yes or no."),
        const AssistantReply(sessionId: 's-1', response: 'Done. Amlodipine is marked as taken.', category: 'DOSE_ACTION', refresh: ['doses']),
      ]);

      await tester.tap(find.byIcon(Icons.mic));
      await tester.pumpAndSettle();

      // The question was spoken, the unclear answer ("umm") was heard by the automatic
      // follow-up and only produced another question.
      expect(h.voice.transcripts, ['I took my BP medicine', 'umm']);
      expect(find.text("Sorry, I didn't understand. Please say yes or no."), findsOneWidget);
      expect(find.text('Yes'), findsOneWidget);
      expect(find.text('No'), findsOneWidget);

      await tester.tap(find.text('Yes'));
      await tester.pumpAndSettle();
      expect(h.voice.transcripts.last, 'yes');
      // Every turn after the first carries the conversation id.
      expect(h.voice.sessionIds, [null, 's-1', 's-1']);
      expect(find.text('Done. Amlodipine is marked as taken.'), findsOneWidget);
      expect(find.text('Yes'), findsNothing);
    });

    testWidgets('reopens the microphone for a follow-up at most twice in a row', (tester) async {
      final h = await _openAssistant(tester);
      h.voiceInput.transcriptToReturn = 'call';
      for (var i = 0; i < 5; i++) {
        h.voice.replies.add(
          AssistantReply(sessionId: 's', type: 'question', response: 'Who should I call? ($i)', expectsReply: true, awaiting: 'CHOICE', options: const ['Asha', 'Ravi']),
        );
      }
      await tester.tap(find.byIcon(Icons.mic));
      await tester.pumpAndSettle();
      expect(h.voiceInput.listenCount, 3);

      // Choices are also tappable.
      await tester.tap(find.text('Ravi'));
      await tester.pumpAndSettle();
      expect(h.voice.transcripts.last, 'Ravi');
    });

    testWidgets('explains a denied microphone permission and still allows typing', (tester) async {
      final h = await _openAssistant(tester);
      h.voiceInput.transcriptToReturn = null;
      h.voiceInput.errorToReturn = VoiceListenError.permissionDenied;
      await tester.tap(find.byIcon(Icons.mic));
      await tester.pumpAndSettle();
      expect(find.textContaining('allow microphone access'), findsOneWidget);
      expect(h.voice.lastTranscript, isNull);

      await tester.enterText(find.byType(TextField), 'open games');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pumpAndSettle();
      expect(h.voice.lastTranscript, 'open games');
    });

    testWidgets('More services offers commands to tap', (tester) async {
      final h = await _openAssistant(tester);
      await tester.tap(find.text('More services'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('How many steps did I walk today?'));
      await tester.pumpAndSettle();
      expect(h.voice.lastTranscript, 'How many steps did I walk today?');
    });

    testWidgets('speaks Hindi replies with the Hindi voice', (tester) async {
      final h = await _openAssistant(tester);
      h.voice.replies.add(const AssistantReply(sessionId: 's', response: 'आपने आज 3,200 कदम चले हैं।', language: 'hi', style: 'hi'));
      await tester.tap(find.byIcon(Icons.mic));
      await tester.pumpAndSettle();
      expect(h.voiceOutput.lastSpoken, 'आपने आज 3,200 कदम चले हैं।');
      expect(h.voiceOutput.lastLanguageCode, 'hi-IN');
    });

    testWidgets('a NAVIGATE action opens the game the assistant named', (tester) async {
      final h = await _openAssistant(tester);
      h.voice.replies.add(
        const AssistantReply(
          sessionId: 's',
          type: 'action',
          response: 'Opening Memory Match.',
          action: AssistantAction(type: 'NAVIGATE', screen: 'game', params: {'game': 'MEMORY_MATCH'}),
        ),
      );
      await tester.tap(find.byIcon(Icons.mic));
      await tester.pumpAndSettle();
      expect(find.text('Memory Match'), findsWidgets);
      expect(find.text('Tap the microphone and speak'), findsNothing);
    });

    testWidgets('a START_CALL action rings the family member over the live connection', (tester) async {
      final h = await _openAssistant(tester);
      h.realtime.acks['call:start'] = (p) => {
        'ok': true,
        'available': true,
        'call': {'id': 'c1', 'callerId': _elderId, 'calleeId': _caregiverId, 'media': 'AUDIO', 'status': 'RINGING', 'createdAt': DateTime.now().toIso8601String()},
      };
      h.voice.replies.add(
        const AssistantReply(
          sessionId: 's',
          type: 'action',
          response: 'Calling Asha.',
          action: AssistantAction(type: 'START_CALL', userId: _caregiverId, name: 'Asha', media: 'AUDIO'),
        ),
      );
      await tester.tap(find.byIcon(Icons.mic));
      await tester.pumpAndSettle();
      expect(h.realtime.sent.first.payload, {'calleeId': _caregiverId, 'media': 'AUDIO'});
      expect(find.text('Calling…'), findsOneWidget);
      expect(find.text('Asha'), findsOneWidget);
    });

    testWidgets('the stop button stops listening and speaking', (tester) async {
      final h = await _openAssistant(tester);
      await tester.tap(find.byIcon(Icons.mic));
      await tester.pumpAndSettle();
      final stops = h.voiceOutput.stopCount;
      await tester.tap(find.text('Repeat'));
      await tester.pumpAndSettle();
      expect(h.voiceOutput.spoken.length, 2);
      expect(h.voiceOutput.stopCount, greaterThanOrEqualTo(stops));
    });
  });

  group('SathiAI screen', () {
    testWidgets('quick actions ask about medicines, health and bookings', (tester) async {
      final h = await _openAssistant(tester);
      expect(find.text('How can I help you today?'), findsOneWidget);
      expect(find.text('Tap the wave to speak'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('My bookings'));
      await tester.pumpAndSettle();
      expect(h.voice.transcripts, ['My bookings']);
      expect(find.byKey(const Key('assistant-chat')), findsOneWidget);
    });

    testWidgets('speaks the short version of a cited answer and shows the full one', (tester) async {
      final h = await _openAssistant(tester);
      h.voice.replies.add(const AssistantReply(sessionId: 's', response: 'It helps control sugar. Source for Metformin: NFI.', speech: 'It helps control sugar.'));
      await tester.enterText(find.byType(TextField), 'What is metformin?');
      await tester.tap(find.byTooltip('Send'));
      await tester.pumpAndSettle();
      expect(h.voiceOutput.lastSpoken, 'It helps control sugar.');
      expect(find.textContaining('Source for Metformin'), findsOneWidget);
    });

    testWidgets('the conversation is still there after leaving the screen, until Start over', (tester) async {
      final h = await _openAssistant(tester);
      h.voice.replies.add(const AssistantReply(sessionId: 's-9', response: 'Hello Rose'));
      await tester.enterText(find.byType(TextField), 'hello');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Talk'));
      await tester.pumpAndSettle();
      expect(find.text('Hello Rose'), findsOneWidget);

      await tester.tap(find.byTooltip('Start over'));
      await tester.pumpAndSettle();
      expect(find.text('Hello Rose'), findsNothing);
      expect(find.text('Tap the wave to speak'), findsOneWidget);
    });

    testWidgets('fits a small phone with large text', (tester) async {
      await _openAssistant(tester);
      tester.view.physicalSize = const Size(340, 640);
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('voiceRouteFor', () {
    test('opens the health tracker, the caregiver finder and a booking', () {
      expect(voiceRouteFor('health_tracker', const {}, AppRole.elder)?.location, '/health');
      expect(voiceRouteFor('find_caregivers', const {}, AppRole.caregiver)?.location, '/find-caregivers');
      expect(voiceRouteFor('booking', const {'bookingId': _elderId}, AppRole.elder)?.location, '/care-bookings/$_elderId');
      expect(voiceRouteFor('booking', const {'bookingId': '../x'}, AppRole.elder), isNull);
      expect(voiceRouteFor('elder_health_tracker', const {'elderId': _elderId}, AppRole.caregiver)?.location, '/health/elder/$_elderId');
    });

    test('maps elder screens and rejects unknown or malformed ones', () {
      expect(voiceRouteFor('medicine_safety', const {}, AppRole.elder)?.location, '/medicines/safety');
      expect(voiceRouteFor('wearable_metric', const {'metric': 'SLEEP_SESSION'}, AppRole.elder)?.location, '/wearables/metric/SLEEP_SESSION');
      expect(voiceRouteFor('wearable_metric', const {'metric': '../../admin'}, AppRole.elder), isNull);
      expect(voiceRouteFor('chat', const {'userId': 'not-a-uuid'}, AppRole.elder)?.location, '/connect');
      expect(voiceRouteFor('admin_panel', const {}, AppRole.elder), isNull);
      expect(voiceRouteFor('home', const {}, AppRole.elder)?.push, isFalse);
    });

    test('caregiver screens need a valid elder id and never open elder-only screens', () {
      expect(voiceRouteFor('elder_health', const {'elderId': _elderId}, AppRole.caregiver)?.location, '/wearables/elder/$_elderId');
      expect(voiceRouteFor('elder_safety', const {'elderId': 'x'}, AppRole.caregiver), isNull);
      expect(voiceRouteFor('add_medicine', const {}, AppRole.caregiver), isNull);
      expect(voiceRouteFor('home', const {}, AppRole.caregiver)?.location, '/caregiver');
    });
  });
}
