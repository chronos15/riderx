import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'controllers/theme_controller.dart';
import 'core/theme/app_theme.dart';
import 'services/notification_service.dart';
import 'services/ride_service.dart';
import 'services/supabase_service.dart';
import 'views/auth/splash_page.dart';
import 'views/home/client_home_page.dart';
import 'views/home/public_ride_tracking_page.dart';

class ClientApp extends StatefulWidget {
  const ClientApp({super.key});
  @override State<ClientApp> createState() => _ClientAppState();
}

class _ClientAppState extends State<ClientApp> {
  final _navigatorKey = GlobalKey<NavigatorState>();
  StreamSubscription<Map<String, dynamic>>? _notificationSubscription;

  @override
  void initState() {
    super.initState();
    _notificationSubscription = NotificationService.instance.openedNotifications.listen(_openRide);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final pending = NotificationService.instance.takePendingOpen();
      if (pending != null) _openRide(pending);
    });
  }

  Future<void> _openRide(Map<String, dynamic> data) async {
    if (SupabaseService.client.auth.currentUser == null) return;
    final action = '${data['action_id'] ?? ''}'.trim();
    final requestId = '${data['ride_request_id'] ?? data['payload'] ?? ''}'.trim();
    if (requestId.isNotEmpty &&
        ['scheduled_keep', 'scheduled_cancel'].contains(action)) {
      try {
        await RideService().respondScheduledRide(
          rideRequestId: requestId,
          keep: action == 'scheduled_keep',
        );
      } catch (error) {
        debugPrint('Falha ao responder agenda: $error');
      }
    }
    _navigatorKey.currentState?.pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const ClientHomePage()),
      (route) => false,
    );
  }

  Widget _home() {
    final token = Uri.base.queryParameters['rideToken'];
    if (token != null && token.trim().isNotEmpty) return PublicRideTrackingPage(token: token.trim());
    return const SplashPage();
  }

  @override
  void dispose() { _notificationSubscription?.cancel(); super.dispose(); }

  @override
  Widget build(BuildContext context) => MaterialApp(
    navigatorKey: _navigatorKey,
    debugShowCheckedModeBanner: false,
    title: 'Mobilidade Cliente',
    theme: AppTheme.light,
    darkTheme: AppTheme.dark,
    themeMode: context.watch<ThemeController>().mode,
    builder: (context, child) {
      final dark = Theme.of(context).brightness == Brightness.dark;
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle(
          statusBarColor: dark ? Colors.black : Colors.white,
          statusBarIconBrightness:
              dark ? Brightness.light : Brightness.dark,
          statusBarBrightness:
              dark ? Brightness.dark : Brightness.light,
          systemNavigationBarColor: dark ? Colors.black : Colors.white,
          systemNavigationBarIconBrightness:
              dark ? Brightness.light : Brightness.dark,
          systemNavigationBarDividerColor: Colors.transparent,
        ),
        child: child ?? const SizedBox.shrink(),
      );
    },
    home: _home(),
  );
}
