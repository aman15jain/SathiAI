import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:elderly_care_app/core/storage/token_storage.dart';
import 'package:elderly_care_app/features/auth/data/auth_repository.dart';
import 'package:elderly_care_app/features/auth/domain/app_user.dart';

/// Extends the real repository (rather than implementing an interface) and overrides
/// every method that would otherwise touch the network, so the unused Dio instances
/// passed to `super` are never actually invoked.
class FakeAuthRepository extends AuthRepository {
  FakeAuthRepository(this._tokenStorage) : super(Dio(), Dio(), _tokenStorage);

  final TokenStorage _tokenStorage;
  AppUser userToReturn = const AppUser(id: 'u1', email: 'elder@example.com', role: AppRole.elder, preferredLanguage: 'en', fullName: 'Rose');
  Object? errorToThrow;

  @override
  Future<void> login({required String email, required String password}) async {
    if (errorToThrow != null) throw errorToThrow!;
    await _tokenStorage.save(accessToken: 'fake-access', refreshToken: 'fake-refresh');
  }

  @override
  Future<void> register({required String email, required String password, required AppRole role, required String fullName}) async {
    if (errorToThrow != null) throw errorToThrow!;
    await _tokenStorage.save(accessToken: 'fake-access', refreshToken: 'fake-refresh');
  }

  /// Simulates a slow server on logout (the real call can wait up to ~16s on a bad network).
  Duration logoutDelay = Duration.zero;

  /// Simulates clearing local storage failing during logout.
  Object? logoutError;

  @override
  Future<void> logout() async {
    if (logoutDelay > Duration.zero) await Future<void>.delayed(logoutDelay);
    if (logoutError != null) throw logoutError!;
    await _tokenStorage.clear();
  }

  @override
  Future<AppUser> fetchProfile() async => userToReturn;

  /// Every Edit Profile call, in order (what the screen sent).
  final List<({String? fullName, String? phone, String? preferredLanguage})> profileUpdates = [];

  @override
  Future<AppUser> updateProfile({String? fullName, String? phone, String? preferredLanguage}) async {
    if (errorToThrow != null) throw errorToThrow!;
    profileUpdates.add((fullName: fullName, phone: phone, preferredLanguage: preferredLanguage));
    userToReturn = userToReturn.copyWith(
      fullName: fullName,
      phone: phone == null || phone.isEmpty ? null : phone,
      clearPhone: phone != null && phone.isEmpty,
      preferredLanguage: preferredLanguage,
    );
    return userToReturn;
  }

  @override
  Future<bool> updateNotificationPreferences({required bool notifyOnMissedDose}) async {
    userToReturn = AppUser(
      id: userToReturn.id,
      email: userToReturn.email,
      role: userToReturn.role,
      preferredLanguage: userToReturn.preferredLanguage,
      fullName: userToReturn.fullName,
      notifyOnMissedDose: notifyOnMissedDose,
    );
    return notifyOnMissedDose;
  }

  /// The stored profile photo (what GET /api/users/me/photo would return).
  Uint8List? photo;

  /// Every photo upload, in order (bytes length and content type sent).
  final List<({int length, String contentType})> photoUploads = [];
  int photoDeletes = 0;

  AppUser _withPhotoAt(DateTime? at) => AppUser(
    id: userToReturn.id,
    email: userToReturn.email,
    role: userToReturn.role,
    preferredLanguage: userToReturn.preferredLanguage,
    fullName: userToReturn.fullName,
    phone: userToReturn.phone,
    notifyOnMissedDose: userToReturn.notifyOnMissedDose,
    memberSince: userToReturn.memberSince,
    photoUpdatedAt: at,
  );

  @override
  Future<Uint8List?> fetchProfilePhoto() async => photo;

  @override
  Future<AppUser> uploadProfilePhoto(Uint8List bytes, {required String contentType}) async {
    if (errorToThrow != null) throw errorToThrow!;
    photoUploads.add((length: bytes.length, contentType: contentType));
    photo = bytes;
    return userToReturn = _withPhotoAt(DateTime.now());
  }

  @override
  Future<AppUser> deleteProfilePhoto() async {
    if (errorToThrow != null) throw errorToThrow!;
    photoDeletes++;
    photo = null;
    return userToReturn = _withPhotoAt(null);
  }
}
