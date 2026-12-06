import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/application/auth_controller.dart';
import '../../auth/data/auth_repository.dart';

/// The signed-in user's profile photo bytes, or null when they have none. Re-fetched only when
/// the account or its `photoUpdatedAt` changes (an upload, a removal, a different sign-in), so
/// unrelated profile edits never re-download the image.
final profilePhotoProvider = FutureProvider.autoDispose<Uint8List?>((ref) async {
  final key = ref.watch(authControllerProvider.select((s) => s is AuthAuthenticated ? (id: s.user.id, photoAt: s.user.photoUpdatedAt) : null));
  if (key == null || key.photoAt == null) return null;
  return ref.watch(authRepositoryProvider).fetchProfilePhoto();
});
