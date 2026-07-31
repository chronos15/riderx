import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:provider/provider.dart';

import 'controllers/driver_controller.dart';
import 'controllers/theme_controller.dart';
import 'core/theme/app_theme.dart';
import 'services/notification_service.dart';
import 'services/supabase_service.dart';
import 'views/auth/splash_page.dart';
import 'views/home/driver_home_page.dart';

class DriverApp extends StatefulWidget {
  const DriverApp({super.key});

  @override
  State<DriverApp> createState() => _DriverAppState();
}

class _DriverAppState extends State<DriverApp>
    with WidgetsBindingObserver {
  final _navigatorKey = GlobalKey<NavigatorState>();
  StreamSubscription<Map<String, dynamic>>? _notificationSubscription;
  StreamSubscription<dynamic>? _authSubscription;
  StreamSubscription<ServiceStatus>? _locationStatusSubscription;
  Map<String, dynamic>? _pendingNotificationData;
  final Set<String> _handledNotificationActions = <String>{};

  bool _locationCheckInFlight = false;
  bool _locationActionInFlight = false;
  bool _locationChecking = true;
  bool _locationServiceEnabled = false;
  LocationPermission _locationPermission = LocationPermission.denied;

  bool get _locationPermissionGranted =>
      _locationPermission == LocationPermission.always ||
      _locationPermission == LocationPermission.whileInUse;

  bool get _locationRequirementSatisfied =>
      !_locationChecking &&
      _locationServiceEnabled &&
      _locationPermissionGranted;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _notificationSubscription =
        NotificationService.instance.openedNotifications.listen(_openDriverHome);
    _authSubscription =
        SupabaseService.client.auth.onAuthStateChange.listen((state) {
      if (SupabaseService.client.auth.currentUser == null) return;
      final pending = _pendingNotificationData;
      if (pending != null && _locationRequirementSatisfied) {
        _pendingNotificationData = null;
        unawaited(_openDriverHome(pending));
      }
    });
    _locationStatusSubscription =
        Geolocator.getServiceStatusStream().listen((_) {
      unawaited(_refreshLocationRequirement());
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_refreshLocationRequirement(requestPermission: true));
      final pending = NotificationService.instance.takePendingOpen();
      if (pending != null) unawaited(_openDriverHome(pending));
    });
  }

  Future<void> _refreshLocationRequirement({
    bool requestPermission = false,
  }) async {
    if (_locationCheckInFlight) return;
    _locationCheckInFlight = true;
    final wasReady = _locationRequirementSatisfied;

    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      var permission = await Geolocator.checkPermission();
      if (serviceEnabled &&
          requestPermission &&
          permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }

      if (!mounted) return;
      setState(() {
        _locationServiceEnabled = serviceEnabled;
        _locationPermission = permission;
        _locationChecking = false;
      });

      if (!wasReady && _locationRequirementSatisfied) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final pending = _pendingNotificationData ??
              NotificationService.instance.takePendingOpen();
          _pendingNotificationData = null;
          if (pending != null) unawaited(_openDriverHome(pending));
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _locationChecking = false;
        _locationServiceEnabled = false;
      });
    } finally {
      _locationCheckInFlight = false;
    }
  }

  Future<void> _handleLocationRequirementAction() async {
    if (_locationActionInFlight) return;
    setState(() => _locationActionInFlight = true);
    try {
      if (!_locationServiceEnabled) {
        await Geolocator.openLocationSettings();
      } else if (_locationPermission == LocationPermission.deniedForever) {
        await Geolocator.openAppSettings();
      } else if (!_locationPermissionGranted) {
        await _refreshLocationRequirement(requestPermission: true);
      }
    } finally {
      if (mounted) {
        setState(() => _locationActionInFlight = false);
        await _refreshLocationRequirement();
      }
    }
  }

  Future<void> _openDriverHome(Map<String, dynamic> data) async {
    if (!_locationRequirementSatisfied ||
        SupabaseService.client.auth.currentUser == null) {
      _pendingNotificationData = Map<String, dynamic>.from(data);
      return;
    }

    final offerId = data['ride_offer_id']?.toString().trim() ?? '';
    final action = data['notification_action']?.toString().trim() ?? 'open';
    final actionKey = '$offerId:$action';
    if (offerId.isNotEmpty && !_handledNotificationActions.add(actionKey)) {
      return;
    }

    _navigatorKey.currentState?.pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const DriverHomePage()),
      (route) => false,
    );

    if (offerId.isEmpty) return;

    // Aguarda o primeiro frame da Home para que a tela de chamada possa reagir
    // ao estado atualizado pelo controller.
    await Future<void>.delayed(const Duration(milliseconds: 180));
    final navigatorContext = _navigatorKey.currentContext;
    if (navigatorContext == null || !mounted) {
      _handledNotificationActions.remove(actionKey);
      _pendingNotificationData = Map<String, dynamic>.from(data);
      return;
    }

    try {
      await navigatorContext
          .read<DriverController>()
          .handleRideOfferNotification(
            offerId: offerId,
            action: action,
            rideRequestId: data['ride_request_id']?.toString(),
            notificationData: Map<String, dynamic>.from(data),
          );
    } finally {
      // Bloqueia apenas toques simultâneos. Como o aceite no banco é
      // idempotente, uma nova tentativa posterior continua segura.
      _handledNotificationActions.remove(actionKey);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshLocationRequirement());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _notificationSubscription?.cancel();
    _authSubscription?.cancel();
    _locationStatusSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = context.watch<ThemeController>().mode;

    if (!_locationRequirementSatisfied) {
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'Rider X Motorista',
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: themeMode,
        home: _DriverLocationRequiredPage(
          checking: _locationChecking,
          serviceEnabled: _locationServiceEnabled,
          permission: _locationPermission,
          actionLoading: _locationActionInFlight,
          onAction: _handleLocationRequirementAction,
        ),
      );
    }

    return MaterialApp(
      navigatorKey: _navigatorKey,
      debugShowCheckedModeBanner: false,
      title: 'Rider X Motorista',
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: themeMode,
      home: const SplashPage(),
    );
  }
}

class _DriverLocationRequiredPage extends StatelessWidget {
  final bool checking;
  final bool serviceEnabled;
  final LocationPermission permission;
  final bool actionLoading;
  final Future<void> Function() onAction;

  const _DriverLocationRequiredPage({
    required this.checking,
    required this.serviceEnabled,
    required this.permission,
    required this.actionLoading,
    required this.onAction,
  });

  bool get _permissionGranted =>
      permission == LocationPermission.always ||
      permission == LocationPermission.whileInUse;

  @override
  Widget build(BuildContext context) {
    final permissionBlocked = permission == LocationPermission.deniedForever;
    final title = checking
        ? 'Verificando localização'
        : !serviceEnabled
            ? 'Ative a localização do aparelho'
            : !_permissionGranted
                ? 'Permita o acesso à localização'
                : 'Preparando o GPS';
    final description = checking
        ? 'O Rider X está verificando o GPS antes de iniciar.'
        : !serviceEnabled
            ? 'A localização é obrigatória para receber chamadas, restaurar corridas e manter a navegação correta. O app permanecerá bloqueado até o GPS ser ativado.'
            : permissionBlocked
                ? 'A permissão foi bloqueada no Android. Abra as configurações do aplicativo e permita a localização precisa.'
                : 'O motorista não pode entrar no app nem ficar online sem conceder acesso à localização precisa.';
    final actionLabel = !serviceEnabled
        ? 'Ativar localização'
        : permissionBlocked
            ? 'Abrir configurações do app'
            : 'Conceder permissão';

    return PopScope(
      canPop: false,
      child: Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(28, 30, 28, 30),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: AppTheme.textColor(context),
                        borderRadius: BorderRadius.circular(15),
                      ),
                      child: Icon(
                        Icons.navigation_rounded,
                        color: AppTheme.isDark(context)
                            ? Colors.black
                            : Colors.white,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      'Rider X Motorista',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ],
                ),
                const Spacer(),
                Container(
                  width: 82,
                  height: 82,
                  decoration: BoxDecoration(
                    color: AppTheme.softCardColor(context),
                    borderRadius: BorderRadius.circular(26),
                  ),
                  child: checking
                      ? const Padding(
                          padding: EdgeInsets.all(25),
                          child: CircularProgressIndicator(strokeWidth: 3),
                        )
                      : const Icon(Icons.location_off_rounded, size: 42),
                ),
                const SizedBox(height: 26),
                Text(title, style: Theme.of(context).textTheme.displaySmall),
                const SizedBox(height: 14),
                Text(
                  description,
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
                const SizedBox(height: 24),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppTheme.softCardColor(context),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: const Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.shield_outlined, size: 22),
                      SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Sem GPS ativo, a posição, o reroute e a câmera de navegação não são confiáveis.',
                        ),
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(56),
                    shape: const StadiumBorder(),
                  ),
                  onPressed: checking || actionLoading ? null : onAction,
                  icon: actionLoading
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.settings_rounded),
                  label: Text(
                    checking
                        ? 'Verificando…'
                        : actionLoading
                            ? 'Abrindo…'
                            : actionLabel,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
