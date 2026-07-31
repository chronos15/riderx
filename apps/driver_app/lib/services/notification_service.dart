import 'dart:async';
import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/config/app_env.dart';
import '../core/config/firebase_options.dart';
import 'supabase_service.dart';

class NotificationService {
  NotificationService._();

  static final instance = NotificationService._();
  static const _nativeRideOfferChannel = MethodChannel(
    'riderx/ride_offer_notifications',
  );

  final _local = FlutterLocalNotificationsPlugin();
  final _openedController = StreamController<Map<String, dynamic>>.broadcast();
  StreamSubscription<AuthState>? _authSubscription;
  StreamSubscription<String>? _tokenSubscription;
  StreamSubscription<RemoteMessage>? _messageSubscription;
  StreamSubscription<RemoteMessage>? _openedSubscription;
  String _appType = 'driver';
  String? _currentToken;
  Map<String, dynamic>? _pendingOpen;
  bool _initialized = false;
  bool _soundEnabled = true;
  bool available = false;
  String? initializationError;

  Stream<Map<String, dynamic>> get openedNotifications =>
      _openedController.stream;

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
          await Firebase.initializeApp(
            options: DefaultFirebaseOptions.currentPlatform,
          );
        } else {
          await Firebase.initializeApp();
        }
      }

      await _configureLocalNotifications();
      await _configureNativeRideOfferBridge();
      await FirebaseMessaging.instance.setForegroundNotificationPresentationOptions(
        alert: false,
        badge: true,
        sound: false,
      );
      _messageSubscription = FirebaseMessaging.onMessage.listen(
        _showForegroundMessage,
      );
      _openedSubscription = FirebaseMessaging.onMessageOpenedApp.listen(
        (message) => _openedController.add(message.data),
      );
      _tokenSubscription = FirebaseMessaging.instance.onTokenRefresh.listen(
        _registerToken,
      );
      _authSubscription =
          SupabaseService.client.auth.onAuthStateChange.listen((state) {
        if (state.session != null) unawaited(requestPermissionAndSync());
      });

      final initial = await FirebaseMessaging.instance.getInitialMessage();
      if (initial != null) _pendingOpen ??= initial.data;

      available = true;
      if (SupabaseService.client.auth.currentSession != null) {
        await requestPermissionAndSync();
      }
    } catch (error) {
      initializationError = error.toString();
      available = false;
      debugPrint('Push indisponível: $error');
    }
  }

  Future<void> _configureNativeRideOfferBridge() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;

    _nativeRideOfferChannel.setMethodCallHandler((call) async {
      if (call.method != 'rideOfferAction') return;
      final data = _mapFromUnknown(call.arguments);
      if (data.isEmpty) return;
      _openedController.add(data);
      await _nativeRideOfferChannel.invokeMethod<void>('clearPendingAction');
    });

    final pending = await _nativeRideOfferChannel
        .invokeMapMethod<String, dynamic>('consumePendingAction');
    if (pending != null && pending.isNotEmpty) {
      _pendingOpen = Map<String, dynamic>.from(pending);
    }
  }

  Future<void> _configureLocalNotifications() async {
    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    const darwin = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    await _local.initialize(
      const InitializationSettings(
        android: android,
        iOS: darwin,
        macOS: darwin,
      ),
      onDidReceiveNotificationResponse: _handleLocalNotificationResponse,
    );

    final launch = await _local.getNotificationAppLaunchDetails();
    final response = launch?.notificationResponse;
    if (launch?.didNotificationLaunchApp == true && response != null) {
      _pendingOpen = _dataFromNotificationResponse(response);
    }

    final plugin = _local.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await plugin?.createNotificationChannel(
      const AndroidNotificationChannel(
        'ride_calls',
        'Chamadas de corrida',
        description: 'Novas solicitações de corrida',
        importance: Importance.max,
        playSound: true,
        enableVibration: true,
      ),
    );
    await plugin?.createNotificationChannel(
      const AndroidNotificationChannel(
        'ride_updates',
        'Atualizações da corrida',
        description: 'Aceite, chegada, início, cancelamento e finalização',
        importance: Importance.high,
      ),
    );
    await plugin?.createNotificationChannel(
      const AndroidNotificationChannel(
        'account_updates',
        'Conta e documentos',
        description: 'Aprovações e atualizações da conta',
        importance: Importance.defaultImportance,
      ),
    );
  }

  void _handleLocalNotificationResponse(NotificationResponse response) {
    _openedController.add(_dataFromNotificationResponse(response));
  }

  Map<String, dynamic> _dataFromNotificationResponse(
    NotificationResponse response,
  ) {
    final payload = response.payload?.trim();
    final data = <String, dynamic>{};
    if (payload != null && payload.isNotEmpty) {
      try {
        final decoded = jsonDecode(payload);
        if (decoded is Map) data.addAll(Map<String, dynamic>.from(decoded));
      } catch (_) {
        data['payload'] = payload;
      }
    }
    if (response.actionId?.isNotEmpty == true) {
      data['notification_action'] = response.actionId;
    }
    return data;
  }

  Future<void> _showForegroundMessage(RemoteMessage message) async {
    final channelId = message.data['channel_id']?.toString() ?? 'ride_updates';
    final isNativeAndroidRideOffer = !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android &&
        (message.data['event_type'] == 'ride_offer_created' ||
            message.data['screen'] == 'ride_offer');

    // No Android, RiderXFirebaseMessagingService já mostrou a chamada com
    // prioridade máxima e ações nativas. Evita uma segunda notificação.
    if (isNativeAndroidRideOffer) return;

    final title = message.notification?.title ?? message.data['title']?.toString();
    final body = message.notification?.body ?? message.data['body']?.toString();
    if (title == null && body == null) return;

    await _local.show(
      (message.messageId ??
              DateTime.now().microsecondsSinceEpoch.toString())
          .hashCode,
      title,
      body,
      NotificationDetails(
        android: AndroidNotificationDetails(
          channelId,
          channelId == 'ride_calls'
              ? 'Chamadas de corrida'
              : 'Atualizações',
          importance:
              channelId == 'ride_calls' ? Importance.max : Importance.high,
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

  Future<void> showRideOfferInFreeDrive(
    Map<String, dynamic> offer,
  ) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;

    final request = _mapFromUnknown(offer['ride_requests']);
    final offerId = offer['id']?.toString().trim() ?? '';
    if (offerId.isEmpty) return;

    final data = <String, dynamic>{
      'ride_offer_id': offerId,
      'ride_request_id':
          offer['ride_request_id']?.toString() ?? request['id']?.toString(),
      'title': 'Nova corrida próxima',
      'body': request['passenger_name']?.toString().trim().isNotEmpty == true
          ? 'Buscar ${request['passenger_name']}. Confira a rota.'
          : 'Confira a rota antes de responder.',
      'passenger_name': request['passenger_name']?.toString(),
      'passenger_phone': request['passenger_phone']?.toString(),
      'pickup_address': request['pickup_address']?.toString(),
      'destination_address': request['destination_address']?.toString(),
      'estimated_price': request['estimated_price']?.toString(),
      'estimated_distance_km':
          request['estimated_distance_km']?.toString(),
      'estimated_duration_min':
          request['estimated_duration_min']?.toString(),
      'distance_to_pickup_km': offer['distance_to_pickup_km']?.toString(),
      'visible_duration_seconds':
          (offer['visible_duration_seconds'] ?? offer['visible_seconds'])
              ?.toString(),
    }..removeWhere(
        (_, value) => value == null || value.toString().trim().isEmpty,
      );

    try {
      await _nativeRideOfferChannel.invokeMethod<void>(
        'showOfferInFreeDrive',
        data,
      );
    } catch (error) {
      debugPrint('Não foi possível exibir a chamada no Free Drive: $error');
    }
  }

  Future<void> cancelRideOffer(String offerId) async {
    if (offerId.trim().isEmpty) return;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        await _nativeRideOfferChannel.invokeMethod<void>(
          'cancelOfferNotification',
          <String, dynamic>{'ride_offer_id': offerId},
        );
      } catch (error) {
        debugPrint('Não foi possível remover a notificação da chamada: $error');
      }
    }
  }

  Future<NotificationSettings?> requestPermissionAndSync() async {
    if (!available) return null;
    final settings = await FirebaseMessaging.instance.requestPermission(
      alert: true,
      badge: true,
      sound: true,
      provisional: false,
    );
    if (settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional) {
      final vapidKey = AppEnv.firebaseVapidKey.trim();
      try {
        final token = await FirebaseMessaging.instance.getToken(
          vapidKey: vapidKey.isEmpty ? null : vapidKey,
        );
        if (token != null) await _registerToken(token);
      } catch (error) {
        debugPrint('Token FCM ainda indisponível: $error');
      }
      try {
        await preferences();
      } catch (error) {
        debugPrint('Preferências push indisponíveis: $error');
      }
    }
    return settings;
  }

  Future<void> _registerToken(String token) async {
    if (SupabaseService.client.auth.currentUser == null) return;
    try {
      await SupabaseService.client.rpc(
        'register_push_token_rpc',
        params: {
          'p_token': token,
          'p_app_type': _appType,
          'p_platform': _platformName,
        },
      );
      _currentToken = token;
    } catch (error) {
      debugPrint('Falha ao registrar token FCM: $error');
    }
  }

  Future<Map<String, dynamic>> preferences() async {
    final response = await SupabaseService.client.rpc(
      'get_notification_preferences_rpc',
      params: {'p_app_type': _appType},
    );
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
    final response = await SupabaseService.client.rpc(
      'save_notification_preferences_rpc',
      params: {
        'p_app_type': _appType,
        'p_notifications_enabled': notificationsEnabled,
        'p_ride_updates_enabled': rideUpdatesEnabled,
        'p_ride_offers_enabled': rideOffersEnabled,
        'p_account_enabled': accountEnabled,
        'p_sound_enabled': soundEnabled,
      },
    );
    if (notificationsEnabled) await requestPermissionAndSync();
    _soundEnabled = soundEnabled;
    return Map<String, dynamic>.from((response ?? {}) as Map);
  }

  Future<void> unregisterBeforeSignOut() async {
    if (_currentToken == null ||
        SupabaseService.client.auth.currentUser == null) {
      return;
    }
    try {
      await SupabaseService.client.rpc(
        'unregister_push_token_rpc',
        params: {'p_token': _currentToken},
      );
    } catch (_) {
      // Logout não pode ser bloqueado por falha na remoção do token.
    }
  }

  Future<Map<String, dynamic>> sendTest() async {
    await requestPermissionAndSync();
    final response = await SupabaseService.client.functions.invoke(
      'test_push',
      body: {'app_type': _appType},
    );
    final data = response.data is Map
        ? Map<String, dynamic>.from(response.data as Map)
        : <String, dynamic>{'error': response.data?.toString()};
    if (response.status < 200 ||
        response.status >= 300 ||
        data['error'] != null) {
      throw Exception(data['error'] ?? 'Não foi possível enviar o teste.');
    }
    return data;
  }

  Map<String, dynamic> _mapFromUnknown(Object? value) {
    if (value is Map) return Map<String, dynamic>.from(value);
    return const <String, dynamic>{};
  }

  String get _platformName {
    if (kIsWeb) return 'web';
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return 'android';
      case TargetPlatform.iOS:
        return 'ios';
      case TargetPlatform.macOS:
        return 'macos';
      case TargetPlatform.windows:
        return 'windows';
      case TargetPlatform.linux:
        return 'linux';
      default:
        return 'unknown';
    }
  }
}
