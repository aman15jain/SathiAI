import 'dart:async';

import 'package:dio/dio.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';

/// Two Android channels: `urgent_alerts` (calls, SOS, missed doses, medicine due) rings and pops up;
/// `reminders` is the quiet default. The backend picks the channel (see fcmPushSender.ts).
const _urgentChannel = AndroidNotificationChannel(
  'urgent_alerts',
  'Urgent alerts',
  description: 'Medicine reminders, incoming calls and emergency alerts',
  importance: Importance.max,
);
const _remindersChannel = AndroidNotificationChannel(
  'reminders',
  'Reminders',
  description: 'General notifications',
  importance: Importance.defaultImportance,
);

final _local = FlutterLocalNotificationsPlugin();

/// Background/terminated handler. Must be top-level. With a `notification` block in the FCM
/// message, Android shows it itself, so there is nothing to do here.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {}

/// Firebase push. Everything here is best effort: if Firebase is not configured for this build
/// (no google-services.json) or permission is denied, the app keeps working with in-app
/// notifications only.
class PushService {
  PushService(this._dio);
  final Dio _dio;

  bool _initialised = false;
  bool _available = false;
  String? _token;
  StreamSubscription<String>? _refreshSub;
  StreamSubscription<RemoteMessage>? _foregroundSub;

  /// Call once at startup (before runApp).
  Future<void> init() async {
    if (_initialised) return;
    _initialised = true;
    if (kIsWeb) return;
    try {
      await Firebase.initializeApp();
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
      await _local.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        ),
      );
      final android = _local
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      await android?.createNotificationChannel(_urgentChannel);
      await android?.createNotificationChannel(_remindersChannel);
      _available = true;
    } catch (e) {
      debugPrint('Push disabled (Firebase not configured): $e');
    }
  }

  /// Call after login: asks permission, registers this phone's token with the backend, and
  /// shows pushes that arrive while the app is open (Android does not do that by itself).
  Future<void> register() async {
    if (!_available) return;
    try {
      final messaging = FirebaseMessaging.instance;
      await messaging.requestPermission();
      await _local
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.requestNotificationsPermission();
      // Still the working token API; newer firebase_messaging deprecates it in favour of register().
      // ignore: deprecated_member_use
      _token = await messaging.getToken();
      if (_token != null) await _send(_token!);
      await _refreshSub?.cancel();
      // Still the working token API; newer firebase_messaging deprecates it in favour of register().
      // ignore: deprecated_member_use
      _refreshSub = messaging.onTokenRefresh.listen(_send);
      await _foregroundSub?.cancel();
      _foregroundSub = FirebaseMessaging.onMessage.listen(_showForeground);
    } catch (e) {
      debugPrint('Push registration failed: $e');
    }
  }

  /// Call BEFORE logging out (it needs the session): stops this phone receiving the old user's alerts.
  Future<void> unregister() async {
    final token = _token;
    await _refreshSub?.cancel();
    await _foregroundSub?.cancel();
    _refreshSub = null;
    _foregroundSub = null;
    if (!_available || token == null) return;
    try {
      await _dio.delete<void>(
        '/api/notifications/devices',
        data: {'token': token},
      );
    } catch (e) {
      debugPrint('Push unregister failed: $e');
    }
  }

  Future<void> _send(String token) => _dio.post<void>(
    '/api/notifications/devices',
    data: {'token': token, 'platform': 'android'},
  );

  Future<void> _showForeground(RemoteMessage message) async {
    final n = message.notification;
    if (n == null) return;
    final urgent = message.notification?.android?.channelId == 'urgent_alerts';
    final channel = urgent ? _urgentChannel : _remindersChannel;
    await _local.show(
      id: message.hashCode,
      title: n.title,
      body: n.body,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          channel.id,
          channel.name,
          channelDescription: channel.description,
          importance: channel.importance,
          priority: urgent ? Priority.max : Priority.defaultPriority,
        ),
      ),
    );
  }
}

final pushServiceProvider = Provider<PushService>(
  (ref) => PushService(ref.watch(dioProvider)),
);
