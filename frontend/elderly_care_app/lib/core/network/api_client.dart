import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/app_config.dart';
import '../storage/token_storage.dart';
import 'auth_interceptor.dart';
import 'retry_interceptor.dart';

// Generous on purpose: the hosted backend (Render + Supabase) can take well over 10s on a slow
// or just-woken instance. Giving up early shows "could not reach the server" for an action the
// server then completes anyway (e.g. a delete that works after a refresh).
const _connectTimeout = Duration(seconds: 30);
const _receiveTimeout = Duration(seconds: 45);
const _sendTimeout = Duration(seconds: 30);

/// Bare HTTP client for the public auth endpoints (register/login/refresh/logout).
/// No interceptor: these calls never need — and must not wait on — an access token.
final authDioProvider = Provider<Dio>((ref) {
  return Dio(
    BaseOptions(baseUrl: AppConfig.apiBaseUrl, connectTimeout: _connectTimeout, receiveTimeout: _receiveTimeout, sendTimeout: _sendTimeout, headers: {'Accept': 'application/json'}),
  );
});

/// HTTP client for every authenticated endpoint. Attaches the access token and
/// transparently refreshes it once on a 401 (see AuthInterceptor).
final dioProvider = Provider<Dio>((ref) {
  final dio = Dio(
    BaseOptions(baseUrl: AppConfig.apiBaseUrl, connectTimeout: _connectTimeout, receiveTimeout: _receiveTimeout, sendTimeout: _sendTimeout, headers: {'Accept': 'application/json'}),
  );
  dio.interceptors.add(AuthInterceptor(ref.watch(tokenStorageProvider), AppConfig.apiBaseUrl));
  // Must come after AuthInterceptor so a retried request still carries a refreshed token.
  dio.interceptors.add(RetryInterceptor(dio));
  return dio;
});
