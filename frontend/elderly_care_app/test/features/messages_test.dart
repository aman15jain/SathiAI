import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:elderly_care_app/features/communication/data/chat_media.dart';
import 'package:elderly_care_app/features/communication/domain/communication_models.dart';
import 'package:elderly_care_app/features/notifications/domain/app_notification.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/pump_app.dart';

const _me = 'u1';
const _asha = '00000000-0000-4000-8000-000000000002';
const _ravi = '00000000-0000-4000-8000-000000000003';

final _png = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, ...List.filled(32, 7)]);

ChatMessage _msg(String id, String from, String body, DateTime at) =>
    ChatMessage(id: id, senderId: from, recipientId: from == _me ? _asha : _me, body: body, createdAt: at);

Future<TestHarness> _login(WidgetTester tester, {void Function(TestHarness h)? before}) async {
  final h = await pumpApp(tester);
  final now = DateTime.now();
  h.communication.contactsToReturn = [
    ChatContact(
      userId: _asha,
      name: 'Asha',
      role: 'CAREGIVER',
      online: true,
      unread: 3,
      lastMessage: LastMessage(body: '', fromMe: false, createdAt: now, kind: MessageKind.image),
    ),
    ChatContact(
      userId: _ravi,
      name: 'Ravi',
      role: 'CAREGIVER',
      lastMessage: LastMessage(body: 'See you soon', fromMe: true, createdAt: now.subtract(const Duration(days: 1))),
    ),
  ];
  before?.call(h);
  await tester.enterText(find.byType(TextFormField).first, 'elder@example.com');
  await tester.enterText(find.byType(TextFormField).last, 'correct-horse-1');
  await tester.tap(find.text('Log In'));
  await tester.pumpAndSettle();
  return h;
}

Future<void> _openMessages(WidgetTester tester) async {
  final tile = find.text('Family Calls & Chat');
  final list = find.byType(Scrollable).first;
  await tester.scrollUntilVisible(tile, 300, scrollable: list);
  // Centre it, clear of the bottom navigation bar.
  await Scrollable.ensureVisible(tester.element(tile), alignment: 0.5);
  await tester.pumpAndSettle();
  await tester.tap(tile);
  await tester.pumpAndSettle();
}

Future<void> _openChat(WidgetTester tester, [String id = _asha]) async {
  await _openMessages(tester);
  await tester.tap(find.byKey(ValueKey('chat-$id')));
  await tester.pumpAndSettle();
}

Future<void> _attach(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(const ValueKey('chat-attach')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey('attach-$key')));
  await tester.pumpAndSettle();
}

final _messageList = find.descendant(of: find.byKey(const ValueKey('chat-messages')), matching: find.byType(Scrollable)).first;

void main() {
  testWidgets('lists conversations with previews, times, unread counts, filters and the assistant', (tester) async {
    await _login(tester);
    await _openMessages(tester);

    expect(find.text('Messages'), findsOneWidget);
    expect(find.text('Asha'), findsOneWidget);
    expect(find.text('Photo'), findsOneWidget, reason: 'an attachment shows what it is');
    expect(find.text('3'), findsOneWidget);
    expect(find.text('See you soon'), findsOneWidget);
    expect(find.text('Yesterday'), findsOneWidget);
    // Most recent first.
    expect(tester.getTopLeft(find.text('Asha')).dy, lessThan(tester.getTopLeft(find.text('Ravi')).dy));

    await tester.tap(find.byKey(const ValueKey('filter-support')));
    await tester.pumpAndSettle();
    expect(find.text('Asha'), findsNothing);
    expect(find.text('Sathi Assistant'), findsOneWidget);
    expect(find.textContaining('no live support team'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('filter-family')));
    await tester.pumpAndSettle();
    expect(find.text('Asha'), findsOneWidget);
    expect(find.text('Sathi Assistant'), findsNothing);
  });

  testWidgets('searches people and messages and opens the matching chat', (tester) async {
    final h = await _login(tester);
    h.communication.searchToReturn = SearchResults(
      messages: [
        MessageSearchHit(message: _msg('s1', _asha, 'Doctor visit on Friday', DateTime.now()), peerId: _asha, peerName: 'Asha'),
      ],
    );
    await _openMessages(tester);
    await tester.enterText(find.byKey(const ValueKey('messages-search')), 'doctor');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(h.communication.searches, ['doctor']);
    expect(find.text('Doctor visit on Friday'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('hit-s1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('call-$_asha')), findsOneWidget);
  });

  testWidgets('sends a photo with the typed caption, and refuses one that is too large', (tester) async {
    final h = await _login(tester);
    await _openChat(tester);

    h.mediaPicker.photo = PickedMedia(bytes: _png, fileName: 'garden.png');
    await tester.enterText(find.byType(TextField), 'Our garden');
    await tester.pump();
    await _attach(tester, 'photo');
    expect(h.communication.attachmentsSent.single, (to: _asha, kind: MessageKind.image, bytes: _png.length, fileName: 'garden.png', durationMs: null, caption: 'Our garden'));
    expect(find.text('Our garden'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);

    h.mediaPicker.photo = PickedMedia(bytes: Uint8List(ChatLimits.imageBytes + 1), fileName: 'huge.jpg');
    await _attach(tester, 'photo');
    expect(find.text('That file is too large. The limit is 10 MB.'), findsOneWidget);
    expect(h.communication.attachmentsSent, hasLength(1));
  });

  testWidgets("shows the server's reason when it refuses a document", (tester) async {
    final h = await _login(tester);
    await _openChat(tester);
    h.mediaPicker.file = PickedMedia(bytes: Uint8List.fromList('MZ fake'.codeUnits), fileName: 'invoice.pdf');
    final req = RequestOptions(path: '/api/communication/messages/attachment');
    h.communication.attachmentError = DioException(
      requestOptions: req,
      response: Response(
        requestOptions: req,
        statusCode: 415,
        data: {
          'success': false,
          'error': {'code': 'UNSUPPORTED_MEDIA_TYPE', 'message': "This file can't be sent. Please choose a PDF, Word, Excel, PowerPoint, text or image file."},
        },
      ),
    );
    await _attach(tester, 'file');
    expect(find.textContaining("This file can't be sent"), findsOneWidget);
    expect(find.textContaining('could not be sent'), findsOneWidget, reason: 'the failed bubble says so');
  });

  testWidgets('records and sends a voice message, or cancels it', (tester) async {
    final h = await _login(tester);
    await _openChat(tester);

    await tester.tap(find.byKey(const ValueKey('chat-record')));
    await tester.pump();
    expect(find.textContaining('Recording…'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('chat-record-cancel')));
    await tester.pumpAndSettle();
    expect(h.voiceRecorder.cancels, 1);
    expect(h.communication.attachmentsSent, isEmpty);

    await tester.tap(find.byKey(const ValueKey('chat-record')));
    await tester.pump(const Duration(seconds: 2));
    await tester.tap(find.byKey(const ValueKey('chat-record-send')));
    await tester.pumpAndSettle();
    final sent = h.communication.attachmentsSent.single;
    expect(sent.kind, MessageKind.voice);
    expect(sent.durationMs, 3000);
    expect(find.byTooltip('Play'), findsOneWidget);

    h.voiceRecorder.denied = true;
    await tester.tap(find.byKey(const ValueKey('chat-record')));
    await tester.pumpAndSettle();
    expect(find.text('Please allow the microphone to record a voice message.'), findsOneWidget);
  });

  testWidgets("shares a care card and shows a card's live content", (tester) async {
    final now = DateTime.now();
    final h = await _login(
      tester,
      before: (h) {
        h.communication.messagesByUser[_asha] = [
          ChatMessage(
            id: 'c1',
            senderId: _asha,
            recipientId: _me,
            body: 'Medication reminder: Metformin',
            createdAt: now,
            kind: MessageKind.card,
            card: const MessageCardRef(type: CardType.medicationReminder, refId: 'd1'),
          ),
        ];
        h.communication.cards['c1'] = ResolvedCard(
          type: CardType.medicationReminder,
          dose: DoseCardData(id: 'd1', medicineName: 'Metformin', dosage: '500 mg', scheduledFor: now, status: 'TAKEN'),
        );
        h.communication.cardOptionsToReturn = CardOptions(
          doses: [DoseCardData(id: 'd2', medicineName: 'Amlodipine', dosage: '5 mg', scheduledFor: now, status: 'SCHEDULED')],
          healthUnavailable: CardUnavailable.notShared,
        );
      },
    );
    await _openChat(tester);
    expect(find.text('Medication reminder'), findsOneWidget);
    expect(find.text('Metformin · 500 mg'), findsOneWidget);
    expect(find.text('Taken'), findsOneWidget);

    await _attach(tester, 'card');
    expect(find.text('Amlodipine · 5 mg'), findsOneWidget);
    expect(find.textContaining('health data sharing is turned on'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('card-dose-d2')));
    await tester.pumpAndSettle();
    expect(h.communication.cardsSent.single, (to: _asha, type: CardType.medicationReminder, refId: 'd2'));
  });

  testWidgets('shows when the other person is typing and tells them when I type', (tester) async {
    final h = await _login(tester);
    await _openChat(tester);
    expect(find.text('Online'), findsOneWidget);

    h.realtime.push('typing', {'userId': _asha, 'typing': true});
    await tester.pump();
    await tester.pump();
    expect(find.text('typing…'), findsWidgets);
    h.realtime.push('typing', {'userId': _asha, 'typing': false});
    await tester.pump();
    await tester.pump();
    expect(find.text('typing…'), findsNothing);

    await tester.enterText(find.byType(TextField), 'Hel');
    await tester.pump();
    final typing = h.realtime.sent.where((s) => s.event == 'typing');
    expect(typing.first.payload, {'userId': _asha, 'typing': true});
    await tester.pump(const Duration(seconds: 5));
    expect(h.realtime.sent.where((s) => s.event == 'typing').last.payload, {'userId': _asha, 'typing': false});
  });

  testWidgets('loads earlier messages page by page', (tester) async {
    final start = DateTime.now().subtract(const Duration(hours: 2));
    final h = await _login(
      tester,
      before: (h) => h.communication.messagesByUser[_asha] = [
        for (var i = 0; i < 60; i++) _msg('m$i', i.isEven ? _asha : _me, 'message $i', start.add(Duration(minutes: i))),
      ],
    );
    await _openChat(tester);
    expect(find.text('message 59'), findsOneWidget);
    final earlier = find.text('Show earlier messages');
    await tester.scrollUntilVisible(earlier, -400, scrollable: _messageList);
    await tester.tap(earlier);
    await tester.pumpAndSettle();
    expect(h.communication.pageRequests.last.before, start.add(const Duration(minutes: 10)));
    expect(find.text('Show earlier messages'), findsNothing, reason: 'fewer than a page came back: that was all');
    await tester.scrollUntilVisible(find.text('message 0'), -400, scrollable: _messageList);
    expect(find.text('message 0'), findsOneWidget);
  });

  testWidgets('a new message elsewhere in the app shows a banner that opens the chat', (tester) async {
    final h = await _login(tester);
    h.realtime.push('message:new', {
      'id': 'n1',
      'senderId': _asha,
      'recipientId': _me,
      'body': 'Call me when free',
      'kind': 'TEXT',
      'createdAt': DateTime.now().toIso8601String(),
    });
    await tester.pumpAndSettle();
    expect(find.text('New message from Asha: Call me when free'), findsOneWidget);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('call-$_asha')), findsOneWidget);
  });

  test('message and missed-call notifications know who they are from', () {
    final n = AppNotification.fromJson({
      'id': 'n1',
      'type': 'NEW_MESSAGE',
      'title': 'New message from Asha',
      'body': 'Hello',
      'createdAt': DateTime.now().toIso8601String(),
      'data': {'senderId': _asha, 'messageId': 'm1'},
    });
    expect(n.type, AppNotificationType.newMessage);
    expect(n.peerId, _asha);
    final missed = AppNotification.fromJson({
      'id': 'n2',
      'type': 'MISSED_CALL',
      'title': 'Missed call',
      'body': 'You missed a call from Asha.',
      'createdAt': DateTime.now().toIso8601String(),
      'data': {'callerId': _asha, 'callId': 'c1', 'media': 'AUDIO'},
    });
    expect(missed.type, AppNotificationType.missedCall);
    expect(missed.peerId, _asha);
  });

  test('parses attachment and card messages from the server', () {
    final m = ChatMessage.fromJson({
      'id': 'm1',
      'senderId': _asha,
      'recipientId': _me,
      'body': '',
      'createdAt': '2026-12-06T10:00:00.000Z',
      'deliveredAt': null,
      'readAt': null,
      'kind': 'VOICE',
      'attachment': {
        'id': 'a1',
        'mimeType': 'audio/mp4',
        'fileName': 'voice.m4a',
        'sizeBytes': 1234,
        'durationMs': 4200,
        'url': '/api/communication/attachments/a1/content?u=u1&exp=1&sig=x',
        'urlExpiresAt': '2026-12-06T16:00:00.000Z',
      },
      'card': null,
    });
    expect(m.kind, MessageKind.voice);
    expect(m.attachment!.durationMs, 4200);
    final card = ResolvedCard.fromJson({'type': 'HEALTH_UPDATE', 'available': false, 'reason': 'NOT_SHARED'});
    expect(card.unavailable, CardUnavailable.notShared);
  });
}
