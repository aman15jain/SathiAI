import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_config.dart';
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
  /// With [before], the page of older messages just before that moment.
  Future<List<ChatMessage>> messages(
    String userId, {
    DateTime? before,
    int limit = 50,
  }) async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/api/communication/messages/$userId',
      queryParameters: {
        'limit': limit,
        if (before != null) 'before': before.toUtc().toIso8601String(),
      },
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

  /// Uploads a photo, video, voice note or file as raw bytes. The server decides the type
  /// from the bytes themselves and refuses anything not on its allow-list.
  Future<ChatMessage> sendAttachment({
    required String recipientId,
    required MessageKind kind,
    required Uint8List bytes,
    String? fileName,
    int? durationMs,
    String? caption,
  }) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/api/communication/messages/attachment',
      queryParameters: {
        'recipientId': recipientId,
        'kind': messageKindName(kind),
        if (fileName != null && fileName.isNotEmpty) 'fileName': fileName,
        'durationMs': ?durationMs,
        if (caption != null && caption.trim().isNotEmpty) 'caption': caption.trim(),
      },
      data: Stream.fromIterable([bytes]),
      options: Options(
        contentType: 'application/octet-stream',
        headers: {Headers.contentLengthHeader: bytes.length},
        // A video on a slow mobile connection needs much longer than a JSON call.
        sendTimeout: const Duration(minutes: 3),
        receiveTimeout: const Duration(seconds: 60),
      ),
    );
    return ChatMessage.fromJson(res.data!['message'] as Map<String, dynamic>);
  }

  /// Shares a smart card about this conversation's elder. [refId] is the dose or the safety
  /// concern; a health update needs none.
  Future<ChatMessage> sendCard({
    required String recipientId,
    required CardType type,
    String? refId,
  }) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/api/communication/messages/card',
      data: {
        'recipientId': recipientId,
        'type': cardTypeName(type),
        'refId': ?refId,
      },
    );
    return ChatMessage.fromJson(res.data!['message'] as Map<String, dynamic>);
  }

  Future<CardOptions> cardOptions(String userId) async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/api/communication/cards/options/$userId',
    );
    return CardOptions.fromJson(res.data!);
  }

  /// A card's live content.
  Future<ResolvedCard> card(String messageId) async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/api/communication/messages/$messageId/card',
    );
    return ResolvedCard.fromJson(res.data!['card'] as Map<String, dynamic>);
  }

  Future<SearchResults> search(String query) async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/api/communication/search',
      queryParameters: {'q': query},
    );
    final data = res.data!;
    return SearchResults(
      contacts: [
        for (final c in (data['contacts'] as List<dynamic>))
          ChatContact.fromJson(c as Map<String, dynamic>),
      ],
      messages: [
        for (final m in (data['messages'] as List<dynamic>).cast<Map<String, dynamic>>())
          MessageSearchHit(
            message: ChatMessage.fromJson(m),
            peerId: m['peerId'] as String,
            peerName: m['peerName'] as String,
          ),
      ],
    );
  }

  /// A family member's profile photo, or null when they have none.
  Future<Uint8List?> contactPhoto(String userId) async {
    try {
      final res = await _dio.get<List<int>>(
        '/api/communication/contacts/$userId/photo',
        options: Options(responseType: ResponseType.bytes),
      );
      final data = res.data;
      return data == null || data.isEmpty ? null : Uint8List.fromList(data);
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) return null;
      rethrow;
    }
  }

  /// The full address of a signed attachment link.
  String attachmentUrl(MessageAttachment a) =>
      a.url.startsWith('http') ? a.url : '${AppConfig.apiBaseUrl}${a.url}';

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
