import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;

import '../../../core/config/app_config.dart';
import '../../../core/network/api_client.dart';
import '../../../core/storage/token_storage.dart';

enum RealtimeStatus { disconnected, connecting, connected }

class RealtimeEvent {
  const RealtimeEvent(this.name, this.data);
  final String name;
  final Map<String, dynamic> data;
}

/// The live channel to the backend's Socket.IO gateway: ringing, call signalling, new
/// messages, read receipts and presence. It only exists while the user is logged in and
/// the app is open — there is no background service, so a call only rings while the app
/// is running (see docs/communication.md).
abstract class RealtimeService {
  ValueListenable<RealtimeStatus> get status;
  Stream<RealtimeEvent> get events;

  Future<void> connect();
  void disconnect();

  /// Sends [event] and waits for the server's acknowledgement
  /// (`{ok: true, ...}` or `{ok: false, status, error}`).
  Future<Map<String, dynamic>> request(
    String event,
    Map<String, dynamic> payload, {
    Duration timeout = const Duration(seconds: 10),
  });
}

class SocketRealtimeService implements RealtimeService {
  SocketRealtimeService(this._tokens, this._dio, {String? baseUrl})
    : _baseUrl = baseUrl ?? AppConfig.apiBaseUrl;

  final TokenStorage _tokens;
  final Dio _dio;
  final String _baseUrl;
  io.Socket? _socket;
  final _status = ValueNotifier(RealtimeStatus.disconnected);
  final _events = StreamController<RealtimeEvent>.broadcast();
  int _authRetries = 0;

  @override
  ValueListenable<RealtimeStatus> get status => _status;

  @override
  Stream<RealtimeEvent> get events => _events.stream;

  @override
  Future<void> connect() async {
    if (_socket != null) {
      if (!(_socket!.connected)) _socket!.connect();
      return;
    }
    _status.value = RealtimeStatus.connecting;
    final socket = io.io(
      _baseUrl,
      io.OptionBuilder()
          .setTransports(['websocket'])
          .disableAutoConnect()
          .enableReconnection()
          .setReconnectionDelay(1000)
          .setReconnectionDelayMax(8000)
          // Read the token on every (re)connect so a refreshed token is used.
          .setAuthFn(
            (cb) =>
                _tokens.readAccessToken().then((t) => cb({'token': t ?? ''})),
          )
          .build(),
    );
    _socket = socket;
    socket.onConnect((_) {
      _authRetries = 0;
      _status.value = RealtimeStatus.connected;
    });
    socket.onDisconnect((_) => _status.value = RealtimeStatus.disconnected);
    socket.onConnectError((err) async {
      _status.value = RealtimeStatus.disconnected;
      // An expired access token: refresh it through the normal HTTP client (its interceptor
      // does the refresh), then try again a few times. Middleware rejections are not retried
      // by socket.io itself.
      if ('$err'.contains('UNAUTHORIZED') && _authRetries < 3) {
        _authRetries++;
        await _refreshToken();
        if (_socket == socket) socket.connect();
      }
    });
    socket.onAny((event, data) {
      if (data is Map) {
        _events.add(RealtimeEvent(event, Map<String, dynamic>.from(data)));
      }
    });
    socket.connect();
  }

  Future<void> _refreshToken() async {
    try {
      await _dio.get<dynamic>('/api/communication/unread');
    } catch (_) {}
  }

  @override
  void disconnect() {
    final s = _socket;
    _socket = null;
    s?.dispose();
    _status.value = RealtimeStatus.disconnected;
  }

  @override
  Future<Map<String, dynamic>> request(
    String event,
    Map<String, dynamic> payload, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final socket = _socket;
    if (socket == null || !socket.connected) {
      return {'ok': false, 'status': 503, 'error': 'OFFLINE'};
    }
    final completer = Completer<Map<String, dynamic>>();
    socket.emitWithAck(
      event,
      payload,
      ack: (dynamic data) {
        if (!completer.isCompleted) {
          completer.complete(
            data is Map
                ? Map<String, dynamic>.from(data)
                : {'ok': false, 'error': 'BAD_ACK'},
          );
        }
      },
    );
    final reply = await completer.future.timeout(
      timeout,
      onTimeout: () => {'ok': false, 'status': 504, 'error': 'TIMEOUT'},
    );
    if (reply['status'] == 401 && _authRetries < 3) {
      // The access token expired mid-session: refresh and reconnect for the next attempt.
      _authRetries++;
      await _refreshToken();
      socket.disconnect().connect();
    }
    return reply;
  }
}

final realtimeServiceProvider = Provider<RealtimeService>((ref) {
  final service = SocketRealtimeService(
    ref.watch(tokenStorageProvider),
    ref.watch(dioProvider),
  );
  ref.onDispose(service.disconnect);
  return service;
});
