import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

enum ProfilePhotoSource { gallery, camera }

/// A photo ready to upload: the bytes and the image type they really are.
class PickedPhoto {
  const PickedPhoto({required this.bytes, required this.contentType});
  final Uint8List bytes;
  final String contentType;
}

/// The picked file is not a JPEG, PNG or WebP image (the only types the backend stores).
class UnsupportedPhotoException implements Exception {
  const UnsupportedPhotoException();
}

/// The image type of [bytes] by their signature, mirroring the backend's check
/// (users.service.ts detectPhotoType), or null for anything else.
String? profilePhotoContentType(Uint8List bytes) {
  if (bytes.length >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) return 'image/jpeg';
  const png = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  if (bytes.length >= 8 && Iterable<int>.generate(8).every((i) => bytes[i] == png[i])) return 'image/png';
  if (bytes.length >= 12 && String.fromCharCodes(bytes.sublist(0, 4)) == 'RIFF' && String.fromCharCodes(bytes.sublist(8, 12)) == 'WEBP') {
    return 'image/webp';
  }
  return null;
}

/// Picks a profile photo from the gallery or camera, already resized so the upload stays small
/// (~720px, well under the backend's 2 MB cap). Behind a provider so tests can fake it.
class ProfilePhotoPicker {
  ProfilePhotoPicker([ImagePicker? picker]) : _picker = picker ?? ImagePicker();

  final ImagePicker _picker;

  /// Whether this device can take a photo with a camera (false on most desktops and the web).
  bool get supportsCamera {
    try {
      return _picker.supportsImageSource(ImageSource.camera);
    } catch (_) {
      return false;
    }
  }

  /// Null when the user backs out without choosing.
  Future<PickedPhoto?> pick(ProfilePhotoSource source) async {
    final file = await _picker.pickImage(
      source: source == ProfilePhotoSource.camera ? ImageSource.camera : ImageSource.gallery,
      maxWidth: 720,
      maxHeight: 720,
      imageQuality: 85,
      preferredCameraDevice: CameraDevice.front,
    );
    if (file == null) return null;
    final bytes = await file.readAsBytes();
    final type = profilePhotoContentType(bytes);
    if (type == null) throw const UnsupportedPhotoException();
    return PickedPhoto(bytes: bytes, contentType: type);
  }
}

final profilePhotoPickerProvider = Provider<ProfilePhotoPicker>((ref) => ProfilePhotoPicker());
