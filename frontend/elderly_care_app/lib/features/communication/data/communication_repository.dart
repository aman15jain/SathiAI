import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../domain/communication_models.dart';

/// REST side of family calls and chat (/api/communication). Live delivery — ringing,
/// call signalling, new messages — goes over [RealtimeService]; this covers history,
/// sending when the socket is down, and the ICE server list.
class CommunicationRepository {
  CommunicationRepository(this._dio);
  final Dio _dio;

  Future<List<ChatContact>> contacts() async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/api/communication/contacts',
    );
    return (res.data!['contacts'] as List<dynamic>)
        .map((e) => ChatContact.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<UnreadCounts> unread() async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/api/communication/unread',
    );
    return UnreadCounts.fromJson(res.data!);
  }

  /// Oldest first. Opening the conversation also marks incoming messages as delivered.
  Future<List<ChatMessage>> messages(String userId) async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/api/communication/messages/$userId',
    );
    return (res.data!['messages'] as List<dynamic>)
        .map((e) => ChatMessage.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<ChatMessage> send(String recipientId, String body) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/api/communication/messages',
      data: {'recipientId': recipientId, 'body': body},
    );
    return ChatMessage.fromJson(res.data!['message'] as Map<String, dynamic>);
  }

  Future<void> markRead(String userId) async {
    await _dio.post<Map<String, dynamic>>(
      '/api/communication/messages/$userId/read',
    );
  }

  Future<List<CallHistoryEntry>> calls() async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/api/communication/calls',
    );
    return (res.data!['calls'] as List<dynamic>)
        .map((e) => CallHistoryEntry.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// STUN/TURN servers for WebRTC (TURN credentials are short-lived when coturn's shared
  /// secret is configured on the server).
  Future<List<Map<String, dynamic>>> iceServers() async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/api/communication/ice-servers',
    );
    return (res.data!['iceServers'] as List<dynamic>)
        .cast<Map<String, dynamic>>();
  }

  /// ICE servers plus whether the server asks for relay-only calls (WEBRTC_FORCE_RELAY, a
  /// testing switch that proves the TURN server works even on one network).
  Future<({List<Map<String, dynamic>> servers, bool relayOnly})> iceConfig() async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/api/communication/ice-servers',
    );
    return (
      servers: (res.data!['iceServers'] as List<dynamic>).cast<Map<String, dynamic>>(),
      relayOnly: res.data!['iceTransportPolicy'] == 'relay',
    );
  }
}

final communicationRepositoryProvider = Provider<CommunicationRepository>(
  (ref) => CommunicationRepository(ref.watch(dioProvider)),
);
