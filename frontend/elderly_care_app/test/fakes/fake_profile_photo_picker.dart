import 'dart:typed_data';

import 'package:elderly_care_app/features/profile/data/profile_photo_picker.dart';

/// A tiny valid PNG signature followed by filler — enough for the type check.
final fakePngBytes = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, ...List.filled(32, 7)]);

/// Returns [photoToReturn] (null = the user backed out) instead of opening the system picker.
class FakeProfilePhotoPicker extends ProfilePhotoPicker {
  FakeProfilePhotoPicker();

  PickedPhoto? photoToReturn = PickedPhoto(bytes: fakePngBytes, contentType: 'image/png');
  Object? errorToThrow;
  bool camera = true;
  final List<ProfilePhotoSource> requests = [];

  @override
  bool get supportsCamera => camera;

  @override
  Future<PickedPhoto?> pick(ProfilePhotoSource source) async {
    requests.add(source);
    if (errorToThrow != null) throw errorToThrow!;
    return photoToReturn;
  }
}
