import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/token_storage.dart';
import '../../notifications/data/push_service.dart';
import '../data/auth_repository.dart';
import '../domain/app_user.dart';

sealed class AuthState {
  const AuthState();
}

/// Checking for a stored session at app start. The splash screen is shown for this.
class AuthBootstrapping extends AuthState {
  const AuthBootstrapping();
}

class AuthUnauthenticated extends AuthState {
  const AuthUnauthenticated();
}

class AuthAuthenticated extends AuthState {
  const AuthAuthenticated(this.user);
  final AppUser user;
}

/// The single source of truth for "who is signed in". Screens call [login]/[register]/
/// [logout] and await them; the router's `redirect` reads [state] to decide where the
/// user is allowed to be. See core/router/app_router.dart.
class AuthController extends Notifier<AuthState> {
  late final AuthRepository _repo;
  late final TokenStorage _tokenStorage;

  @override
  AuthState build() {
    _repo = ref.watch(authRepositoryProvider);
    _tokenStorage = ref.watch(tokenStorageProvider);
    unawaited(_bootstrap());
    return const AuthBootstrapping();
  }

  Future<void> _bootstrap() async {
    await _tokenStorage.hydrate();
    if (!_tokenStorage.isAuthenticated.value) {
      state = const AuthUnauthenticated();
      return;
    }
    try {
      final user = await _repo.fetchProfile();
      state = AuthAuthenticated(user);
    } catch (_) {
      // Stored refresh token is gone/invalid server-side; start fresh.
      await _tokenStorage.clear();
      state = const AuthUnauthenticated();
    }
  }

  Future<void> login({required String email, required String password}) async {
    await _repo.login(email: email, password: password);
    state = AuthAuthenticated(await _repo.fetchProfile());
  }

  Future<void> register({required String email, required String password, required AppRole role, required String fullName}) async {
    await _repo.register(email: email, password: password, role: role, fullName: fullName);
    state = AuthAuthenticated(await _repo.fetchProfile());
  }

  Future<void> logout() async {
    try {
      // Needs the session, so it runs first; never blocks sign-out if it fails.
      await ref.read(pushServiceProvider).unregister().timeout(const Duration(seconds: 4), onTimeout: () {});
      await _repo.logout();
    } finally {
      // Always end up signed out locally, even if clearing secure storage throws.
      state = const AuthUnauthenticated();
    }
  }

  /// Re-fetches the profile after a change made elsewhere (e.g. notification preferences)
  /// so every screen reading [authControllerProvider] sees the new value immediately.
  Future<void> refreshProfile() async {
    state = AuthAuthenticated(await _repo.fetchProfile());
  }

  /// Saves Edit Profile / language changes and switches the app to the saved profile, so a
  /// new language applies everywhere at once.
  Future<void> updateProfile({String? fullName, String? phone, String? preferredLanguage}) async {
    state = AuthAuthenticated(await _repo.updateProfile(fullName: fullName, phone: phone, preferredLanguage: preferredLanguage));
  }

  /// Uploads a new profile photo; every screen showing the photo refreshes from the saved profile.
  Future<void> updateProfilePhoto(Uint8List bytes, {required String contentType}) async {
    state = AuthAuthenticated(await _repo.uploadProfilePhoto(bytes, contentType: contentType));
  }

  /// Removes the profile photo.
  Future<void> removeProfilePhoto() async {
    state = AuthAuthenticated(await _repo.deleteProfilePhoto());
  }
}

final authControllerProvider = NotifierProvider<AuthController, AuthState>(AuthController.new);
