import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:material_ui/material_ui.dart';

enum MediaConnection { connecting, connected, disconnected, failed }

/// The microphone or camera permission was refused, or the device has none.
class MediaAccessException implements Exception {
  const MediaAccessException(this.video);
  final bool video;
  @override
  String toString() => 'MediaAccessException(video: $video)';
}

/// Peer-to-peer audio/video for one call. Signalling (offer/answer/ICE) travels over the
/// backend's Socket.IO gateway; the media itself goes directly between the two devices
/// (or through a TURN relay). Nothing is recorded.
abstract class CallMediaEngine {
  /// Opens the microphone (and camera for video) and prepares the peer connection.
  /// Throws [MediaAccessException] when permission is refused. [relayOnly] restricts the
  /// connection to TURN relay candidates (testing the TURN server).
  Future<void> open({
    required bool video,
    required List<Map<String, dynamic>> iceServers,
    bool relayOnly = false,
    required void Function(Map<String, dynamic> candidate) onIceCandidate,
    required void Function(MediaConnection state) onConnection,
    required VoidCallback onRemoteMedia,
  });

  Future<Map<String, dynamic>> createOffer({bool iceRestart = false});

  /// Applies the other side's offer and returns the answer to send back.
  Future<Map<String, dynamic>> acceptOffer(Map<String, dynamic> offer);
  Future<void> acceptAnswer(Map<String, dynamic> answer);
  Future<void> addIceCandidate(Map<String, dynamic> candidate);

  Future<void> setMicEnabled(bool on);
  Future<void> setCameraEnabled(bool on);
  Future<void> switchCamera();
  Future<void> setSpeakerOn(bool on);

  bool get hasLocalVideo;
  bool get hasRemoteVideo;
  Widget localView();
  Widget remoteView();

  Future<void> close();
}

class WebRtcCallMediaEngine implements CallMediaEngine {
  RTCPeerConnection? _pc;
  MediaStream? _local;
  final _localRenderer = RTCVideoRenderer();
  final _remoteRenderer = RTCVideoRenderer();
  bool _renderersReady = false;
  bool _remoteVideo = false;
  bool _remoteDescriptionSet = false;
  final List<RTCIceCandidate> _pendingIce = [];

  @override
  Future<void> open({
    required bool video,
    required List<Map<String, dynamic>> iceServers,
    bool relayOnly = false,
    required void Function(Map<String, dynamic> candidate) onIceCandidate,
    required void Function(MediaConnection state) onConnection,
    required VoidCallback onRemoteMedia,
  }) async {
    await _localRenderer.initialize();
    await _remoteRenderer.initialize();
    _renderersReady = true;
    try {
      _local = await navigator.mediaDevices.getUserMedia({
        'audio': {'echoCancellation': true, 'noiseSuppression': true},
        'video': video
            ? {'facingMode': 'user', 'width': 640, 'height': 480}
            : false,
      });
    } catch (_) {
      throw MediaAccessException(video);
    }
    _localRenderer.srcObject = _local;

    final pc = await createPeerConnection({
      'iceServers': iceServers,
      'iceTransportPolicy': relayOnly ? 'relay' : 'all',
      'sdpSemantics': 'unified-plan',
    });
    _pc = pc;
    for (final track in _local!.getTracks()) {
      await pc.addTrack(track, _local!);
    }
    pc.onIceCandidate = (c) {
      if (c.candidate != null) {
        onIceCandidate(c.toMap() as Map<String, dynamic>);
      }
    };
    pc.onTrack = (event) {
      if (event.streams.isNotEmpty) {
        _remoteRenderer.srcObject = event.streams.first;
        if (event.track.kind == 'video') _remoteVideo = true;
        onRemoteMedia();
      }
    };
    pc.onConnectionState = (s) {
      switch (s) {
        case RTCPeerConnectionState.RTCPeerConnectionStateConnected:
          onConnection(MediaConnection.connected);
        case RTCPeerConnectionState.RTCPeerConnectionStateDisconnected:
          onConnection(MediaConnection.disconnected);
        case RTCPeerConnectionState.RTCPeerConnectionStateFailed:
          onConnection(MediaConnection.failed);
        default:
          onConnection(MediaConnection.connecting);
      }
    };
  }

  RTCPeerConnection get _peer {
    final pc = _pc;
    if (pc == null) throw StateError('call media is not open');
    return pc;
  }

  @override
  Future<Map<String, dynamic>> createOffer({bool iceRestart = false}) async {
    final offer = await _peer.createOffer(
      iceRestart ? {'iceRestart': true} : {},
    );
    await _peer.setLocalDescription(offer);
    return {'type': offer.type, 'sdp': offer.sdp};
  }

  @override
  Future<Map<String, dynamic>> acceptOffer(Map<String, dynamic> offer) async {
    await _peer.setRemoteDescription(
      RTCSessionDescription(offer['sdp'] as String?, offer['type'] as String?),
    );
    await _flushIce();
    final answer = await _peer.createAnswer({});
    await _peer.setLocalDescription(answer);
    return {'type': answer.type, 'sdp': answer.sdp};
  }

  @override
  Future<void> acceptAnswer(Map<String, dynamic> answer) async {
    await _peer.setRemoteDescription(
      RTCSessionDescription(
        answer['sdp'] as String?,
        answer['type'] as String?,
      ),
    );
    await _flushIce();
  }

  @override
  Future<void> addIceCandidate(Map<String, dynamic> c) async {
    final candidate = RTCIceCandidate(
      c['candidate'] as String?,
      c['sdpMid'] as String?,
      (c['sdpMLineIndex'] as num?)?.toInt(),
    );
    // Candidates can arrive before the offer/answer; keep them until it is applied.
    if (!_remoteDescriptionSet) {
      _pendingIce.add(candidate);
      return;
    }
    await _peer.addCandidate(candidate);
  }

  Future<void> _flushIce() async {
    _remoteDescriptionSet = true;
    for (final c in _pendingIce) {
      await _peer.addCandidate(c);
    }
    _pendingIce.clear();
  }

  @override
  Future<void> setMicEnabled(bool on) async {
    for (final t in _local?.getAudioTracks() ?? const <MediaStreamTrack>[]) {
      t.enabled = on;
    }
  }

  @override
  Future<void> setCameraEnabled(bool on) async {
    for (final t in _local?.getVideoTracks() ?? const <MediaStreamTrack>[]) {
      t.enabled = on;
    }
  }

  @override
  Future<void> switchCamera() async {
    final tracks = _local?.getVideoTracks() ?? const <MediaStreamTrack>[];
    if (tracks.isNotEmpty) await Helper.switchCamera(tracks.first);
  }

  @override
  Future<void> setSpeakerOn(bool on) async {
    // Browsers choose the output device themselves.
    if (kIsWeb) return;
    try {
      await Helper.setSpeakerphoneOn(on);
    } catch (_) {}
  }

  @override
  bool get hasLocalVideo => (_local?.getVideoTracks().isNotEmpty ?? false);

  @override
  bool get hasRemoteVideo => _remoteVideo;

  @override
  Widget localView() => _renderersReady
      ? RTCVideoView(
          _localRenderer,
          mirror: true,
          objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
        )
      : const SizedBox.shrink();

  @override
  Widget remoteView() => _renderersReady
      ? RTCVideoView(
          _remoteRenderer,
          objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
        )
      : const SizedBox.shrink();

  @override
  Future<void> close() async {
    try {
      for (final t in _local?.getTracks() ?? const <MediaStreamTrack>[]) {
        await t.stop();
      }
      await _local?.dispose();
      await _pc?.close();
    } catch (_) {}
    _local = null;
    _pc = null;
    if (_renderersReady) {
      _localRenderer.srcObject = null;
      _remoteRenderer.srcObject = null;
      await _localRenderer.dispose();
      await _remoteRenderer.dispose();
      _renderersReady = false;
    }
  }
}

/// A fresh engine per call.
final callMediaEngineFactoryProvider = Provider<CallMediaEngine Function()>(
  (ref) => WebRtcCallMediaEngine.new,
);
