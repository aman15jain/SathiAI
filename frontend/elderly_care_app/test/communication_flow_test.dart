import 'package:elderly_care_app/features/communication/data/call_media_engine.dart';
import 'package:elderly_care_app/features/communication/domain/communication_models.dart';
import 'package:elderly_care_app/features/family/domain/family_link.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers/pump_app.dart';

const _me = 'u1';
const _asha = '00000000-0000-4000-8000-000000000002';

Map<String, dynamic> _call(
  String status, {
  String media = 'AUDIO',
  String caller = _me,
  String callee = _asha,
  int? duration,
}) => {
  'id': '00000000-0000-4000-8000-0000000000c1',
  'callerId': caller,
  'calleeId': callee,
  'media': media,
  'status': status,
  'createdAt': DateTime.now().toIso8601String(),
  'durationSeconds': duration,
};

Future<TestHarness> _login(
  WidgetTester tester, {
  void Function(TestHarness h)? before,
}) async {
  final h = await pumpApp(tester);
  h.communication.contactsToReturn = [
    const ChatContact(
      userId: _asha,
      name: 'Asha',
      role: 'CAREGIVER',
      online: true,
      unread: 2,
    ),
  ];
  before?.call(h);
  expect(h.realtime.connectCount, 0, reason: 'no live connection before login');
  await tester.enterText(find.byType(TextFormField).first, 'elder@example.com');
  await tester.enterText(find.byType(TextFormField).last, 'correct-horse-1');
  await tester.tap(find.text('Log In'));
  await tester.pumpAndSettle();
  return h;
}

Finder _tick(String label) =>
    find.byWidgetPredicate((w) => w is Icon && w.semanticLabel == label);

Future<void> _openConnect(WidgetTester tester) async {
  final tile = find.text('Family Calls & Chat');
  final list = find.byType(Scrollable).first;
  await tester.scrollUntilVisible(tile, 300, scrollable: list);
  // Centre it, clear of the bottom navigation bar, whatever else the home screen shows.
  await Scrollable.ensureVisible(tester.element(tile), alignment: 0.5);
  await tester.pumpAndSettle();
  await tester.tap(tile);
  await tester.pumpAndSettle();
}

/// Messages → Asha's conversation, where the call buttons are.
Future<void> _openChat(WidgetTester tester) async {
  await _openConnect(tester);
  await tester.tap(find.byKey(const ValueKey('chat-$_asha')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('connects after login and shows family with an unread badge', (
    tester,
  ) async {
    final h = await _login(tester);
    expect(h.realtime.connectCount, 1);
    await _openConnect(tester);
    expect(find.text('Messages'), findsOneWidget);
    expect(find.text('Asha'), findsOneWidget);
    expect(find.text('2'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('chat-$_asha')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('call-$_asha')), findsOneWidget);
    expect(find.byKey(const ValueKey('video-$_asha')), findsOneWidget);
    expect(find.text('Online'), findsOneWidget);
  });

  testWidgets(
    'an outgoing call asks first, rings, signals and only shows connected once media flows',
    (tester) async {
      final h = await _login(tester);
      h.realtime.acks['call:start'] = (_) => {
        'ok': true,
        'available': true,
        'call': _call('RINGING'),
      };
      await _openChat(tester);

      await tester.tap(find.byKey(const ValueKey('call-$_asha')));
      await tester.pumpAndSettle();
      expect(find.text('Call Asha?'), findsOneWidget);
      await tester.tap(find.text('Call').last);
      await tester.pumpAndSettle();

      expect(h.realtime.sentEvents, contains('call:start'));
      expect(find.text('Calling…'), findsOneWidget);
      expect(h.callEngines.last.opened, isTrue);

      h.realtime.push('call:accepted', {'call': _call('ONGOING')});
      await tester.pumpAndSettle();
      expect(find.text('Connecting…'), findsOneWidget);
      final offer = h.realtime.sent
          .where((s) => s.event == 'call:signal')
          .single
          .payload;
      expect(offer['kind'], 'offer');

      h.realtime.push('call:signal', {
        'callId': _call('ONGOING')['id'],
        'kind': 'answer',
        'payload': {'type': 'answer', 'sdp': 'x'},
        'from': _asha,
      });
      await tester.pumpAndSettle();
      expect(h.callEngines.last.remoteAnswer, {'type': 'answer', 'sdp': 'x'});

      h.callEngines.last.reportConnection(MediaConnection.connected);
      await tester.pump();
      expect(find.text('0:00'), findsOneWidget);

      await tester.tap(find.text('Mute'));
      await tester.pump();
      expect(h.callEngines.last.micOn, isFalse);

      await tester.tap(find.text('End call'));
      await tester.pump();
      expect(h.realtime.sentEvents.last, 'call:end');
      expect(h.callEngines.last.closed, isTrue);
      expect(find.textContaining('Call ended'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('an incoming video call can be answered and answers the offer', (
    tester,
  ) async {
    final h = await _login(tester);
    h.realtime.push('call:incoming', {
      'call': _call('RINGING', media: 'VIDEO', caller: _asha, callee: _me),
      'caller': {'userId': _asha, 'name': 'Asha'},
    });
    await tester.pumpAndSettle();
    expect(find.text('Incoming video call'), findsOneWidget);
    expect(find.text('Accept'), findsOneWidget);

    await tester.tap(find.text('Accept'));
    await tester.pumpAndSettle();
    expect(h.callEngines.last.video, isTrue);
    expect(h.realtime.sentEvents, contains('call:accept'));

    h.realtime.push('call:signal', {
      'callId': _call('ONGOING')['id'],
      'kind': 'offer',
      'payload': {'type': 'offer', 'sdp': 'o'},
      'from': _asha,
    });
    await tester.pumpAndSettle();
    final answer = h.realtime.sent
        .lastWhere((s) => s.event == 'call:signal')
        .payload;
    expect(answer['kind'], 'answer');

    h.realtime.push('call:ended', {
      'call': _call(
        'ENDED',
        media: 'VIDEO',
        caller: _asha,
        callee: _me,
        duration: 65,
      ),
    });
    await tester.pump();
    await tester.pump();
    expect(find.text('Call ended · 1:05'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('uses relay-only WebRTC when the server asks for it (TURN test mode)', (tester) async {
    final h = await _login(tester);
    h.communication.relayOnly = true;
    h.realtime.acks['call:start'] = (_) => {'ok': true, 'available': true, 'call': _call('RINGING')};
    await _openChat(tester);
    await tester.tap(find.byKey(const ValueKey('call-$_asha')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Call').last);
    await tester.pumpAndSettle();
    expect(h.callEngines.last.relayOnly, isTrue);
    await tester.tap(find.text('End call'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('declining an incoming call tells the server', (tester) async {
    final h = await _login(tester);
    h.realtime.push('call:incoming', {
      'call': _call('RINGING', caller: _asha, callee: _me),
      'caller': {'userId': _asha, 'name': 'Asha'},
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('Decline'));
    await tester.pump();
    expect(h.realtime.sentEvents, contains('call:reject'));
    expect(h.callEngines.created, isEmpty);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets(
    'says so honestly when the person is offline instead of pretending to ring',
    (tester) async {
      final h = await _login(tester);
      h.realtime.acks['call:start'] = (_) => {
        'ok': true,
        'available': false,
        'call': _call('MISSED'),
      };
      await _openChat(tester);
      await tester.tap(find.byKey(const ValueKey('video-$_asha')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Call').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('is not online right now'), findsWidgets);
      expect(h.callEngines.created, isEmpty);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('a refused camera ends the call with a clear message', (
    tester,
  ) async {
    final h = await _login(tester);
    h.callEngines.denyPermission = true;
    h.realtime.acks['call:start'] = (_) => {
      'ok': true,
      'available': true,
      'call': _call('RINGING', media: 'VIDEO'),
    };
    await _openChat(tester);
    await tester.tap(find.byKey(const ValueKey('video-$_asha')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Call').last);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('needs the camera and microphone'),
      findsWidgets,
    );
    final end = h.realtime.sent.lastWhere((s) => s.event == 'call:end').payload;
    expect(end['failed'], isTrue);
    expect(end['reason'], 'PERMISSION_DENIED');
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('chat shows history, sends live and updates read ticks', (
    tester,
  ) async {
    final h = await _login(
      tester,
      before: (h) => h.communication.messagesByUser[_asha] = [
        ChatMessage(
          id: 'm1',
          senderId: _asha,
          recipientId: _me,
          body: 'Did you eat?',
          createdAt: DateTime.now(),
        ),
      ],
    );
    h.realtime.acks['message:send'] = (p) => {
      'ok': true,
      'message': {
        'id': 'm2',
        'senderId': _me,
        'recipientId': _asha,
        'body': p['body'],
        'createdAt': DateTime.now().toIso8601String(),
        'deliveredAt': DateTime.now().toIso8601String(),
        'readAt': null,
      },
    };
    await _openConnect(tester);
    await tester.tap(find.byKey(const ValueKey('chat-$_asha')));
    await tester.pumpAndSettle();
    expect(find.text('Did you eat?'), findsOneWidget);
    expect(h.realtime.sentEvents, contains('message:read'));

    await tester.enterText(find.byType(TextField), 'Yes, lunch done');
    // The mic button turns into Send once there is text.
    await tester.pump();
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();
    expect(find.text('Yes, lunch done'), findsOneWidget);
    expect(_tick('Delivered'), findsOneWidget);

    h.realtime.push('message:read', {
      'by': _asha,
      'readAt': DateTime.now().toIso8601String(),
    });
    await tester.pumpAndSettle();
    expect(_tick('Read'), findsOneWidget);
    expect(_tick('Delivered'), findsNothing);

    h.realtime.push('message:new', {
      'id': 'm3',
      'senderId': _asha,
      'recipientId': _me,
      'body': 'Great!',
      'createdAt': DateTime.now().toIso8601String(),
    });
    await tester.pumpAndSettle();
    expect(find.text('Great!'), findsOneWidget);
  });

  testWidgets(
    'accepted family links on the Family screen have call, video and chat buttons',
    (tester) async {
      final h = await _login(
        tester,
        before: (h) => h.family.linksToReturn = [
          const FamilyLink(
            id: 'l1',
            elderId: _me,
            caregiverId: _asha,
            invitedBy: _asha,
            status: FamilyLinkStatus.accepted,
            elderEmail: 'elder@example.com',
            caregiverEmail: 'asha@example.com',
            caregiverName: 'Asha',
          ),
        ],
      );
      await tester.tap(find.text('Family'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('call-$_asha')), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-$_asha')), findsOneWidget);
      expect(h.realtime.connectCount, 1);
    },
  );

  testWidgets('logging out disconnects the live connection', (tester) async {
    final h = await _login(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Profile'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Log Out'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Log Out'),
      ),
    );
    await tester.pumpAndSettle();
    expect(h.realtime.disconnectCount, greaterThanOrEqualTo(1));
  });
}
