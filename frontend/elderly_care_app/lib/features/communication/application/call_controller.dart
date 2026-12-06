import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/application/auth_controller.dart';
import '../data/call_media_engine.dart';
import '../data/communication_repository.dart';
import '../data/realtime_service.dart';
import '../domain/communication_models.dart';
import 'communication_providers.dart';

enum CallPhase {
  idle,

  /// We are calling someone and it is ringing on their side.
  outgoing,

  /// Someone is calling us.
  incoming,

  /// Answered; the two devices are connecting their audio/video.
  connecting,

  /// Audio/video is flowing.
  active,

  /// The call is over; [CallState.message] says why.
  ended,
}

class CallState {
  const CallState({
    this.phase = CallPhase.idle,
    this.callId,
    this.peerId,
    this.peerName,
    this.media = CallMedia.audio,
    this.micOn = true,
    this.cameraOn = true,
    this.speakerOn = false,
    this.connectedAt,
    this.reconnecting = false,
    this.remoteMedia = false,
    this.message,
    this.isCaller = false,
  });

  final CallPhase phase;
  final String? callId;
  final String? peerId;
  final String? peerName;
  final CallMedia media;
  final bool micOn;
  final bool cameraOn;
  final bool speakerOn;

  /// When audio/video actually connected (the duration counts from here).
  final DateTime? connectedAt;

  /// The connection dropped and is trying to come back.
  final bool reconnecting;
  final bool remoteMedia;
  final String? message;
  final bool isCaller;

  bool get isVideo => media == CallMedia.video;
  bool get inCall =>
      phase == CallPhase.outgoing ||
      phase == CallPhase.incoming ||
      phase == CallPhase.connecting ||
      phase == CallPhase.active;

  CallState copyWith({
    CallPhase? phase,
    String? callId,
    bool? micOn,
    bool? cameraOn,
    bool? speakerOn,
    DateTime? connectedAt,
    bool? reconnecting,
    bool? remoteMedia,
    String? message,
  }) => CallState(
    phase: phase ?? this.phase,
    callId: callId ?? this.callId,
    peerId: peerId,
    peerName: peerName,
    media: media,
    micOn: micOn ?? this.micOn,
    cameraOn: cameraOn ?? this.cameraOn,
    speakerOn: speakerOn ?? this.speakerOn,
    connectedAt: connectedAt ?? this.connectedAt,
    reconnecting: reconnecting ?? this.reconnecting,
    remoteMedia: remoteMedia ?? this.remoteMedia,
    message: message ?? this.message,
    isCaller: isCaller,
  );
}

/// Runs one family call at a time: ringing, answering, WebRTC signalling over the Socket.IO
/// gateway, mute/camera/speaker, and hanging up. The server checks the ACCEPTED family link
/// on every step; this controller never claims a call is connected until WebRTC reports that
/// audio/video is actually flowing.
class CallController extends Notifier<CallState> {
  CallMediaEngine? _engine;
  StreamSubscription<RealtimeEvent>? _sub;
  bool _acceptedHere = false;

  RealtimeService get _rt => ref.read(realtimeServiceProvider);
  CommunicationRepository get _repo =>
      ref.read(communicationRepositoryProvider);

  /// The engine of the current call (for the video views), or null.
  CallMediaEngine? get engine => _engine;

  @override
  CallState build() {
    _sub = ref.read(realtimeServiceProvider).events.listen(_onEvent);
    ref.onDispose(() {
      _sub?.cancel();
      _engine?.close();
    });
    return const CallState();
  }

  String? get _myId => switch (ref.read(authControllerProvider)) {
    AuthAuthenticated(user: final u) => u.id,
    _ => null,
  };

  // ---- Actions ------------------------------------------------------------------------

  /// Starts a call. Returns null when it is ringing, otherwise a message for the user.
  Future<String?> startCall({
    required String userId,
    required String name,
    required CallMedia media,
  }) async {
    if (state.inCall) return 'You are already on a call.';
    state = CallState(
      phase: CallPhase.outgoing,
      peerId: userId,
      peerName: name,
      media: media,
      isCaller: true,
      speakerOn: media == CallMedia.video,
    );
    final ack = await _rt.request('call:start', {
      'calleeId': userId,
      'media': callMediaName(media),
    });
    if (ack['ok'] != true) {
      final msg = _ackError(ack, name);
      state = state.copyWith(phase: CallPhase.ended, message: msg);
      return msg;
    }
    final call = CallInfo.fromJson(ack['call'] as Map<String, dynamic>);
    if (ack['available'] != true) {
      ref.invalidate(callHistoryProvider);
      final msg =
          '$name is not online right now, so the call could not ring. They will see a missed call.';
      state = state.copyWith(
        phase: CallPhase.ended,
        callId: call.id,
        message: msg,
      );
      return msg;
    }
    state = state.copyWith(callId: call.id);
    final opened = await _openMedia();
    if (!opened) return state.message;
    return null;
  }

  Future<void> accept() async {
    final callId = state.callId;
    if (state.phase != CallPhase.incoming || callId == null) return;
    _acceptedHere = true;
    state = state.copyWith(phase: CallPhase.connecting);
    if (!await _openMedia()) return;
    final ack = await _rt.request('call:accept', {'callId': callId});
    if (ack['ok'] != true) {
      await _closeEngine();
      state = state.copyWith(
        phase: CallPhase.ended,
        message: 'This call is no longer available.',
      );
    }
  }

  Future<void> reject() async {
    final callId = state.callId;
    if (state.phase != CallPhase.incoming || callId == null) return;
    await _rt.request('call:reject', {'callId': callId});
    state = state.copyWith(phase: CallPhase.ended, message: 'Call declined.');
    ref.invalidate(callHistoryProvider);
  }

  /// Hangs up (or cancels a call that is still ringing).
  Future<void> hangUp({
    bool failed = false,
    String? reason,
    String? message,
  }) async {
    final callId = state.callId;
    if (state.phase == CallPhase.incoming) return reject();
    if (callId != null && state.inCall) {
      await _rt.request('call:end', {
        'callId': callId,
        if (failed) 'failed': true,
        'reason': ?reason,
      });
    }
    await _closeEngine();
    state = state.copyWith(
      phase: CallPhase.ended,
      message: message ?? _endedText(state.connectedAt),
    );
    ref.invalidate(callHistoryProvider);
  }

  Future<void> toggleMic() async {
    final on = !state.micOn;
    await _engine?.setMicEnabled(on);
    state = state.copyWith(micOn: on);
  }

  Future<void> toggleCamera() async {
    final on = !state.cameraOn;
    await _engine?.setCameraEnabled(on);
    state = state.copyWith(cameraOn: on);
  }

  Future<void> switchCamera() async => _engine?.switchCamera();

  Future<void> toggleSpeaker() async {
    final on = !state.speakerOn;
    await _engine?.setSpeakerOn(on);
    state = state.copyWith(speakerOn: on);
  }

  /// Clears the "call ended" summary.
  void dismiss() {
    if (!state.inCall) state = const CallState();
  }

  // ---- Media --------------------------------------------------------------------------

  Future<bool> _openMedia() async {
    final engine = ref.read(callMediaEngineFactoryProvider)();
    _engine = engine;
    ({List<Map<String, dynamic>> servers, bool relayOnly}) ice;
    try {
      ice = await _repo.iceConfig();
    } catch (_) {
      // Without the list, a call can still connect on the same network (host candidates).
      ice = (servers: const [], relayOnly: false);
    }
    try {
      await engine.open(
        video: state.isVideo,
        iceServers: ice.servers,
        relayOnly: ice.relayOnly,
        onIceCandidate: (c) => _signal('ice', c),
        onConnection: _onMediaConnection,
        onRemoteMedia: () => state = state.copyWith(remoteMedia: true),
      );
      if (state.isVideo) await engine.setSpeakerOn(true);
      return true;
    } on MediaAccessException catch (e) {
      await hangUp(
        failed: true,
        reason: 'PERMISSION_DENIED',
        message: e.video
            ? 'Sathi needs the camera and microphone for a video call. Please allow them in your settings and try again.'
            : 'Sathi needs the microphone for a call. Please allow it in your settings and try again.',
      );
      return false;
    } catch (_) {
      await hangUp(
        failed: true,
        reason: 'MEDIA_ERROR',
        message: 'The call could not start on this device.',
      );
      return false;
    }
  }

  void _onMediaConnection(MediaConnection c) {
    if (!state.inCall) return;
    switch (c) {
      case MediaConnection.connected:
        state = state.copyWith(
          phase: CallPhase.active,
          connectedAt: state.connectedAt ?? DateTime.now(),
          reconnecting: false,
        );
      case MediaConnection.disconnected:
        state = state.copyWith(reconnecting: true);
      case MediaConnection.failed:
        hangUp(
          failed: true,
          reason: 'MEDIA_FAILED',
          message: 'The call could not connect. If you are on different networks, a TURN relay server is needed (see the setup guide).',
        );
      case MediaConnection.connecting:
        break;
    }
  }

  Future<void> _signal(String kind, Map<String, dynamic> payload) async {
    final callId = state.callId;
    if (callId == null) return;
    await _rt.request('call:signal', {
      'callId': callId,
      'kind': kind,
      'payload': payload,
    });
  }

  Future<void> _closeEngine() async {
    final e = _engine;
    _engine = null;
    _acceptedHere = false;
    await e?.close();
  }

  // ---- Server events ------------------------------------------------------------------

  Future<void> _onEvent(RealtimeEvent e) async {
    final d = e.data;
    switch (e.name) {
      case 'call:incoming':
        if (state.inCall) {
          return; // the server already refuses a second call as busy
        }
        final call = CallInfo.fromJson(d['call'] as Map<String, dynamic>);
        final caller = d['caller'] as Map<String, dynamic>;
        _acceptedHere = false;
        state = CallState(
          phase: CallPhase.incoming,
          callId: call.id,
          peerId: caller['userId'] as String,
          peerName: caller['name'] as String,
          media: call.media,
          speakerOn: call.media == CallMedia.video,
        );
      case 'call:accepted':
        if (!_isMine(d) || state.phase != CallPhase.outgoing) return;
        state = state.copyWith(phase: CallPhase.connecting);
        final offer = await _engine?.createOffer();
        if (offer != null) await _signal('offer', offer);
      case 'call:answered-elsewhere':
        if (_isMine(d) && state.phase == CallPhase.incoming && !_acceptedHere) {
          state = state.copyWith(
            phase: CallPhase.ended,
            message: 'Answered on another device.',
          );
        }
      case 'call:signal':
        if (d['callId'] != state.callId || _engine == null) return;
        final payload =
            (d['payload'] as Map?)?.cast<String, dynamic>() ?? const {};
        switch (d['kind']) {
          case 'offer' || 'renegotiate':
            final answer = await _engine!.acceptOffer(payload);
            await _signal('answer', answer);
          case 'answer':
            await _engine!.acceptAnswer(payload);
          case 'ice':
            await _engine!.addIceCandidate(payload);
        }
      case 'call:ended':
        if (!_isMine(d)) return;
        final call = CallInfo.fromJson(d['call'] as Map<String, dynamic>);
        if (!state.inCall) return;
        await _closeEngine();
        state = state.copyWith(
          phase: CallPhase.ended,
          message: _endedMessage(call),
        );
        ref.invalidate(callHistoryProvider);
      case 'call:missed':
        ref.invalidate(callHistoryProvider);
        if (_isMine(d) && state.inCall) {
          await _closeEngine();
          final name =
              (d['caller'] as Map?)?['name'] ?? state.peerName ?? 'someone';
          state = state.copyWith(
            phase: CallPhase.ended,
            message: 'Missed call from $name.',
          );
        }
      case 'call:resume':
        await _onResume(
          ((d['calls'] as List?) ?? const []).cast<Map<String, dynamic>>(),
        );
    }
  }

  /// After the socket reconnects the server lists calls still open for us. A call we still
  /// have media for is resumed (the caller restarts ICE); one we lost (for example the app
  /// restarted) is ended honestly rather than shown as connected.
  Future<void> _onResume(List<Map<String, dynamic>> open) async {
    for (final raw in open) {
      final call = CallInfo.fromJson(raw);
      if (call.id == state.callId && _engine != null) {
        if (state.isCaller && call.status == 'ONGOING') {
          final offer = await _engine!.createOffer(iceRestart: true);
          await _signal('offer', offer);
        }
      } else if (call.status == 'ONGOING' || call.callerId == _myId) {
        await _rt.request('call:end', {
          'callId': call.id,
          'failed': true,
          'reason': 'APP_RESTARTED',
        });
      } else if (call.status == 'RINGING' && !state.inCall) {
        // Still ringing for us: show it again.
        await _onEvent(
          RealtimeEvent('call:incoming', {
            'call': raw,
            'caller': {'userId': call.callerId, 'name': 'Family member'},
          }),
        );
      }
    }
  }

  bool _isMine(Map<String, dynamic> d) =>
      (d['call'] as Map?)?['id'] == state.callId;

  String _endedMessage(CallInfo call) {
    final name = state.peerName ?? 'They';
    return switch (call.status) {
      'REJECTED' =>
        state.isCaller ? '$name declined the call.' : 'Call declined.',
      'MISSED' =>
        state.isCaller ? '$name did not answer.' : 'Missed call from $name.',
      'CANCELLED' =>
        state.isCaller ? 'Call cancelled.' : 'Missed call from $name.',
      'FAILED' => 'The call dropped because the connection was lost.',
      _ => _endedText(state.connectedAt, call.durationSeconds),
    };
  }

  static String _endedText(DateTime? connectedAt, [int? seconds]) {
    final s =
        seconds ??
        (connectedAt == null
            ? null
            : DateTime.now().difference(connectedAt).inSeconds);
    return s == null ? 'Call ended.' : 'Call ended · ${formatCallDuration(s)}';
  }

  static String _ackError(Map<String, dynamic> ack, String name) =>
      switch (ack['status']) {
        403 => 'You can only call family members with an accepted link.',
        409 =>
          (ack['error'] as String?) ?? '$name is on another call right now.',
        503 => 'You are not connected to Sathi right now. Check your internet and try again.',
        _ => 'The call could not be started. Please try again.',
      };
}

final callControllerProvider = NotifierProvider<CallController, CallState>(
  CallController.new,
);
