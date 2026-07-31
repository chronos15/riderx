import 'dart:async';
import 'dart:convert';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../core/config/app_env.dart';
import '../core/config/firebase_options.dart';
import 'supabase_service.dart';


const _scheduledKeepAction = 'scheduled_keep';
const _scheduledCancelAction = 'scheduled_cancel';

Map<String, dynamic> _decodeNotificationPayload(String? payload) {
  if (payload == null || payload.trim().isEmpty) return <String, dynamic>{};
  try {
    final decoded = jsonDecode(payload);
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
  } catch (_) {}
  return <String, dynamic>{'payload': payload};
}

NotificationDetails _scheduledNotificationDetails({bool sound = true}) {
  return NotificationDetails(
    android: AndroidNotificationDetails(
      'ride_updates',
      'Atualizações da corrida',
      channelDescription: 'Aceite, chegada, início, cancelamento e finalização',
      importance: Importance.max,
      priority: Priority.high,
      icon: '@mipmap/ic_launcher',
      playSound: sound,
      actions: const <AndroidNotificationAction>[
        AndroidNotificationAction(
          _scheduledKeepAction,
          'Sim',
          showsUserInterface: true,
          cancelNotification: true,
        ),
        AndroidNotificationAction(
          _scheduledCancelAction,
          'Não',
          showsUserInterface: true,
          cancelNotification: true,
        ),
      ],
    ),
    iOS: DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: sound,
    ),
  );
}

Future<void> _showScheduledRemoteMessage(
  FlutterLocalNotificationsPlugin local,
  RemoteMessage message, {
  bool sound = true,
}) async {
  final data = Map<String, dynamic>.from(message.data);
  final title = message.notification?.title ?? data['title']?.toString() ??
      'Sua viagem está próxima';
  final body = message.notification?.body ?? data['body']?.toString() ??
      'Manter agenda? Escolha Sim ou Não.';
  await local.show(
    (message.messageId ?? 'schedule:${data['ride_request_id'] ?? DateTime.now().microsecondsSinceEpoch}').hashCode,
    title,
    body,
    _scheduledNotificationDetails(sound: sound),
    payload: jsonEncode(data),
  );
}

@pragma('vm:entry-point')
Future<void> riderXClientFirebaseBackgroundHandler(RemoteMessage message) async {
  if (!['scheduled_ride_confirmation', 'scheduled_ride_confirmation_required']
      .contains(message.data['event_type'])) return;
  WidgetsFlutterBinding.ensureInitialized();
  if (Firebase.apps.isEmpty) {
    if (DefaultFirebaseOptions.currentPlatform.appId.isNotEmpty) {
      await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
    } else {
      await Firebase.initializeApp();
    }
  }
  final local = FlutterLocalNotificationsPlugin();
  const android = AndroidInitializationSettings('@mipmap/ic_launcher');
  const darwin = DarwinInitializationSettings(
    requestAlertPermission: false,
    requestBadgePermission: false,
    requestSoundPermission: false,
  );
  await local.initialize(
    const InitializationSettings(android: android, iOS: darwin, macOS: darwin),
  );
  await _showScheduledRemoteMessage(local, message);
}

class NotificationService {
  NotificationService._();
  static final instance = NotificationService._();

  final _local = FlutterLocalNotificationsPlugin();
  final _openedController = StreamController<Map<String, dynamic>>.broadcast();
  StreamSubscription<AuthState>? _authSubscription;
  StreamSubscription<String>? _tokenSubscription;
  StreamSubscription<RemoteMessage>? _messageSubscription;
  StreamSubscription<RemoteMessage>? _openedSubscription;
  String _appType = 'client';
  String? _currentToken;
  Map<String, dynamic>? _pendingOpen;
  bool _initialized = false;
  bool _soundEnabled = true;
  bool available = false;
  String? initializationError;

  Stream<Map<String, dynamic>> get openedNotifications => _openedController.stream;
  Map<String, dynamic>? takePendingOpen() {
    final value = _pendingOpen;
    _pendingOpen = null;
    return value;
  }

  Future<void> initialize({required String appType}) async {
    if (_initialized) return;
    _initialized = true;
    _appType = appType;
    try {
      if (Firebase.apps.isEmpty) {
        if (DefaultFirebaseOptions.currentPlatform.appId.isNotEmpty) {
          await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
        } else {
          await Firebase.initializeApp();
        }
      }
      await _configureLocalNotifications();
      await FirebaseMessaging.instance.setForegroundNotificationPresentationOptions(alert: false, badge: true, sound: false);
      _messageSubscription = FirebaseMessaging.onMessage.listen(_showForegroundMessage);
      _openedSubscription = FirebaseMessaging.onMessageOpenedApp.listen((message) => _openedController.add(message.data));
      _tokenSubscription = FirebaseMessaging.instance.onTokenRefresh.listen(_registerToken);
      _authSubscription = SupabaseService.client.auth.onAuthStateChange.listen((state) {
        if (state.session != null) unawaited(requestPermissionAndSync());
      });
      final initial = await FirebaseMessaging.instance.getInitialMessage();
      if (initial != null) _pendingOpen = initial.data;
      available = true;
      if (SupabaseService.client.auth.currentSession != null) await requestPermissionAndSync();
    } catch (error) {
      initializationError = error.toString();
      available = false;
      debugPrint('Push indisponível: $error');
    }
  }

  Future<void> _configureLocalNotifications() async {
    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    const darwin = DarwinInitializationSettings(requestAlertPermission: false, requestBadgePermission: false, requestSoundPermission: false);
    await _local.initialize(
      const InitializationSettings(android: android, iOS: darwin, macOS: darwin),
      onDidReceiveNotificationResponse: (response) {
        final data = _decodeNotificationPayload(response.payload);
        if (response.actionId?.isNotEmpty == true) {
          data['action_id'] = response.actionId;
        }
        if (data.isNotEmpty) _openedController.add(data);
      },
    );
    final launch = await _local.getNotificationAppLaunchDetails();
    final launchResponse = launch?.notificationResponse;
    if (launch?.didNotificationLaunchApp == true && launchResponse != null) {
      final data = _decodeNotificationPayload(launchResponse.payload);
      if (launchResponse.actionId?.isNotEmpty == true) {
        data['action_id'] = launchResponse.actionId;
      }
      if (data.isNotEmpty) _pendingOpen = data;
    }
    final androidPlugin = _local.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    await androidPlugin?.createNotificationChannel(const AndroidNotificationChannel(
      'ride_calls', 'Chamadas de corrida', description: 'Novas solicitações de corrida', importance: Importance.max,
      playSound: true, enableVibration: true,
    ));
    await androidPlugin?.createNotificationChannel(const AndroidNotificationChannel(
      'ride_updates', 'Atualizações da corrida', description: 'Aceite, chegada, início, cancelamento e finalização', importance: Importance.high,
    ));
    await androidPlugin?.createNotificationChannel(const AndroidNotificationChannel(
      'account_updates', 'Conta e documentos', description: 'Aprovações e atualizações da conta', importance: Importance.defaultImportance,
    ));
  }

  Future<void> _showForegroundMessage(RemoteMessage message) async {
    if (['scheduled_ride_confirmation', 'scheduled_ride_confirmation_required']
        .contains(message.data['event_type'])) {
      await _showScheduledRemoteMessage(
        _local,
        message,
        sound: _soundEnabled,
      );
      return;
    }
    final notification = message.notification;
    final title = notification?.title ?? message.data['title']?.toString();
    final body = notification?.body ?? message.data['body']?.toString();
    if (title == null && body == null) return;
    final channelId = message.data['channel_id']?.toString() ?? 'ride_updates';
    await _local.show(
      (message.messageId ?? DateTime.now().microsecondsSinceEpoch.toString()).hashCode,
      title,
      body,
      NotificationDetails(
        android: AndroidNotificationDetails(
          channelId,
          channelId == 'ride_calls' ? 'Chamadas de corrida' : 'Atualizações',
          importance: channelId == 'ride_calls' ? Importance.max : Importance.high,
          priority: Priority.high,
          icon: '@mipmap/ic_launcher',
          playSound: _soundEnabled,
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: _soundEnabled,
        ),
      ),
      payload: jsonEncode(message.data),
    );
  }

  Future<NotificationSettings?> requestPermissionAndSync() async {
    if (!available) return null;
    final settings = await FirebaseMessaging.instance.requestPermission(alert: true, badge: true, sound: true, provisional: false);
    if (settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional) {
      final vapidKey = AppEnv.firebaseVapidKey.trim();
      try {
        final token = await FirebaseMessaging.instance.getToken(vapidKey: vapidKey.isEmpty ? null : vapidKey);
        if (token != null) await _registerToken(token);
      } catch (error) {
        debugPrint('Token FCM ainda indisponível: $error');
      }
      try { await preferences(); } catch (error) { debugPrint('Preferências push indisponíveis: $error'); }
    }
    return settings;
  }

  Future<void> _registerToken(String token) async {
    if (SupabaseService.client.auth.currentUser == null) return;
    try {
      await SupabaseService.client.rpc('register_push_token_rpc', params: {
        'p_token': token,
        'p_app_type': _appType,
        'p_platform': _platformName,
      });
      _currentToken = token;
    } catch (error) { debugPrint('Falha ao registrar token FCM: $error'); }
  }

  Future<Map<String, dynamic>> preferences() async {
    final response = await SupabaseService.client.rpc('get_notification_preferences_rpc', params: {'p_app_type': _appType});
    final value = Map<String, dynamic>.from((response ?? {}) as Map);
    _soundEnabled = value['sound_enabled'] != false;
    return value;
  }

  Future<Map<String, dynamic>> savePreferences({
    required bool notificationsEnabled,
    required bool rideUpdatesEnabled,
    required bool rideOffersEnabled,
    required bool accountEnabled,
    required bool soundEnabled,
  }) async {
    final response = await SupabaseService.client.rpc('save_notification_preferences_rpc', params: {
      'p_app_type': _appType,
      'p_notifications_enabled': notificationsEnabled,
      'p_ride_updates_enabled': rideUpdatesEnabled,
      'p_ride_offers_enabled': rideOffersEnabled,
      'p_account_enabled': accountEnabled,
      'p_sound_enabled': soundEnabled,
    });
    if (notificationsEnabled) await requestPermissionAndSync();
    _soundEnabled = soundEnabled;
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }

  Future<void> unregisterBeforeSignOut() async {
    if (_currentToken == null || SupabaseService.client.auth.currentUser == null) return;
    try {
      await SupabaseService.client.rpc('unregister_push_token_rpc', params: {'p_token': _currentToken});
    } catch (_) { /* logout continua mesmo sem rede */ }
  }

  Future<Map<String, dynamic>> sendTest() async {
    await requestPermissionAndSync();
    final response = await SupabaseService.client.functions.invoke('test_push', body: {'app_type': _appType});
    final data = response.data is Map ? Map<String, dynamic>.from(response.data as Map) : <String, dynamic>{'error': response.data?.toString()};
    if (response.status < 200 || response.status >= 300 || data['error'] != null) throw Exception(data['error'] ?? 'Não foi possível enviar o teste.');
    return data;
  }

  String get _platformName {
    if (kIsWeb) return 'web';
    switch (defaultTargetPlatform) {
      case TargetPlatform.android: return 'android';
      case TargetPlatform.iOS: return 'ios';
      case TargetPlatform.macOS: return 'macos';
      case TargetPlatform.windows: return 'windows';
      case TargetPlatform.linux: return 'linux';
      default: return 'unknown';
    }
  }
}
