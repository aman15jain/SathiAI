import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

/// Limits that mirror the backend's (communication.attachments.ts), so a too-large file is
/// refused before a long upload instead of after it.
class ChatLimits {
  static const int mb = 1024 * 1024;
  static const int imageBytes = 10 * mb;
  static const int videoBytes = 25 * mb;
  static const int voiceBytes = 5 * mb;
  static const int fileBytes = 10 * mb;
  static const Duration maxVoice = Duration(minutes: 5);
  static const Duration maxVideo = Duration(minutes: 10);

  /// File types the backend accepts as a document.
  static const List<String> fileExtensions = [
    'pdf',
    'docx',
    'xlsx',
    'pptx',
    'txt',
    'jpg',
    'jpeg',
    'png',
    'webp',
    'gif',
  ];
}

/// A file chosen to send: its bytes and the name it had.
class PickedMedia {
  const PickedMedia({required this.bytes, required this.fileName});
  final Uint8List bytes;
  final String fileName;
}

/// Opens the system pickers for chat attachments. Behind a provider so tests can fake it.
class ChatMediaPicker {
  ChatMediaPicker([ImagePicker? picker]) : _picker = picker ?? ImagePicker();
  final ImagePicker _picker;

  /// Whether this device has a camera the picker can use (false on most desktops and the web).
  bool get supportsCamera {
    try {
      return _picker.supportsImageSource(ImageSource.camera);
    } catch (_) {
      return false;
    }
  }

  /// A photo, scaled down so it uploads quickly. Null when the user backs out.
  Future<PickedMedia?> pickPhoto({bool camera = false}) async {
    final file = await _picker.pickImage(
      source: camera ? ImageSource.camera : ImageSource.gallery,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 85,
    );
    return file == null ? null : _read(file);
  }

  Future<PickedMedia?> pickVideo({bool camera = false}) async {
    final file = await _picker.pickVideo(
      source: camera ? ImageSource.camera : ImageSource.gallery,
      maxDuration: ChatLimits.maxVideo,
    );
    return file == null ? null : _read(file);
  }

  /// A document (PDF, Office, text or image).
  Future<PickedMedia?> pickFile() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ChatLimits.fileExtensions,
    );
    if (files.isEmpty) return null;
    final f = files.first;
    return PickedMedia(bytes: await f.readAsBytes(), fileName: f.name);
  }

  Future<PickedMedia> _read(XFile file) async =>
      PickedMedia(bytes: await file.readAsBytes(), fileName: file.name);
}

final chatMediaPickerProvider = Provider<ChatMediaPicker>(
  (ref) => ChatMediaPicker(),
);

/// A finished voice note.
class RecordedVoice {
  const RecordedVoice({
    required this.bytes,
    required this.fileName,
    required this.duration,
  });
  final Uint8List bytes;
  final String fileName;
  final Duration duration;
}

/// Records voice messages from the microphone, only while the user holds the record button
/// open. Behind a provider so tests can fake it.
class VoiceNoteRecorder {
  AudioRecorder? _recorder;
  DateTime? _startedAt;
  String _fileName = 'voice.m4a';

  /// False when the microphone permission was refused.
  Future<bool> start() async {
    final recorder = _recorder ??= AudioRecorder();
    if (!await recorder.hasPermission()) return false;
    // AAC in an .m4a everywhere it is available; Chrome and Firefox record Opus in WebM.
    var encoder = AudioEncoder.aacLc;
    if (kIsWeb && !await recorder.isEncoderSupported(encoder)) {
      encoder = AudioEncoder.opus;
    }
    _fileName = encoder == AudioEncoder.opus ? 'voice.webm' : 'voice.m4a';
    final path = kIsWeb
        ? _fileName
        : '${(await getTemporaryDirectory()).path}/sathi-voice-${DateTime.now().millisecondsSinceEpoch}.${_fileName.split('.').last}';
    await recorder.start(
      RecordConfig(encoder: encoder, numChannels: 1, bitRate: 64000),
      path: path,
    );
    _startedAt = DateTime.now();
    return true;
  }

  /// Stops and returns the recording (null when nothing was recorded).
  Future<RecordedVoice?> stop() async {
    final recorder = _recorder;
    final started = _startedAt;
    _startedAt = null;
    if (recorder == null || started == null) return null;
    final path = await recorder.stop();
    if (path == null) return null;
    final bytes = await XFile(path).readAsBytes();
    if (bytes.isEmpty) return null;
    return RecordedVoice(
      bytes: bytes,
      fileName: _fileName,
      duration: DateTime.now().difference(started),
    );
  }

  Future<void> cancel() async {
    _startedAt = null;
    await _recorder?.cancel();
  }

  Future<void> dispose() async {
    final r = _recorder;
    _recorder = null;
    await r?.dispose();
  }
}

final voiceNoteRecorderProvider = Provider.autoDispose<VoiceNoteRecorder>((ref) {
  final recorder = VoiceNoteRecorder();
  ref.onDispose(() => unawaited(recorder.dispose()));
  return recorder;
});
