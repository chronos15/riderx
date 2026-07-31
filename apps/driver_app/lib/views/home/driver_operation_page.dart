import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:provider/provider.dart';
import 'package:uber_driver_app/core/maps/app_lat_lng.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../../controllers/driver_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../core/config/app_env.dart';
import '../../models/ride_model.dart';
import '../../models/map_point_model.dart';
import '../../services/external_navigation_service.dart';
import '../../services/native_mapbox_navigation_service.dart';
import '../../services/navigation_preference_service.dart';
import '../../services/supabase_service.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_card.dart';
import '../../widgets/app_map_view.dart';
import '../../widgets/native_free_drive_navigation_map.dart';
import '../../widgets/status_badge.dart';
import '../../widgets/draggable_bottom_panel.dart' as sheet;
import '../../widgets/incoming_offer_layout.dart';
import '../../widgets/ride_cancellation_sheet.dart';
import '../profile/profile_page.dart';
import 'driver_documents_page.dart';
import 'driver_vehicle_page.dart';
import 'driver_ratings_page.dart';
import 'earnings_page.dart';
import 'history_page.dart';
import 'driver_safety_page.dart';

class DriverOperationPage extends StatefulWidget {
  const DriverOperationPage({super.key});

  @override
  State<DriverOperationPage> createState() => _DriverOperationPageState();
}

class _DriverOperationPageState extends State<DriverOperationPage>
    with WidgetsBindingObserver {
  bool _wakeLockEnabled = false;
  final FlutterTts _navigationTts = FlutterTts();
  String? _lastSpokenInstruction;
  bool _navigationCameraMode = true;
  bool _navigationFollowing = true;
  bool _navigation3D = true;
  bool _liveNavigationEnabled = false;
  bool _navigationVoiceEnabled = true;
  String? _lastNavigationRideId;
  bool _automaticNavigationLaunchInFlight = false;
  bool _showAlternativeRouteHint = false;
  Timer? _alternativeRouteHintTimer;
  bool _navigationControlsActive = true;
  Timer? _navigationControlsTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<DriverController>().loadDriverState(silent: true);
    });
    unawaited(_configureNavigationVoice());
    unawaited(_loadLiveNavigationPreference());
  }

  Future<void> _loadLiveNavigationPreference() async {
    try {
      final enabled =
          await const NavigationPreferenceService().loadLiveNavigation();
      if (!mounted) return;
      setState(() => _liveNavigationEnabled = enabled);
    } catch (_) {
      // Preferência local não pode impedir o mapa de abrir.
    }
  }

  Future<void> _toggleLiveNavigation() async {
    final enabled = !_liveNavigationEnabled;
    setState(() {
      _liveNavigationEnabled = enabled;
      if (enabled) _navigation3D = true;
    });
    try {
      await const NavigationPreferenceService().saveLiveNavigation(enabled);
    } catch (_) {
      // Mantém o estado da sessão mesmo se o armazenamento local falhar.
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            enabled
                ? 'Live Nav. ativado: mapa Standard 3D e seta nativa.'
                : 'Live Nav. desativado: estilo clássico RiderX.',
          ),
          duration: const Duration(seconds: 2),
        ),
      );
  }

  Future<void> _configureNavigationVoice() async {
    try {
      await _navigationTts.setLanguage('pt-BR');
      await _navigationTts.setSpeechRate(.48);
      await _navigationTts.setPitch(1.0);
      await _navigationTts.awaitSpeakCompletion(false);
    } catch (_) {
      // A navegação visual continua funcionando caso o mecanismo de voz
      // não esteja disponível no dispositivo.
    }
  }

  Future<void> _speakNavigationInstruction(String instruction) async {
    try {
      await _navigationTts.speak(instruction);
    } catch (_) {
      // Falhas de TTS não devem interromper a corrida ou a navegação.
    }
  }

  Future<void> _stopNavigationVoice() async {
    try {
      await _navigationTts.stop();
    } catch (_) {
      // Ignora indisponibilidade temporária do mecanismo de voz.
    }
  }

  void _syncNavigationVoice(DriverController controller) {
    final instruction =
        controller.guidanceNavigationStep?.instruction.trim() ?? '';
    if (controller.activeRide == null || !_navigationVoiceEnabled) {
      if (_lastSpokenInstruction != null) {
        _lastSpokenInstruction = null;
        unawaited(_stopNavigationVoice());
      }
      return;
    }
    if (instruction.isEmpty || instruction == _lastSpokenInstruction) return;
    _lastSpokenInstruction = instruction;
    unawaited(_speakNavigationInstruction(instruction));
  }

  void _toggleNavigationVoice() {
    setState(() => _navigationVoiceEnabled = !_navigationVoiceEnabled);
    if (!_navigationVoiceEnabled) {
      _lastSpokenInstruction = null;
      unawaited(_stopNavigationVoice());
    }
  }

  void _activateNavigationControls() {
    _navigationControlsTimer?.cancel();
    if (mounted && !_navigationControlsActive) {
      setState(() => _navigationControlsActive = true);
    }
    _navigationControlsTimer = Timer(const Duration(seconds: 5), () {
      if (!mounted || !_navigationControlsActive) return;
      setState(() => _navigationControlsActive = false);
    });
  }

  void _selectAlternativeRoute(String routeId) {
    final changed =
        context.read<DriverController>().selectActiveRouteOption(routeId);
    if (!changed || !mounted) return;
    _alternativeRouteHintTimer?.cancel();
    setState(() => _showAlternativeRouteHint = false);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('Rota alternativa definida como principal.'),
          duration: Duration(seconds: 2),
        ),
      );
  }

  void _handleNavigationMapTap(LatLng _) {
    _activateNavigationControls();
    final controller = context.read<DriverController>();
    if (controller.activeRouteOptions.length <= 1) return;
    _alternativeRouteHintTimer?.cancel();
    if (!_showAlternativeRouteHint) {
      setState(() => _showAlternativeRouteHint = true);
    }
    _alternativeRouteHintTimer = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _showAlternativeRouteHint = false);
    });
  }

  void _handleNavigationCameraInteraction() {
    _activateNavigationControls();
    if (!_navigationFollowing || !mounted) return;
    setState(() => _navigationFollowing = false);
  }

  void _recenterNavigation() {
    _activateNavigationControls();
    if (!mounted) return;
    setState(() => _navigationFollowing = true);
    unawaited(context.read<DriverController>().refreshAndSendLocation());
  }

  void _syncNavigationDefaults(DriverController controller) {
    final rideId = controller.activeRide?.id;
    if (rideId == _lastNavigationRideId) return;
    _lastNavigationRideId = rideId;
    _alternativeRouteHintTimer?.cancel();
    _navigationControlsTimer?.cancel();
    if (rideId != null) {
      setState(() {
        _navigationCameraMode = true;
        _navigationFollowing = true;
        _navigation3D = true;
        _navigationControlsActive = true;
        _showAlternativeRouteHint = false;
        _lastSpokenInstruction = null;
      });
      _navigationControlsTimer = Timer(
        const Duration(seconds: 5),
        () {
          if (mounted) setState(() => _navigationControlsActive = false);
        },
      );
    } else {
      if (!_navigationControlsActive || _showAlternativeRouteHint) {
        setState(() {
          _navigationControlsActive = true;
          _showAlternativeRouteHint = false;
        });
      }
    }
  }

  void _syncWakeLock(bool enabled) {
    if (_wakeLockEnabled == enabled) return;
    _wakeLockEnabled = enabled;
    unawaited(WakelockPlus.toggle(enable: enabled));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden) {
      // A Activity Mapbox nativa possui voz própria. Interromper o TTS Flutter
      // evita duas instruções sendo reproduzidas ao mesmo tempo.
      _lastSpokenInstruction = null;
      unawaited(_stopNavigationVoice());
      return;
    }
    if (state == AppLifecycleState.resumed && mounted) {
      _syncWakeLock(context.read<DriverController>().online);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _alternativeRouteHintTimer?.cancel();
    _navigationControlsTimer?.cancel();
    unawaited(WakelockPlus.disable());
    unawaited(_stopNavigationVoice());
    super.dispose();
  }


  Future<void> _maybeOpenAutomaticNavigation(
    DriverController controller,
  ) async {
    final rideId = controller.pendingAutomaticNavigationRideId;
    if (rideId == null || _automaticNavigationLaunchInFlight) return;

    _automaticNavigationLaunchInFlight = true;
    try {
      final preference = await const NavigationPreferenceService().load();
      if (!mounted) return;
      if (!preference.autoOpen) {
        controller.consumePendingAutomaticNavigation(rideId);
        return;
      }
      if (!controller.consumePendingAutomaticNavigation(rideId)) return;
      await _launchNavigationProvider(
        context,
        controller,
        preference.provider,
      );
    } catch (_) {
      controller.consumePendingAutomaticNavigation(rideId);
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text('Não foi possível abrir a navegação automática.'),
            ),
          );
      }
    } finally {
      _automaticNavigationLaunchInFlight = false;
    }
  }

  Future<void> _openFreeDrive() => _openMapboxFreeDrive(
        context,
        context.read<DriverController>(),
      );


  Future<void> _showOperationMenu(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (context.read<DriverController>().activeRide == null)
                ListTile(
                  leading: const Icon(Icons.explore_rounded),
                  title: const Text('Free Drive Mapbox'),
                  subtitle: const Text('Dirigir sem rota em 2D ou modo navegação'),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    unawaited(_openFreeDrive());
                  },
                ),
              if (context.read<DriverController>().activeRide != null)
                ListTile(
                  leading: const Icon(Icons.shield_outlined),
                  title: const Text('Segurança da corrida'),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DriverSafetyPage()));
                  },
                ),
              ListTile(
                leading: const Icon(Icons.person_outline_rounded),
                title: const Text('Perfil e conta'),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const ProfilePage()),
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.directions_car_outlined),
                title: const Text('Veículos'),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const DriverVehiclePage()),
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.badge_outlined),
                title: const Text('Documentos'),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const DriverDocumentsPage()),
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.account_balance_wallet_outlined),
                title: const Text('Ganhos'),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const EarningsPage()),
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.history_rounded),
                title: const Text('Histórico de corridas'),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const HistoryPage()),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showDriverIdleDetails() async {
    final controller = context.read<DriverController>();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withOpacity(.46),
      builder: (_) => ChangeNotifierProvider<DriverController>.value(
        value: controller,
        child: FractionallySizedBox(
          heightFactor: .88,
          child: Material(
            color: AppTheme.cardColor(context),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppTheme.borderColor(context),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 10, 10, 2),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Detalhes do motorista',
                          style: TextStyle(
                            color: AppTheme.textColor(context),
                            fontSize: 20,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -.3,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Fechar',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                const Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(20, 0, 20, 24),
                    physics: ClampingScrollPhysics(),
                    child: _DriverIdleSheet(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showActiveDriverRideDetails() async {
    final controller = context.read<DriverController>();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withOpacity(.46),
      builder: (_) => ChangeNotifierProvider<DriverController>.value(
        value: controller,
        child: FractionallySizedBox(
          heightFactor: .88,
          child: Material(
            color: AppTheme.cardColor(context),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppTheme.borderColor(context),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 10, 10, 2),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Detalhes da corrida',
                          style: TextStyle(
                            color: AppTheme.textColor(context),
                            fontSize: 20,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -.3,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Fechar',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                const Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(20, 0, 20, 24),
                    physics: ClampingScrollPhysics(),
                    child: _ActiveDriverRideSheet(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<DriverController>();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncWakeLock(controller.online);
      _syncNavigationDefaults(controller);
      _syncNavigationVoice(controller);
      unawaited(_maybeOpenAutomaticNavigation(controller));
    });

    final ride = controller.activeRide;
    // Sem corrida ativa, a chamada ocupa a tela e mostra o mapa real completo.
    // Durante uma corrida, a mesma chamada aparece como card sobre a navegação,
    // sem interromper a orientação da corrida atual.
    if (controller.incomingOffer != null && ride == null) {
      return const _IncomingRidePresentation();
    }

    final navigationActive = ride != null &&
        ride.status != 'completed' &&
        ride.status != 'cancelled';
    final showDriverSearchCleanUi =
        ride == null && controller.online && controller.approved;
    final initialPanelSize = navigationActive ? .20 : .45;
    final safeTop = MediaQuery.of(context).padding.top;
    // O card de métricas e a coluna de controles começam sempre na mesma
    // altura. Assim nenhum botão muda de posição quando recentralizar aparece.
    final navigationOverlayTop = safeTop + 146;

    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: _DriverMapLayer(
              navigationCameraMode: _navigationCameraMode,
              navigationFollowing: _navigationFollowing,
              is3D: _navigation3D,
              liveNavigation: _liveNavigationEnabled,
              onRouteSelected: _selectAlternativeRoute,
              onMapTap: _handleNavigationMapTap,
              onUserCameraInteraction: _handleNavigationCameraInteraction,
            ),
          ),
          if (!navigationActive)
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _MapButton(
                      icon: Icons.menu_rounded,
                      onTap: () => _showOperationMenu(context),
                    ),
                    Row(
                      children: [
                        _MapButton(
                          icon: Icons.explore_rounded,
                          onTap: _openFreeDrive,
                        ),
                        const SizedBox(width: 10),
                        _MapButton(
                          icon: Icons.history_rounded,
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(builder: (_) => const HistoryPage()),
                          ),
                        ),
                        const SizedBox(width: 10),
                        _MapButton(
                          icon: Icons.my_location_rounded,
                          onTap: () => context
                              .read<DriverController>()
                              .refreshAndSendLocation(),
                        ),
                        const SizedBox(width: 10),
                        _AvatarButton(
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(builder: (_) => const ProfilePage()),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          if (showDriverSearchCleanUi)
            Positioned(
              top: safeTop + 78,
              left: 12,
              width: 122,
              child: _DriverSearchMetricsCard(controller: controller),
            ),
          if (navigationActive) ...[
            Positioned(
              top: safeTop + 12,
              left: 16,
              right: 16,
              child: _NavigationAutoFade(
                active: _navigationControlsActive,
                onInteraction: _activateNavigationControls,
                child: _NavigationBanner(controller: controller),
              ),
            ),
            Positioned(
              top: navigationOverlayTop,
              left: 12,
              width: 126,
              child: _NavigationAutoFade(
                active: _navigationControlsActive,
                onInteraction: _activateNavigationControls,
                child: _DriverRideMetricsCard(controller: controller),
              ),
            ),
            Positioned(
              top: navigationOverlayTop,
              right: 16,
              child: _NavigationAutoFade(
                active: _navigationControlsActive,
                onInteraction: _activateNavigationControls,
                child: _NavigationActionRail(
                  navigationCameraMode: _navigationCameraMode,
                  showRecenter: !_navigationFollowing,
                  is3D: _navigation3D,
                  liveNavigation: _liveNavigationEnabled,
                  voiceEnabled: _navigationVoiceEnabled,
                  onInteraction: _activateNavigationControls,
                  onToggleCamera: () => setState(
                    () => _navigationCameraMode = !_navigationCameraMode,
                  ),
                  onToggle3D: () => setState(() => _navigation3D = !_navigation3D),
                  onToggleLiveNavigation: _toggleLiveNavigation,
                  onToggleVoice: _toggleNavigationVoice,
                  onRecenter: _recenterNavigation,
                  onMenu: () => _showOperationMenu(context),
                ),
              ),
            ),
            if (_showAlternativeRouteHint &&
                controller.activeRouteOptions.length > 1)
              Positioned(
                top: safeTop + 412,
                left: 150,
                right: 86,
                child: _NavigationAutoFade(
                  active: _navigationControlsActive,
                  onInteraction: _activateNavigationControls,
                  child: const _AlternativeRouteHint(),
                ),
              ),
          ],
          if (navigationActive && controller.hasQueuedRide)
            Positioned(
              top: safeTop + 92,
              left: 150,
              right: 82,
              child: const _QueuedRideBadge(),
            ),
          if (navigationActive && controller.incomingOffer != null)
            Positioned(
              left: 10,
              right: 10,
              bottom: 118,
              child: _IncomingRideOverlay(
                compact: true,
                availableHeight: math.min<double>(330.0, MediaQuery.sizeOf(context).height * .42),
              ),
            ),
          if (navigationActive || showDriverSearchCleanUi)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: SafeArea(
                top: false,
                minimum: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                child: navigationActive
                    ? _NavigationAutoFade(
                        active: _navigationControlsActive,
                        onInteraction: _activateNavigationControls,
                        child: _CompactDriverRideCard(
                          onMore: _showActiveDriverRideDetails,
                        ),
                      )
                    : _CompactDriverSearchCard(
                        onMore: _showDriverIdleDetails,
                      ),
              ),
            )
          else
            sheet.DraggableBottomPanel(
              initialChildSize: initialPanelSize,
              minChildSize: .16,
              maxChildSize: .88,
              builder: (scrollController) => SingleChildScrollView(
                controller: scrollController,
                physics: const ClampingScrollPhysics(),
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 220),
                  child: controller.activeRide != null
                      ? const _ActiveDriverRideSheet(key: ValueKey('active'))
                      : const _DriverIdleSheet(key: ValueKey('idle')),
                ),
              ),
            ),
        ],
      ),
    );
  }
}



class _DriverMapSnapshot {
  final double? currentLat;
  final double? currentLng;
  final double? destinationLat;
  final double? destinationLng;
  final List<LatLng> routePoints;
  final List<RouteOptionModel> routeOptions;
  final String? selectedRouteId;
  final bool showRoute;
  final String? label;
  final String vehicleType;
  final double? vehicleLat;
  final double? vehicleLng;
  final double vehicleBearing;
  final double navigationCameraBearing;
  final double vehicleSpeedMps;
  final bool showVehicleMarker;
  final bool hasActiveRide;
  final String? rideId;
  final bool headingToPickup;
  final bool nativeLocationOwnsMovement;

  const _DriverMapSnapshot({
    required this.currentLat,
    required this.currentLng,
    required this.destinationLat,
    required this.destinationLng,
    required this.routePoints,
    required this.routeOptions,
    required this.selectedRouteId,
    required this.showRoute,
    required this.label,
    required this.vehicleType,
    required this.vehicleLat,
    required this.vehicleLng,
    required this.vehicleBearing,
    required this.navigationCameraBearing,
    required this.vehicleSpeedMps,
    required this.showVehicleMarker,
    required this.hasActiveRide,
    required this.rideId,
    required this.headingToPickup,
    required this.nativeLocationOwnsMovement,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _DriverMapSnapshot &&
          currentLat == other.currentLat &&
          currentLng == other.currentLng &&
          destinationLat == other.destinationLat &&
          destinationLng == other.destinationLng &&
          identical(routePoints, other.routePoints) &&
          identical(routeOptions, other.routeOptions) &&
          selectedRouteId == other.selectedRouteId &&
          showRoute == other.showRoute &&
          label == other.label &&
          vehicleType == other.vehicleType &&
          nativeLocationOwnsMovement == other.nativeLocationOwnsMovement &&
          (nativeLocationOwnsMovement ||
              (vehicleLat == other.vehicleLat &&
                  vehicleLng == other.vehicleLng &&
                  vehicleBearing == other.vehicleBearing &&
                  navigationCameraBearing == other.navigationCameraBearing &&
                  vehicleSpeedMps == other.vehicleSpeedMps)) &&
          showVehicleMarker == other.showVehicleMarker &&
          hasActiveRide == other.hasActiveRide &&
          rideId == other.rideId &&
          headingToPickup == other.headingToPickup;

  @override
  int get hashCode => Object.hashAll([
        currentLat,
        currentLng,
        destinationLat,
        destinationLng,
        identityHashCode(routePoints),
        identityHashCode(routeOptions),
        selectedRouteId,
        showRoute,
        label,
        vehicleType,
        nativeLocationOwnsMovement,
        nativeLocationOwnsMovement ? null : vehicleLat,
        nativeLocationOwnsMovement ? null : vehicleLng,
        nativeLocationOwnsMovement ? null : vehicleBearing,
        nativeLocationOwnsMovement ? null : navigationCameraBearing,
        nativeLocationOwnsMovement ? null : vehicleSpeedMps,
        showVehicleMarker,
        hasActiveRide,
        rideId,
        headingToPickup,
      ]);
}

class _DriverMapLayer extends StatelessWidget {
  final bool navigationCameraMode;
  final bool navigationFollowing;
  final bool is3D;
  final bool liveNavigation;
  final ValueChanged<String> onRouteSelected;
  final ValueChanged<LatLng> onMapTap;
  final VoidCallback onUserCameraInteraction;

  const _DriverMapLayer({
    required this.navigationCameraMode,
    required this.navigationFollowing,
    required this.is3D,
    required this.liveNavigation,
    required this.onRouteSelected,
    required this.onMapTap,
    required this.onUserCameraInteraction,
  });

  @override
  Widget build(BuildContext context) {
    return Selector<DriverController, _DriverMapSnapshot>(
      selector: (_, controller) {
        final ride = controller.activeRide;
        final hasActiveRide = ride != null &&
            ride.status != 'completed' &&
            ride.status != 'cancelled';
        final headingToPickup = controller.isHeadingToPickup;
        final destinationLat = ride == null
            ? null
            : headingToPickup
                ? ride.pickupLat
                : ride.destinationLat;
        final destinationLng = ride == null
            ? null
            : headingToPickup
                ? ride.pickupLng
                : ride.destinationLng;
        final vehicle = controller.vehicleMapPosition;
        final vehicleType =
            (ride?.vehicleCategory ?? '').toLowerCase().contains('moto')
                ? 'moto'
                : 'car';
        final label = hasActiveRide
            ? null
            : controller.activeRouteLoading
                ? 'Recalculando rota'
                : 'Área de atuação';

        return _DriverMapSnapshot(
          currentLat: ride == null ? controller.currentPosition?.lat : null,
          currentLng: ride == null ? controller.currentPosition?.lng : null,
          destinationLat: destinationLat,
          destinationLng: destinationLng,
          routePoints: controller.activeRoutePreview,
          routeOptions: controller.activeRouteOptions,
          selectedRouteId: controller.activeRouteOptionId,
          showRoute: controller.hasReliableActiveRoute,
          label: label,
          vehicleType: vehicleType,
          vehicleLat: vehicle?.latitude,
          vehicleLng: vehicle?.longitude,
          vehicleBearing: controller.mapVehicleBearing,
          navigationCameraBearing: controller.navigationCameraBearing,
          vehicleSpeedMps: controller.currentSpeedMps ?? 0,
          showVehicleMarker: controller.currentPosition != null,
          hasActiveRide: hasActiveRide,
          rideId: ride?.id,
          headingToPickup: headingToPickup,
          nativeLocationOwnsMovement:
              hasActiveRide && NativeFreeDriveNavigationMap.isSupported,
        );
      },
      builder: (context, map, _) {
        context.read<DriverController>().recordNavigationMapBuild();
        final currentPosition = map.currentLat != null && map.currentLng != null
            ? LatLng(map.currentLat!, map.currentLng!)
            : null;
        final destination =
            map.destinationLat != null && map.destinationLng != null
                ? LatLng(map.destinationLat!, map.destinationLng!)
                : null;
        final vehiclePosition = map.vehicleLat != null && map.vehicleLng != null
            ? LatLng(map.vehicleLat!, map.vehicleLng!)
            : null;
        final alternatives = map.routeOptions
            .map(
              (option) => MapRouteOption(
                id: option.id,
                points: option.points
                    .map((point) => point.toLatLng())
                    .toList(growable: false),
                distanceKm: option.distanceKm,
                durationMin: option.durationMin,
              ),
            )
            .toList(growable: false);

        final orientation = MediaQuery.orientationOf(context);
        // A corrida usa o mesmo enquadramento aprovado do Free Drive.
        final navigationZoom = navigationCameraMode
            ? (orientation == Orientation.landscape ? 18.85 : 18.65)
            : 16.65;

        return AppMapView(
          currentPosition: currentPosition,
          destination: destination,
          routePoints: map.routePoints,
          alternativeRoutes: alternatives,
          selectedRouteId: map.selectedRouteId,
          onRouteSelected: onRouteSelected,
          onNativeRouteUpdated: (update) {
            context.read<DriverController>().applyNativeNavigationRoute(
                  routeId: update.routeId,
                  points: update.points,
                  distanceKm: update.distanceKm,
                  durationMin: update.durationMin,
                  rerouted: update.rerouted,
                  navigationSteps: update.navigationSteps,
                );
          },
          onNativeNavigationTelemetry:
              context.read<DriverController>().applyNativeNavigationTelemetry,
          onNativeGuidanceStateChanged:
              context.read<DriverController>().setNativeGuidanceActive,
          rideId: map.rideId,
          headingToPickup: map.headingToPickup,
          supabaseUrl: AppEnv.supabaseUrl,
          supabaseAnonKey: AppEnv.supabaseAnonKey,
          supabaseAccessToken:
              SupabaseService.client.auth.currentSession?.accessToken,
          onMapTap: map.hasActiveRide ? onMapTap : null,
          onUserCameraInteraction:
              map.hasActiveRide ? onUserCameraInteraction : null,
          showRoute: map.showRoute,
          label: map.label,
          vehicleType: map.vehicleType,
          vehicleIcon: Icons.navigation_rounded,
          vehiclePosition: vehiclePosition,
          vehicleBearing: map.vehicleBearing,
          navigationCameraBearing: map.navigationCameraBearing,
          vehicleSpeedMps: map.vehicleSpeedMps,
          showVehicleMarker: map.showVehicleMarker,
          animateVehiclePreview: false,
          showPickupMarker: false,
          showDestinationMarker: destination != null,
          navigationMode: map.hasActiveRide && navigationCameraMode,
          useNavigationStyle: map.hasActiveRide,
          followVehicle: map.hasActiveRide && navigationFollowing,
          navigationZoom: navigationZoom,
          is3D: is3D,
          liveNavigation: liveNavigation,
          bottomPadding: map.hasActiveRide ? 185 : 290,
        );
      },
    );
  }
}

class _DriverIdleSheet extends StatelessWidget {
  const _DriverIdleSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<DriverController>();
    final statusColor = controller.approved ? (controller.online ? const Color(0xFF16A34A) : AppTheme.primary) : const Color(0xFFF59E0B);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Painel do motorista', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 4),
                Text('Fique online para receber corridas próximas em tempo real.', style: Theme.of(context).textTheme.bodyMedium),
              ]),
            ),
            StatusBadge(label: controller.availabilityLabel, color: statusColor, icon: controller.online ? Icons.wifi_tethering_rounded : Icons.verified_user_outlined),
          ],
        ),
        const SizedBox(height: 16),
        _OnlineCard(),
        const SizedBox(height: 10),
        const _GpsStatusCard(),
        const SizedBox(height: 10),
        const _MatchingStatusCard(),
        if (controller.error != null) ...[
          const SizedBox(height: 12),
          _InlineError(message: controller.error!),
        ],
        const SizedBox(height: 14),
        Row(
          children: const [
            Expanded(child: _StatCard(title: 'Hoje', value: r'R$ 0,00', icon: Icons.payments_rounded)),
            SizedBox(width: 10),
            Expanded(child: _StatCard(title: 'Corridas', value: '0', icon: Icons.route_rounded)),
            SizedBox(width: 10),
            Expanded(child: _StatCard(title: 'Nota', value: '—', icon: Icons.star_rounded)),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(child: _FooterAction(icon: Icons.directions_car_rounded, label: 'Veículo', onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DriverVehiclePage())))),
            const SizedBox(width: 10),
            Expanded(child: _FooterAction(icon: Icons.upload_file_rounded, label: 'Docs', onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DriverDocumentsPage())))),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(child: AppButton(label: 'Atualizar chamadas', icon: Icons.radar_rounded, variant: AppButtonVariant.secondary, loading: controller.loading, onPressed: () => context.read<DriverController>().refreshOffersNow())),
            const SizedBox(width: 10),
            Expanded(child: AppButton(label: 'Ganhos', icon: Icons.insights_rounded, variant: AppButtonVariant.secondary, onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const EarningsPage())))),
          ],
        ),
        const SizedBox(height: 10),
        AppButton(
          label: 'Minhas avaliações',
          icon: Icons.star_rounded,
          variant: AppButtonVariant.secondary,
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DriverRatingsPage())),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            if (controller.allowTestMode) ...[
              Expanded(
                child: TextButton(
                  onPressed: controller.loading
                      ? null
                      : () => context.read<DriverController>().approveForTestMode(),
                  child: const Text('Ativar motorista teste'),
                ),
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: TextButton(
                onPressed: controller.loading
                    ? null
                    : () => context.read<DriverController>().runMatchingDiagnostics(),
                child: const Text('Diagnóstico'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}


class _GpsStatusCard extends StatelessWidget {
  const _GpsStatusCard();

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<DriverController>();
    final position = controller.currentPosition;
    final sentAt = controller.lastLocationSentAt;
    final sentLabel = sentAt == null ? 'Aguardando leitura' : "${sentAt.hour.toString().padLeft(2, '0')}:${sentAt.minute.toString().padLeft(2, '0')}:${sentAt.second.toString().padLeft(2, '0')}";

    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF181818) : const Color(0xFFF5F5F5),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.borderColor(context)),
      ),
      child: Row(
        children: [
          Container(
            height: 38,
            width: 38,
            decoration: BoxDecoration(color: AppTheme.primary.withOpacity(.08), borderRadius: BorderRadius.circular(14)),
            child: const Icon(Icons.gps_fixed_rounded, color: AppTheme.primary, size: 18),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('GPS do motorista', style: TextStyle(fontWeight: FontWeight.w400)),
                Text(
                  position == null ? 'Use o botão de localização ou fique online.' : '${position.lat.toStringAsFixed(5)}, ${position.lng.toStringAsFixed(5)} · $sentLabel',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}


class _MatchingStatusCard extends StatelessWidget {
  const _MatchingStatusCard();

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<DriverController>();
    final checkedAt = controller.lastOfferCheckAt;
    final checkedLabel = checkedAt == null
        ? 'Ainda não verificado'
        : '${checkedAt.hour.toString().padLeft(2, '0')}:${checkedAt.minute.toString().padLeft(2, '0')}:${checkedAt.second.toString().padLeft(2, '0')}';
    final subtitle = controller.matchingMessage ??
        (controller.online ? 'O app está verificando chamadas automaticamente.' : 'Fique online para iniciar a busca.');

    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: AppTheme.isDark(context) ? const Color(0xFF181818) : Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.borderColor(context)),
      ),
      child: Row(
        children: [
          Container(
            height: 38,
            width: 38,
            decoration: BoxDecoration(color: AppTheme.primary.withOpacity(.08), borderRadius: BorderRadius.circular(14)),
            child: const Icon(Icons.radar_rounded, color: AppTheme.primary, size: 18),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Chamadas próximas · ${controller.pendingOffersCount}', style: const TextStyle(fontWeight: FontWeight.w400)),
                Text('$subtitle Última verificação: $checkedLabel.', style: Theme.of(context).textTheme.bodyMedium),
              ],
            ),
          ),
          if (controller.devFallbackUsed)
            const Padding(
              padding: EdgeInsets.only(left: 8),
              child: Icon(Icons.bug_report_outlined, color: AppTheme.primary, size: 18),
            ),
        ],
      ),
    );
  }
}

class _OnlineCard extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final controller = context.watch<DriverController>();
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: controller.online ? AppTheme.primary : (Theme.of(context).brightness == Brightness.dark ? const Color(0xFF181818) : const Color(0xFFF5F5F5)),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: controller.online ? Colors.transparent : AppTheme.borderColor(context)),
      ),
      child: Row(
        children: [
          Container(
            height: 48,
            width: 48,
            decoration: BoxDecoration(color: controller.online ? Colors.white.withOpacity(.12) : AppTheme.primary.withOpacity(.08), borderRadius: BorderRadius.circular(16)),
            child: Icon(controller.online ? Icons.wifi_tethering_rounded : Icons.power_settings_new_rounded, color: controller.online ? Colors.white : AppTheme.primary),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(controller.online ? 'Você está online' : 'Você está offline', style: TextStyle(color: controller.online ? Colors.white : null, fontWeight: FontWeight.w400, fontSize: 16)),
              const SizedBox(height: 4),
              Text(controller.online ? 'Aguardando chamadas próximas.' : 'Ative para receber ofertas de corrida.', style: TextStyle(color: controller.online ? Colors.white70 : AppTheme.mutedColor(context), fontWeight: FontWeight.w300)),
            ]),
          ),
          Switch(
            value: controller.online,
            activeColor: Colors.white,
            activeTrackColor: Colors.white.withOpacity(.35),
            onChanged: controller.onlineLoading ? null : (value) => context.read<DriverController>().setOnline(value),
          ),
        ],
      ),
    );
  }
}

class _QueuedRideBadge extends StatelessWidget {
  const _QueuedRideBadge();

  @override
  Widget build(BuildContext context) {
    return Selector<DriverController, RideModel?>(
      selector: (_, controller) => controller.queuedRide,
      builder: (context, ride, _) {
        if (ride == null) return const SizedBox.shrink();
        return _DriverGlassSurface(
          borderRadius: BorderRadius.circular(18),
          elevation: 8,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.playlist_add_check_rounded, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Próxima corrida reservada',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppTheme.textColor(context),
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _IncomingRidePresentation extends StatelessWidget {
  const _IncomingRidePresentation();

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark(context);

    return Scaffold(
      backgroundColor:
          isDark ? const Color(0xFF0D1117) : const Color(0xFFF1F5FA),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = useCompactIncomingOfferLayout(constraints.maxHeight);
            final horizontalPadding = compact ? 10.0 : 16.0;
            final verticalPadding = compact ? 8.0 : 14.0;
            final availableHeight = incomingOfferAvailableHeight(
              constraints.maxHeight,
              verticalPadding: verticalPadding,
            );

            return Stack(
              fit: StackFit.expand,
              children: [
                const _IncomingRideRealMap(),
                if (!compact)
                  Positioned(
                    top: verticalPadding,
                    left: horizontalPadding,
                    right: horizontalPadding,
                    child: const _IncomingOfferMetricsCard(),
                  ),
                Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: horizontalPadding,
                    vertical: verticalPadding,
                  ),
                  child: Align(
                    alignment:
                        compact ? Alignment.center : Alignment.bottomCenter,
                    child: _IncomingRideOverlay(
                      compact: compact,
                      availableHeight: availableHeight,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _IncomingRideRealMap extends StatelessWidget {
  const _IncomingRideRealMap();

  @override
  Widget build(BuildContext context) {
    return Selector<DriverController, _IncomingOfferMapSnapshot>(
      selector: (_, controller) => _IncomingOfferMapSnapshot(
        pickup: controller.incomingOfferPickup,
        destination: controller.incomingOfferDestination,
        driver: controller.currentPosition == null
            ? null
            : LatLng(
                controller.currentPosition!.lat,
                controller.currentPosition!.lng,
              ),
        routePoints: controller.incomingOfferRoutePoints,
        routeLoading: controller.incomingOfferRouteLoading,
        routeError: controller.incomingOfferRouteError,
        bearing: controller.vehicleBearing,
      ),
      builder: (context, map, _) {
        if (map.pickup == null || map.destination == null) {
          return const _IncomingRideBackdrop();
        }
        return RepaintBoundary(
          child: AppMapView(
            currentPosition: map.pickup,
            destination: map.destination,
            routePoints: map.routePoints,
            showRoute: map.routePoints.length >= 2,
            label: map.routeLoading
                ? 'Calculando rotas reais'
                : map.routeError,
            vehiclePosition: map.driver,
            vehicleBearing: map.bearing,
            showVehicleMarker: map.driver != null,
            showPickupMarker: true,
            showDestinationMarker: true,
            navigationMode: false,
            useNavigationStyle: false,
            followVehicle: false,
            is3D: true,
            bottomPadding: 330,
          ),
        );
      },
    );
  }
}

class _IncomingOfferMapSnapshot {
  final LatLng? pickup;
  final LatLng? destination;
  final LatLng? driver;
  final List<LatLng> routePoints;
  final bool routeLoading;
  final String? routeError;
  final double bearing;

  const _IncomingOfferMapSnapshot({
    required this.pickup,
    required this.destination,
    required this.driver,
    required this.routePoints,
    required this.routeLoading,
    required this.routeError,
    required this.bearing,
  });

  @override
  bool operator ==(Object other) =>
      other is _IncomingOfferMapSnapshot &&
      pickup == other.pickup &&
      destination == other.destination &&
      driver == other.driver &&
      identical(routePoints, other.routePoints) &&
      routeLoading == other.routeLoading &&
      routeError == other.routeError &&
      bearing == other.bearing;

  @override
  int get hashCode => Object.hash(
        pickup,
        destination,
        driver,
        identityHashCode(routePoints),
        routeLoading,
        routeError,
        bearing,
      );
}

class _IncomingRideBackdrop extends StatelessWidget {
  const _IncomingRideBackdrop();

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark(context);
    final lineColor = isDark
        ? Colors.white.withOpacity(.045)
        : const Color(0xFF2563EB).withOpacity(.055);

    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: isDark
              ? const [Color(0xFF111722), Color(0xFF090C11)]
              : const [Color(0xFFF8FAFD), Color(0xFFEAF0F7)],
        ),
      ),
      child: CustomPaint(
        painter: _IncomingRideBackdropPainter(lineColor),
        child: Align(
          alignment: const Alignment(0, -.72),
          child: Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: isDark
                  ? Colors.white.withOpacity(.07)
                  : Colors.white.withOpacity(.78),
              shape: BoxShape.circle,
              border: Border.all(
                color: isDark
                    ? Colors.white.withOpacity(.08)
                    : const Color(0xFFDCE5F0),
              ),
            ),
            child: Icon(
              Icons.near_me_rounded,
              size: 30,
              color: isDark ? Colors.white70 : const Color(0xFF2563EB),
            ),
          ),
        ),
      ),
    );
  }
}

class _IncomingRideBackdropPainter extends CustomPainter {
  final Color color;
  const _IncomingRideBackdropPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;

    final path = Path()
      ..moveTo(-size.width * .08, size.height * .22)
      ..cubicTo(
        size.width * .22,
        size.height * .10,
        size.width * .34,
        size.height * .42,
        size.width * .62,
        size.height * .30,
      )
      ..cubicTo(
        size.width * .82,
        size.height * .21,
        size.width * .92,
        size.height * .38,
        size.width * 1.08,
        size.height * .28,
      );
    canvas.drawPath(path, paint);

    final second = Path()
      ..moveTo(-size.width * .05, size.height * .58)
      ..cubicTo(
        size.width * .20,
        size.height * .46,
        size.width * .42,
        size.height * .68,
        size.width * .64,
        size.height * .54,
      )
      ..cubicTo(
        size.width * .82,
        size.height * .44,
        size.width * .96,
        size.height * .62,
        size.width * 1.05,
        size.height * .53,
      );
    canvas.drawPath(second, paint);
  }

  @override
  bool shouldRepaint(covariant _IncomingRideBackdropPainter oldDelegate) =>
      oldDelegate.color != color;
}


class _IncomingOfferMetricsCard extends StatelessWidget {
  const _IncomingOfferMetricsCard();

  @override
  Widget build(BuildContext context) {
    return Selector<DriverController, Map<String, dynamic>?>(
      selector: (_, controller) => controller.incomingOffer,
      builder: (context, offer, _) {
        final request = Map<String, dynamic>.from(
          (offer?['ride_requests'] as Map?) ?? const <String, dynamic>{},
        );
        final pickupKm = num.tryParse(
          '${offer?['distance_to_pickup_km'] ?? ''}',
        )?.toDouble();
        final tripKm = num.tryParse(
          '${request['estimated_distance_km'] ?? ''}',
        )?.toDouble();
        final tripMinutes = int.tryParse(
          '${request['estimated_duration_min'] ?? ''}',
        );
        final price = num.tryParse(
          '${request['estimated_price'] ?? ''}',
        )?.toDouble();

        return _DriverGlassSurface(
          borderRadius: BorderRadius.circular(23),
          elevation: 12,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
            child: Row(
              children: [
                Expanded(
                  child: _DriverMetricItem(
                    icon: Icons.account_balance_wallet_outlined,
                    color: const Color(0xFFF28A32),
                    label: 'Recebe',
                    value: _formatOfferMoney(price),
                  ),
                ),
                const _DriverMetricDivider(),
                Expanded(
                  child: _DriverMetricItem(
                    icon: Icons.near_me_rounded,
                    color: const Color(0xFF4D74F6),
                    label: 'Até embarque',
                    value: pickupKm == null
                        ? '—'
                        : '${pickupKm.toStringAsFixed(1).replaceAll('.', ',')} km',
                  ),
                ),
                const _DriverMetricDivider(),
                Expanded(
                  child: _DriverMetricItem(
                    icon: Icons.route_rounded,
                    color: const Color(0xFF7766E8),
                    label: 'Viagem',
                    value: tripKm == null
                        ? '—'
                        : '${tripKm.toStringAsFixed(1).replaceAll('.', ',')} km',
                  ),
                ),
                const _DriverMetricDivider(),
                Expanded(
                  child: _DriverMetricItem(
                    icon: Icons.timer_outlined,
                    color: const Color(0xFF20A879),
                    label: 'Tempo',
                    value: tripMinutes == null ? '—' : '$tripMinutes min',
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _IncomingOfferSnapshot {
  final Map<String, dynamic>? offer;
  final int totalSeconds;
  final double initialProgress;
  final bool started;
  final bool ready;
  final bool loading;
  final bool queueMode;
  final String? error;

  const _IncomingOfferSnapshot({
    required this.offer,
    required this.totalSeconds,
    required this.initialProgress,
    required this.started,
    required this.ready,
    required this.loading,
    required this.queueMode,
    required this.error,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _IncomingOfferSnapshot &&
          identical(offer, other.offer) &&
          totalSeconds == other.totalSeconds &&
          started == other.started &&
          ready == other.ready &&
          loading == other.loading &&
          queueMode == other.queueMode &&
          error == other.error;

  @override
  int get hashCode => Object.hash(
        identityHashCode(offer),
        totalSeconds,
        started,
        ready,
        loading,
        queueMode,
        error,
      );
}

class _IncomingRideOverlay extends StatefulWidget {
  final bool compact;
  final double availableHeight;

  const _IncomingRideOverlay({
    super.key,
    required this.compact,
    required this.availableHeight,
  });

  @override
  State<_IncomingRideOverlay> createState() => _IncomingRideOverlayState();
}

class _IncomingRideOverlayState extends State<_IncomingRideOverlay> {
  String? _scheduledOfferId;

  bool _hasRenderableOffer(Map<String, dynamic>? offer) {
    if (offer == null || (offer['id']?.toString().isEmpty ?? true)) {
      return false;
    }
    final request = offer['ride_requests'];
    if (request is! Map) return false;
    return request['pickup_address'] != null &&
        request['destination_address'] != null;
  }

  void _schedulePresentation(Map<String, dynamic>? offer) {
    if (!_hasRenderableOffer(offer)) return;
    final offerId = offer!['id']!.toString();
    if (_scheduledOfferId == offerId) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _scheduledOfferId == offerId) return;
      final controller = context.read<DriverController>();
      final current = controller.incomingOffer;
      if (!_hasRenderableOffer(current) ||
          current?['id']?.toString() != offerId) {
        return;
      }

      // O primeiro frame do card completo já foi entregue. Só agora o backend
      // abre a janela e o botão inicia a contagem regressiva.
      _scheduledOfferId = offerId;
      unawaited(HapticFeedback.mediumImpact());
      unawaited(SystemSound.play(SystemSoundType.alert));
      unawaited(controller.presentIncomingOffer(offerId));
    });
  }

  @override
  Widget build(BuildContext context) {
    return Selector<DriverController, _IncomingOfferSnapshot>(
      selector: (_, controller) => _IncomingOfferSnapshot(
        offer: controller.incomingOffer,
        totalSeconds: controller.offerCountdownDurationSeconds,
        initialProgress: controller.offerProgress,
        started: controller.offerCountdownStarted,
        ready: controller.offerCanBeAccepted,
        loading: controller.loading,
        queueMode: controller.activeRide != null,
        error: controller.error,
      ),
      builder: (context, snapshot, _) {
        final offer = snapshot.offer;
        if (!_hasRenderableOffer(offer)) {
          return const _IncomingOfferLoadingCard();
        }

        _schedulePresentation(offer);
        return _buildOfferCard(context, snapshot, offer!);
      },
    );
  }

  Widget _buildOfferCard(
    BuildContext context,
    _IncomingOfferSnapshot snapshot,
    Map<String, dynamic> offer,
  ) {
    final request = Map<String, dynamic>.from(
      (offer['ride_requests'] as Map?) ?? const <String, dynamic>{},
    );
    final offerId = offer['id']?.toString() ?? '';
    final pickupKm =
        num.tryParse('${offer['distance_to_pickup_km'] ?? ''}')?.toDouble();
    final tripMinutes =
        int.tryParse('${request['estimated_duration_min'] ?? ''}');
    final price =
        num.tryParse('${request['estimated_price'] ?? ''}')?.toDouble();

    return _buildCompactOfferCard(
      context,
      snapshot,
      offerId: offerId,
      request: request,
      price: price,
      pickupKm: pickupKm,
      tripMinutes: tripMinutes,
    );
  }

  Widget _buildCompactOfferCard(
    BuildContext context,
    _IncomingOfferSnapshot snapshot, {
    required String offerId,
    required Map<String, dynamic> request,
    required double? price,
    required double? pickupKm,
    required int? tripMinutes,
  }) {
    final pickupAddress = request['pickup_address']?.toString() ??
        'Origem não informada';
    final destinationAddress = request['destination_address']?.toString() ??
        'Destino não informado';
    final passengerName = request['passenger_name']?.toString().trim() ?? '';
    final tripKm =
        num.tryParse('${request['estimated_distance_km'] ?? ''}')?.toDouble();
    final summary = [
      if (pickupKm != null) '${_formatOfferDistance(pickupKm)} até o embarque',
      if (tripMinutes != null) '$tripMinutes min',
      if (tripKm != null) _formatOfferDistance(tripKm),
    ].join(' • ');

    void showDetails() {
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Colors.transparent,
        barrierColor: Colors.black.withOpacity(.46),
        builder: (sheetContext) => Material(
          color: AppTheme.cardColor(sheetContext),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
          clipBehavior: Clip.antiAlias,
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(22, 12, 22, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 42,
                      height: 4,
                      decoration: BoxDecoration(
                        color: AppTheme.borderColor(sheetContext),
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Detalhes da chamada',
                          style: TextStyle(
                            color: AppTheme.textColor(sheetContext),
                            fontSize: 20,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(sheetContext).pop(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                  if (passengerName.isNotEmpty) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 13,
                        vertical: 11,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.softCardColor(sheetContext),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.person_pin_circle_rounded, size: 21),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              'Passageiro: $passengerName',
                              style: TextStyle(
                                color: AppTheme.textColor(sheetContext),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ] else
                    const SizedBox(height: 12),
                  _RideOfferRoute(
                    pickup: pickupAddress,
                    destination: destinationAddress,
                    distance: tripKm,
                    price: price,
                  ),
                  const SizedBox(height: 12),
                  _DriverPaymentTermsCard(
                    method: '${request['payment_method'] ?? 'cash'}',
                    timing: '${request['payment_timing'] ?? 'postpaid'}',
                    channel: '${request['payment_channel'] ?? 'physical'}',
                    paid: '${request['payment_status'] ?? ''}' == 'paid',
                  ),
                  const SizedBox(height: 14),
                  AppButton(
                    label: 'Dispensar chamada',
                    icon: Icons.close_rounded,
                    variant: AppButtonVariant.secondary,
                    loading: snapshot.loading,
                    onPressed: () {
                      Navigator.of(sheetContext).pop();
                      context.read<DriverController>().snoozeIncomingOffer();
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return RepaintBoundary(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 560,
          maxHeight: widget.availableHeight,
        ),
        child: _DriverGlassSurface(
          borderRadius: BorderRadius.circular(25),
          elevation: 16,
          onTap: showDetails,
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              14,
              widget.compact ? 10 : 13,
              10,
              widget.compact ? 11 : 13,
            ),
            physics: const ClampingScrollPhysics(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: widget.compact ? 44 : 50,
                      height: widget.compact ? 44 : 50,
                      decoration: BoxDecoration(
                        color: AppTheme.primary.withOpacity(
                          AppTheme.isDark(context) ? .22 : .11,
                        ),
                        borderRadius: BorderRadius.circular(17),
                      ),
                      child: const Icon(
                        Icons.notifications_active_rounded,
                        color: AppTheme.primary,
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            snapshot.queueMode
                                ? 'Próxima corrida'
                                : 'Nova chamada',
                            style: TextStyle(
                              color: AppTheme.textColor(context),
                              fontSize: widget.compact ? 16 : 17,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            summary.isEmpty
                                ? 'Confira a rota antes de aceitar.'
                                : summary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: AppTheme.mutedColor(context),
                              fontSize: 12,
                              fontWeight: FontWeight.w300,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Material(
                      color: AppTheme.softCardColor(context).withOpacity(.82),
                      shape: const CircleBorder(),
                      child: InkWell(
                        onTap: showDetails,
                        customBorder: const CircleBorder(),
                        child: SizedBox(
                          width: 42,
                          height: 42,
                          child: Icon(
                            Icons.more_horiz_rounded,
                            color: AppTheme.textColor(context),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 5),
                    IconButton(
                      tooltip: 'Dispensar chamada',
                      onPressed: snapshot.loading
                          ? null
                          : () => context
                              .read<DriverController>()
                              .snoozeIncomingOffer(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                if (passengerName.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(
                        Icons.person_pin_circle_rounded,
                        size: 17,
                        color: AppTheme.primary,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Buscar $passengerName',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: AppTheme.textColor(context),
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 10),
                Text(
                  pickupAddress,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppTheme.textColor(context),
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  destinationAddress,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppTheme.mutedColor(context),
                    fontSize: 12.5,
                    fontWeight: FontWeight.w300,
                  ),
                ),
                if (snapshot.error != null) ...[
                  const SizedBox(height: 8),
                  _InlineError(message: snapshot.error!),
                ],
                const SizedBox(height: 11),
                _OfferAcceptButton(
                  offerId: offerId,
                  totalSeconds: snapshot.totalSeconds,
                  initialProgress: snapshot.initialProgress,
                  started: snapshot.started,
                  ready: snapshot.ready,
                  loading: snapshot.loading,
                  compact: widget.compact,
                  onPressed: snapshot.ready && !snapshot.loading
                      ? () => context
                          .read<DriverController>()
                          .acceptIncomingRide()
                      : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

}

class _IncomingOfferLoadingCard extends StatelessWidget {
  const _IncomingOfferLoadingCard();

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: const Color(0xFFE2E8F0)),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x26000000),
                    blurRadius: 20,
                    offset: Offset(0, 8),
                  ),
                ],
              ),
              child: const Row(
                children: [
                  SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: Color(0xFF2563EB),
                    ),
                  ),
                  SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      'Carregando os dados da chamada…',
                      style: TextStyle(
                        color: Color(0xFF111827),
                        fontSize: 16,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}

class _OfferBadge extends StatelessWidget {
  final Color background;
  final Color foreground;
  final IconData? icon;
  final String label;

  const _OfferBadge({
    required this.background,
    required this.foreground,
    required this.label,
    this.icon,
  });

  @override
  Widget build(BuildContext context) => Container(
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, color: foreground, size: 18),
              const SizedBox(width: 7),
            ],
            Text(
              label,
              style: TextStyle(
                color: foreground,
                fontSize: 15,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      );
}

class _PaymentChip extends StatelessWidget {
  final String method;
  const _PaymentChip({required this.method});

  @override
  Widget build(BuildContext context) {
    final normalized = method.toLowerCase();
    final label = normalized == 'card'
        ? 'Cartão'
        : normalized == 'pix'
            ? 'PIX'
            : 'Dinheiro';
    final icon = normalized == 'card'
        ? Icons.credit_card_rounded
        : normalized == 'pix'
            ? Icons.pix_rounded
            : Icons.payments_rounded;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xFFF4F6F8),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: const Color(0xFF374151)),
          const SizedBox(width: 5),
          Text(
            label,
            style: const TextStyle(
              color: Color(0xFF374151),
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

class _OfferRouteTimeline extends StatelessWidget {
  final String pickupTitle;
  final String pickupAddress;
  final String tripTitle;
  final String destinationAddress;

  const _OfferRouteTimeline({
    required this.pickupTitle,
    required this.pickupAddress,
    required this.tripTitle,
    required this.destinationAddress,
  });

  @override
  Widget build(BuildContext context) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 34,
            child: Column(
              children: [
                const SizedBox(height: 4),
                Container(
                  width: 12,
                  height: 12,
                  decoration: const BoxDecoration(
                    color: Colors.black,
                    shape: BoxShape.circle,
                  ),
                ),
                Container(width: 2, height: 88, color: Colors.black),
                Container(width: 13, height: 13, color: Colors.black),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  pickupTitle,
                  style: const TextStyle(
                    color: Colors.black,
                    fontSize: 18,
                    height: 1.2,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  pickupAddress,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFF626262),
                    fontSize: 16,
                    height: 1.35,
                    fontWeight: FontWeight.w300,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  tripTitle,
                  style: const TextStyle(
                    color: Colors.black,
                    fontSize: 18,
                    height: 1.2,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 5),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 26,
                      height: 26,
                      margin: const EdgeInsets.only(right: 8, top: 1),
                      decoration: const BoxDecoration(
                        color: Color(0xFFC48100),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.priority_high_rounded,
                        color: Colors.white,
                        size: 19,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        destinationAddress,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFFB47700),
                          fontSize: 16,
                          height: 1.35,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      );
}

class _OfferAcceptButton extends StatefulWidget {
  final String offerId;
  final int totalSeconds;
  final double initialProgress;
  final bool started;
  final bool ready;
  final bool loading;
  final bool compact;
  final VoidCallback? onPressed;

  const _OfferAcceptButton({
    required this.offerId,
    required this.totalSeconds,
    required this.initialProgress,
    required this.started,
    required this.ready,
    required this.loading,
    this.compact = false,
    required this.onPressed,
  });

  @override
  State<_OfferAcceptButton> createState() => _OfferAcceptButtonState();
}

class _OfferAcceptButtonState extends State<_OfferAcceptButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _progressController;

  @override
  void initState() {
    super.initState();
    _progressController = AnimationController(
      vsync: this,
      duration: Duration(seconds: math.max(1, widget.totalSeconds)),
      value: widget.initialProgress.clamp(0.0, 1.0).toDouble(),
    );
    if (widget.started && !widget.loading) {
      _startFrom(widget.initialProgress);
    }
  }

  @override
  void didUpdateWidget(covariant _OfferAcceptButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    final offerChanged = oldWidget.offerId != widget.offerId;
    if (offerChanged) {
      _progressController.stop();
      _progressController.duration =
          Duration(seconds: math.max(1, widget.totalSeconds));
      _progressController.value = widget.initialProgress.clamp(0.0, 1.0).toDouble();
    }

    if (widget.loading && !oldWidget.loading) {
      _progressController.stop();
      return;
    }

    if (widget.started &&
        !widget.loading &&
        (!oldWidget.started || oldWidget.loading || offerChanged)) {
      _startFrom(widget.initialProgress);
    }
  }

  void _startFrom(double progress) {
    _progressController.duration =
        Duration(seconds: math.max(1, widget.totalSeconds));
    _progressController.reverse(from: progress.clamp(0.0, 1.0).toDouble());
  }

  @override
  void dispose() {
    _progressController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        enabled: widget.onPressed != null,
        label: widget.ready
            ? 'Aceitar corrida'
            : 'Preparando chamada',
        child: SizedBox(
          height: widget.compact ? 56 : 72,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: widget.onPressed,
              child: Ink(
                decoration: BoxDecoration(
                  color: const Color(0xFF4C8DF6),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: const Color(0xFF2563EB),
                    width: 2,
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: AnimatedBuilder(
                    animation: _progressController,
                    builder: (context, _) {
                      final seconds = widget.started
                          ? math.max(
                              0,
                              (_progressController.value *
                                      widget.totalSeconds)
                                  .ceil(),
                            )
                          : widget.totalSeconds;
                      return Stack(
                        fit: StackFit.expand,
                        children: [
                          Align(
                            alignment: Alignment.centerLeft,
                            child: FractionallySizedBox(
                              widthFactor:
                                  _progressController.value.clamp(0.0, 1.0).toDouble(),
                              child: DecoratedBox(
                                decoration: const BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [
                                      Color(0xFF0B49D8),
                                      Color(0xFF1F65ED),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          if (widget.loading)
                            const Center(
                              child: SizedBox(
                                width: 26,
                                height: 26,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.5,
                                  color: Colors.white,
                                ),
                              ),
                            )
                          else
                            Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    widget.started ? 'Aceitar' : 'Preparando',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: widget.compact ? 18 : 21,
                                      height: 1.0,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                  SizedBox(height: widget.compact ? 3 : 5),
                                  Text(
                                    widget.started ? '${seconds}s' : 'rota e chamada',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: widget.compact ? 12 : 14,
                                      height: 1.0,
                                      fontWeight: FontWeight.w400,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}

String _formatOfferMoney(double? value) {
  if (value == null) return 'R\$ —';
  return 'R\$ ${value.toStringAsFixed(2).replaceAll('.', ',')}';
}

String _formatOfferDistance(double? value) {
  if (value == null) return 'distância indisponível';
  return '${value.toStringAsFixed(1).replaceAll('.', ',')} km';
}


class _DriverGlassSurface extends StatelessWidget {
  final Widget child;
  final BorderRadius borderRadius;
  final double elevation;
  final VoidCallback? onTap;

  const _DriverGlassSurface({
    required this.child,
    required this.borderRadius,
    this.elevation = 12,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark(context);
    final surface = isDark
        ? const Color(0xFF10131A).withOpacity(.68)
        : Colors.white.withOpacity(.80);
    final border = isDark
        ? Colors.white.withOpacity(.13)
        : Colors.white.withOpacity(.76);

    return Material(
      elevation: elevation,
      shadowColor: Colors.black.withOpacity(isDark ? .34 : .13),
      color: Colors.transparent,
      borderRadius: borderRadius,
      child: ClipRRect(
        borderRadius: borderRadius,
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 13, sigmaY: 13),
          child: Material(
            color: surface,
            child: InkWell(
              onTap: onTap,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: borderRadius,
                  border: Border.all(color: border, width: .8),
                ),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}


class _DriverSearchMetricsCard extends StatelessWidget {
  final DriverController controller;

  const _DriverSearchMetricsCard({required this.controller});

  @override
  Widget build(BuildContext context) {
    final checkedAt = controller.lastOfferCheckAt;
    final checkedLabel = checkedAt == null
        ? 'Agora'
        : '${checkedAt.hour.toString().padLeft(2, '0')}:${checkedAt.minute.toString().padLeft(2, '0')}';

    return _DriverGlassSurface(
      borderRadius: BorderRadius.circular(22),
      elevation: 11,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _DriverVerticalMetricItem(
              icon: Icons.wifi_tethering_rounded,
              color: const Color(0xFF20A879),
              label: 'Status',
              value: controller.online ? 'Online' : 'Offline',
            ),
            const _DriverVerticalMetricDivider(),
            _DriverVerticalMetricItem(
              icon: Icons.notifications_active_outlined,
              color: const Color(0xFF7766E8),
              label: 'Chamadas',
              value: '${controller.pendingOffersCount}',
            ),
            const _DriverVerticalMetricDivider(),
            _DriverVerticalMetricItem(
              icon: Icons.gps_fixed_rounded,
              color: const Color(0xFF4D74F6),
              label: 'GPS',
              value: controller.currentPosition == null ? 'Buscando' : 'Ativo',
            ),
            const _DriverVerticalMetricDivider(),
            _DriverVerticalMetricItem(
              icon: Icons.update_rounded,
              color: const Color(0xFFF28A32),
              label: 'Atualizado',
              value: checkedLabel,
            ),
          ],
        ),
      ),
    );
  }
}

class _CompactDriverSearchCard extends StatelessWidget {
  final VoidCallback onMore;

  const _CompactDriverSearchCard({required this.onMore});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<DriverController>();
    final hasOffers = controller.pendingOffersCount > 0;
    final title = controller.loading
        ? 'Atualizando área de busca...'
        : hasOffers
            ? 'Chamadas próximas encontradas'
            : 'Buscando chamadas...';
    final subtitle = controller.matchingMessage ??
        (hasOffers
            ? 'Preparando a próxima oferta disponível para você.'
            : 'Mantenha o app online e siga para uma área movimentada.');

    return _DriverGlassSurface(
      borderRadius: BorderRadius.circular(25),
      elevation: 15,
      onTap: onMore,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 13, 10, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Container(
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    color: AppTheme.primary.withOpacity(
                      AppTheme.isDark(context) ? .22 : .11,
                    ),
                    borderRadius: BorderRadius.circular(17),
                  ),
                  child: const Icon(
                    Icons.radar_rounded,
                    color: AppTheme.primary,
                    size: 25,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AppTheme.textColor(context),
                          fontSize: 16.5,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -.2,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AppTheme.mutedColor(context),
                          fontSize: 12,
                          height: 1.25,
                          fontWeight: FontWeight.w300,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Material(
                  color: AppTheme.softCardColor(context).withOpacity(.82),
                  shape: const CircleBorder(),
                  child: InkWell(
                    onTap: onMore,
                    customBorder: const CircleBorder(),
                    child: SizedBox(
                      width: 44,
                      height: 44,
                      child: Icon(
                        Icons.more_horiz_rounded,
                        color: AppTheme.textColor(context),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: const LinearProgressIndicator(
                minHeight: 4,
                backgroundColor: Color(0x336558E8),
                valueColor: AlwaysStoppedAnimation<Color>(AppTheme.primary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DriverRideMetricsCard extends StatelessWidget {
  final DriverController controller;

  const _DriverRideMetricsCard({required this.controller});

  @override
  Widget build(BuildContext context) {
    final ride = controller.activeRide!;
    final distance = controller.activeRouteDistanceKm ??
        (ride.distanceToDestinationM == null
            ? ride.distanceKm?.toDouble()
            : ride.distanceToDestinationM!.toDouble() / 1000) ??
        0;
    final duration = controller.activeRouteDurationMin ?? ride.durationMin ?? 0;
    final safeDuration = duration < 0 ? 0 : duration;
    final arrival = DateTime.now().add(Duration(minutes: safeDuration));
    final arrivalLabel = duration <= 0
        ? 'Agora'
        : '${arrival.hour.toString().padLeft(2, '0')}:${arrival.minute.toString().padLeft(2, '0')}';
    final earning = (ride.driverEarning ?? ride.finalPrice)?.toDouble();

    return _DriverGlassSurface(
      borderRadius: BorderRadius.circular(22),
      elevation: 11,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _DriverVerticalMetricItem(
              icon: Icons.route_rounded,
              color: const Color(0xFF4D74F6),
              label: 'Faltam',
              value: '${math.max(0, distance).toStringAsFixed(1).replaceAll('.', ',')} km',
            ),
            const _DriverVerticalMetricDivider(),
            _DriverVerticalMetricItem(
              icon: Icons.schedule_rounded,
              color: const Color(0xFF7766E8),
              label: 'Chegada',
              value: arrivalLabel,
            ),
            const _DriverVerticalMetricDivider(),
            _DriverVerticalMetricItem(
              icon: Icons.timer_outlined,
              color: const Color(0xFF20A879),
              label: 'Em',
              value: '$safeDuration min',
            ),
            const _DriverVerticalMetricDivider(),
            _DriverVerticalMetricItem(
              icon: Icons.account_balance_wallet_outlined,
              color: const Color(0xFFF28A32),
              label: 'Recebe',
              value: earning == null
                  ? 'R\$ —'
                  : 'R\$ ${earning.toStringAsFixed(2).replaceAll('.', ',')}',
            ),
          ],
        ),
      ),
    );
  }
}

class _DriverVerticalMetricItem extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final String value;

  const _DriverVerticalMetricItem({
    required this.icon,
    required this.color,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Container(
            width: 29,
            height: 29,
            decoration: BoxDecoration(
              color: color.withOpacity(AppTheme.isDark(context) ? .20 : .11),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 15.5, color: color),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppTheme.mutedColor(context),
                    fontSize: 9.5,
                    fontWeight: FontWeight.w300,
                  ),
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    value,
                    maxLines: 1,
                    style: TextStyle(
                      color: AppTheme.textColor(context),
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -.15,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DriverVerticalMetricDivider extends StatelessWidget {
  const _DriverVerticalMetricDivider();

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        height: 1,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        color: AppTheme.borderColor(context).withOpacity(.55),
      );
}

class _DriverMetricItem extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final String value;

  const _DriverMetricItem({
    required this.icon,
    required this.color,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 29,
          height: 29,
          decoration: BoxDecoration(
            color: color.withOpacity(AppTheme.isDark(context) ? .20 : .11),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 15.5, color: color),
        ),
        const SizedBox(height: 5),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: AppTheme.mutedColor(context),
            fontSize: 9.5,
            fontWeight: FontWeight.w300,
          ),
        ),
        const SizedBox(height: 2),
        SizedBox(
          height: 20,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              maxLines: 1,
              style: TextStyle(
                color: AppTheme.textColor(context),
                fontSize: 15,
                fontWeight: FontWeight.w600,
                letterSpacing: -.2,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _DriverMetricDivider extends StatelessWidget {
  const _DriverMetricDivider();

  @override
  Widget build(BuildContext context) => Container(
        width: 1,
        height: 48,
        color: AppTheme.borderColor(context).withOpacity(.72),
      );
}

class _CompactDriverRideCard extends StatelessWidget {
  final VoidCallback onMore;

  const _CompactDriverRideCard({required this.onMore});

  String _clientName(Map<String, dynamic>? data) {
    for (final key in const ['name', 'full_name', 'display_name']) {
      final value = data?[key]?.toString().trim();
      if (value != null && value.isNotEmpty) return value;
    }
    return 'Cliente';
  }

  String _clientInitials(String name) {
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .toList();
    if (parts.isEmpty) return 'C';
    if (parts.length == 1) return parts.first.substring(0, 1).toUpperCase();
    return '${parts.first.substring(0, 1)}${parts.last.substring(0, 1)}'
        .toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<DriverController>();
    final ride = controller.activeRide!;
    final clientName = _clientName(controller.activeClientData);
    final clientInitials = _clientInitials(clientName);
    final inProgress = ride.status == 'in_progress';
    final arrived = ride.status == 'driver_arrived';
    final requiresPaymentBeforeStart = arrived &&
        ride.paymentTiming == 'prepaid' &&
        ride.paymentStatus != 'paid';

    final title = inProgress
        ? 'Corrida em andamento'
        : arrived
            ? 'Cliente no embarque'
            : 'Indo buscar o cliente';
    final target = inProgress
        ? (ride.destinationAddress ?? 'Destino da corrida')
        : (ride.pickupAddress ?? 'Local de embarque');
    final distance = controller.activeRouteDistanceKm ??
        (ride.distanceToDestinationM == null
            ? null
            : ride.distanceToDestinationM!.toDouble() / 1000);

    final actionLabel = inProgress
        ? 'Finalizar'
        : arrived
            ? (requiresPaymentBeforeStart ? 'Pagamento' : 'Embarcar')
            : 'Cheguei';
    final actionIcon = inProgress
        ? Icons.flag_rounded
        : arrived
            ? (requiresPaymentBeforeStart
                ? Icons.payments_rounded
                : Icons.pin_outlined)
            : Icons.person_pin_circle_rounded;

    Future<void> runPrimaryAction() async {
      if (inProgress) {
        await _requestFinishRide(context);
        return;
      }
      if (arrived) {
        if (requiresPaymentBeforeStart) {
          onMore();
          return;
        }
        await _requestBoardingCodeAndStart(context);
        return;
      }
      await context.read<DriverController>().markArrivedAtPickup();
    }

    return _DriverGlassSurface(
      borderRadius: BorderRadius.circular(25),
      elevation: 15,
      onTap: onMore,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 13, 10, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Container(
                  width: 50,
                  height: 50,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppTheme.primary.withOpacity(
                      AppTheme.isDark(context) ? .24 : .12,
                    ),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: AppTheme.primary.withOpacity(.28),
                    ),
                  ),
                  child: Text(
                    clientInitials,
                    style: const TextStyle(
                      color: AppTheme.primary,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        clientName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AppTheme.textColor(context),
                          fontSize: 16.5,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -.2,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AppTheme.mutedColor(context),
                          fontSize: 11.5,
                          fontWeight: FontWeight.w300,
                        ),
                      ),
                    ],
                  ),
                ),
                if (distance != null) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.softCardColor(context).withOpacity(.72),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      '${math.max(0, distance).toStringAsFixed(1).replaceAll('.', ',')} km',
                      style: TextStyle(
                        color: AppTheme.textColor(context),
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: 7),
                Material(
                  color: AppTheme.softCardColor(context).withOpacity(.82),
                  shape: const CircleBorder(),
                  child: InkWell(
                    onTap: onMore,
                    customBorder: const CircleBorder(),
                    child: SizedBox(
                      width: 42,
                      height: 42,
                      child: Icon(
                        Icons.more_horiz_rounded,
                        color: AppTheme.textColor(context),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 9),
            Row(
              children: [
                Icon(
                  inProgress
                      ? Icons.location_on_outlined
                      : Icons.person_pin_circle_outlined,
                  size: 16,
                  color: AppTheme.primary,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    target,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppTheme.mutedColor(context),
                      fontSize: 12,
                      fontWeight: FontWeight.w300,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: FilledButton.icon(
                onPressed: controller.loading
                    ? null
                    : () => unawaited(runPrimaryAction()),
                icon: controller.loading
                    ? const SizedBox(
                        width: 17,
                        height: 17,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Icon(actionIcon, size: 18),
                label: Text(actionLabel),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActiveDriverRideSheet extends StatelessWidget {
  const _ActiveDriverRideSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<DriverController>();
    final ride = controller.activeRide!;
    final inProgress = ride.status == 'in_progress';
    final arrived = ride.status == 'driver_arrived';
    final completed = ride.status == 'completed';
    final cancelled = ride.status == 'cancelled';
    final requiresPaymentBeforeStart =
        arrived &&
        ride.paymentTiming == 'prepaid' &&
        ride.paymentStatus != 'paid';

    final title = completed
        ? 'Corrida finalizada'
        : cancelled
            ? 'Corrida cancelada'
            : inProgress
                ? 'Corrida em andamento'
                : arrived
                    ? 'Aguardando embarque'
                    : 'A caminho do cliente';
    final badge = completed
        ? 'Finalizada'
        : cancelled
            ? 'Cancelada'
            : inProgress
                ? 'Em viagem'
                : arrived
                    ? 'No local'
                    : 'A caminho';

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        _NavigationEtaPanel(controller: controller),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(child: Text(title, style: Theme.of(context).textTheme.titleLarge)),
            StatusBadge(
              label: badge,
              color: completed
                  ? const Color(0xFF16A34A)
                  : cancelled
                      ? const Color(0xFFDC2626)
                      : AppTheme.primary,
              icon: completed
                  ? Icons.check_rounded
                  : cancelled
                      ? Icons.close_rounded
                      : arrived
                          ? Icons.person_pin_circle_rounded
                          : Icons.route_rounded,
            ),
          ],
        ),
        const SizedBox(height: 16),
        _RideOfferRoute(
          pickup: ride.pickupAddress ?? 'Origem',
          destination: ride.destinationAddress ?? 'Destino',
          distance: controller.activeRouteDistanceKm ?? ride.distanceKm,
          price: ride.finalPrice,
        ),
        const SizedBox(height: 10),
        _DriverPaymentTermsCard(
          method: ride.paymentMethod ?? 'cash',
          timing: ride.paymentTiming ?? 'postpaid',
          channel: ride.paymentChannel ?? 'physical',
          paid: ride.paymentStatus == 'paid',
        ),
        if (arrived) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppTheme.isDark(context) ? const Color(0xFF202020) : const Color(0xFFF4F4F4),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppTheme.borderColor(context)),
            ),
            child: const Row(
              children: [
                Icon(Icons.pin_outlined),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Peça ao cliente o código de 4 dígitos para confirmar o embarque.',
                    style: TextStyle(fontWeight: FontWeight.w300),
                  ),
                ),
              ],
            ),
          ),
        ],
        if (controller.error != null) ...[
          const SizedBox(height: 12),
          _InlineError(message: controller.error!),
        ],
        if (requiresPaymentBeforeStart &&
            ride.paymentChannel == 'physical') ...[
          const SizedBox(height: 12),
          AppButton(
            label: 'Confirmar pagamento recebido',
            icon: ride.paymentMethod == 'pix'
                ? Icons.pix_rounded
                : ride.paymentMethod == 'card'
                    ? Icons.point_of_sale_rounded
                    : Icons.payments_rounded,
            loading: controller.loading,
            onPressed: () => _confirmPhysicalReceived(context, ride),
          ),
        ],
        if (!completed && !cancelled) ...[
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: AppButton(label: 'Segurança', icon: Icons.shield_outlined, variant: AppButtonVariant.ghost, onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DriverSafetyPage())))),
            const SizedBox(width: 10),
            Expanded(child: AppButton(label: inProgress ? 'Interromper' : 'Cancelar', icon: Icons.close_rounded, variant: AppButtonVariant.ghost, onPressed: () => DriverRideCancellationSheet.show(context))),
          ]),
        ],
        const SizedBox(height: 16),
        if (completed || cancelled)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (completed &&
                  ride.paymentChannel == 'physical' &&
                  ride.paymentStatus != 'paid') ...[
                AppButton(
                  label: 'Confirmar pagamento recebido',
                  icon: ride.paymentMethod == 'pix'
                      ? Icons.pix_rounded
                      : ride.paymentMethod == 'card'
                          ? Icons.point_of_sale_rounded
                          : Icons.payments_rounded,
                  loading: controller.loading,
                  onPressed: () => _confirmPhysicalReceived(context, ride),
                ),
                const SizedBox(height: 10),
              ] else if (completed) ...[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppTheme.softCardColor(context),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AppTheme.borderColor(context)),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        ride.paymentStatus == 'paid'
                            ? Icons.verified_rounded
                            : Icons.schedule_rounded,
                        color: ride.paymentStatus == 'paid'
                            ? const Color(0xFF15803D)
                            : const Color(0xFFD97706),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          ride.paymentStatus == 'paid'
                              ? 'Pagamento confirmado'
                              : ride.paymentChannel == 'online'
                                  ? 'Pagamento online pendente do cliente'
                                  : 'Confirmação física pendente',
                          style: const TextStyle(fontWeight: FontWeight.w400),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],
              AppButton(
                label: 'Voltar para chamadas',
                icon: Icons.radar_rounded,
                variant: AppButtonVariant.secondary,
                onPressed: () => context.read<DriverController>().clearCompletedRideAndSearch(),
              ),
            ],
          )
        else if (arrived)
          Row(
            children: [
              Expanded(
                child: AppButton(
                  label: 'Navegação',
                  icon: Icons.navigation_rounded,
                  variant: AppButtonVariant.secondary,
                  onPressed: () => _showExternalNavigationPicker(context, controller),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: AppButton(
                  label: 'Confirmar embarque',
                  icon: Icons.pin_outlined,
                  loading: controller.loading,
                  onPressed: requiresPaymentBeforeStart
                      ? null
                      : () => _requestBoardingCodeAndStart(context),
                ),
              ),
            ],
          )
        else if (inProgress)
          Row(
            children: [
              Expanded(
                child: AppButton(
                  label: 'Abrir mapa',
                  icon: Icons.navigation_rounded,
                  variant: AppButtonVariant.secondary,
                  onPressed: () => _showExternalNavigationPicker(context, controller),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: AppButton(
                  label: 'Finalizar corrida',
                  icon: Icons.flag_rounded,
                  loading: controller.loading,
                  onPressed: () => _requestFinishRide(context),
                ),
              ),
            ],
          )
        else
          Row(
            children: [
              Expanded(
                child: AppButton(
                  label: 'Navegar',
                  icon: Icons.navigation_rounded,
                  variant: AppButtonVariant.secondary,
                  onPressed: () => _showExternalNavigationPicker(context, controller),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: AppButton(
                  label: 'Cheguei',
                  icon: Icons.person_pin_circle_rounded,
                  loading: controller.loading,
                  onPressed: () => context.read<DriverController>().markArrivedAtPickup(),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

Future<void> _requestFinishRide(BuildContext context) async {
  final controller = context.read<DriverController>();
  final distance = controller.distanceToDestinationMeters;
  final decision = await showModalBottomSheet<_FinishDecision>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _FinishRideSheet(distanceMeters: distance),
  );
  if (decision == null || !context.mounted) return;
  final success = await context.read<DriverController>().finishActiveRide(
    reasonCode: decision.reasonCode,
    reasonText: decision.reasonText,
  );
  if (success && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Corrida finalizada e registrada.')),
    );
  }
}

Future<void> _confirmPhysicalReceived(
  BuildContext context,
  RideModel ride,
) async {
  final referenceController = TextEditingController();
  var checked = false;
  final result = await showModalBottomSheet<Map<String, String?>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => StatefulBuilder(
      builder: (context, setSheetState) {
        final requiresReference =
            ride.paymentMethod == 'pix' || ride.paymentMethod == 'card';
        final canConfirm = checked &&
            (!requiresReference ||
                referenceController.text.trim().length >= 4);
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: Material(
            color: AppTheme.cardColor(context),
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(28),
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(22, 14, 22, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Confirmar recebimento',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 7),
                  Text(
                    'Esta ação registra seu usuário, horário, corrida e dados do comprovante para auditoria. Confirme somente após conferir o valor integral.',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  if (requiresReference) ...[
                    const SizedBox(height: 16),
                    TextField(
                      controller: referenceController,
                      autofocus: true,
                      textCapitalization: TextCapitalization.characters,
                      decoration: InputDecoration(
                        labelText: ride.paymentMethod == 'pix'
                            ? 'TxID ou identificador do PIX'
                            : 'NSU ou código da maquininha',
                        hintText: 'Informe ao menos 4 caracteres',
                        prefixIcon: Icon(
                          ride.paymentMethod == 'pix'
                              ? Icons.pix_rounded
                              : Icons.point_of_sale_rounded,
                        ),
                      ),
                      onChanged: (_) => setSheetState(() {}),
                    ),
                  ],
                  const SizedBox(height: 10),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: checked,
                    title: const Text('Conferi o valor e o recebimento'),
                    subtitle: const Text(
                      'Uma confirmação falsa poderá ser revisada pela operação.',
                    ),
                    onChanged: (value) =>
                        setSheetState(() => checked = value == true),
                  ),
                  const SizedBox(height: 12),
                  AppButton(
                    label: 'Confirmar pagamento',
                    icon: Icons.verified_rounded,
                    onPressed: canConfirm
                        ? () => Navigator.of(sheetContext).pop({
                              'reference':
                                  referenceController.text.trim().isEmpty
                                      ? null
                                      : referenceController.text.trim(),
                              'note': 'Valor integral conferido pelo motorista.',
                            })
                        : null,
                  ),
                  const SizedBox(height: 10),
                  AppButton(
                    label: 'Voltar sem confirmar',
                    variant: AppButtonVariant.secondary,
                    onPressed: () => Navigator.of(sheetContext).pop(),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
  referenceController.dispose();
  if (result == null || !context.mounted) return;
  final success = await context.read<DriverController>().confirmDriverPayment(
    receiptReference: result['reference'],
    confirmationNote: result['note'],
  );
  if (success && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Pagamento físico confirmado.')),
    );
  }
}

class _DriverPaymentTermsCard extends StatelessWidget {
  final String method;
  final String timing;
  final String channel;
  final bool paid;
  const _DriverPaymentTermsCard({
    required this.method,
    required this.timing,
    required this.channel,
    required this.paid,
  });

  @override
  Widget build(BuildContext context) {
    final methodLabel =
        method == 'card' ? 'Cartão' : method == 'cash' ? 'Dinheiro' : 'PIX';
    final timingLabel = timing == 'prepaid' ? 'Pré' : 'Pós';
    final channelLabel = channel == 'online' ? 'Online' : 'Físico';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
      decoration: BoxDecoration(
        color: AppTheme.softCardColor(context),
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: AppTheme.borderColor(context)),
      ),
      child: Row(
        children: [
          Icon(
            paid
                ? Icons.verified_rounded
                : method == 'pix'
                    ? Icons.pix_rounded
                    : method == 'card'
                        ? Icons.credit_card_rounded
                        : Icons.payments_rounded,
            color: paid ? const Color(0xFF15803D) : AppTheme.primary,
            size: 21,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '$methodLabel · $timingLabel · $channelLabel',
              style: const TextStyle(fontWeight: FontWeight.w400),
            ),
          ),
          Text(
            paid ? 'Pago' : channel == 'physical' ? 'Você confirma' : 'Gateway',
            style: TextStyle(
              color: paid
                  ? const Color(0xFF15803D)
                  : AppTheme.mutedColor(context),
              fontWeight: FontWeight.w300,
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }
}

class _FinishDecision {
  final String reasonCode;
  final String? reasonText;
  const _FinishDecision({required this.reasonCode, this.reasonText});
}

class _FinishRideSheet extends StatefulWidget {
  final double? distanceMeters;
  const _FinishRideSheet({required this.distanceMeters});

  @override
  State<_FinishRideSheet> createState() => _FinishRideSheetState();
}

class _FinishRideSheetState extends State<_FinishRideSheet> {
  final otherController = TextEditingController();
  String? selectedReason;

  @override
  void dispose() {
    otherController.dispose();
    super.dispose();
  }

  bool get canSubmit =>
      selectedReason == 'client_requested' ||
      (selectedReason == 'other' && otherController.text.trim().length >= 3);

  String get distanceLabel {
    final distance = widget.distanceMeters;
    if (distance == null) return 'Distância até o destino indisponível';
    if (distance < 1000) return '${distance.round()} m restantes';
    return '${(distance / 1000).toStringAsFixed(1).replaceAll('.', ',')} km restantes';
  }

  @override
  Widget build(BuildContext context) {
    final withinThreshold = widget.distanceMeters != null && widget.distanceMeters! <= 500;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Material(
        color: AppTheme.cardColor(context),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        clipBehavior: Clip.antiAlias,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 12, 22, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppTheme.borderColor(context),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      color: const Color(0xFFD97706).withOpacity(.10),
                      borderRadius: BorderRadius.circular(15),
                    ),
                    child: const Icon(Icons.flag_outlined, color: Color(0xFFD97706)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Finalizar corrida?', style: Theme.of(context).textTheme.titleLarge),
                        Text(
                          distanceLabel,
                          style: const TextStyle(color: Color(0xFFD97706), fontWeight: FontWeight.w400),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                withinThreshold
                    ? 'Você está a menos de 500 m do destino. Confirme a solicitação e informe o motivo da finalização.'
                    : 'Você ainda está distante do destino. A finalização ficará registrada para auditoria.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 18),
              Text('Motivo', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 10),
              RadioListTile<String>(
                value: 'client_requested',
                groupValue: selectedReason,
                contentPadding: EdgeInsets.zero,
                title: const Text('Cliente solicitou'),
                subtitle: const Text('O cliente pediu para encerrar neste local.'),
                onChanged: (value) => setState(() => selectedReason = value),
              ),
              RadioListTile<String>(
                value: 'other',
                groupValue: selectedReason,
                contentPadding: EdgeInsets.zero,
                title: const Text('Outros'),
                subtitle: const Text('Informe o que aconteceu.'),
                onChanged: (value) => setState(() => selectedReason = value),
              ),
              if (selectedReason == 'other') ...[
                const SizedBox(height: 8),
                TextField(
                  controller: otherController,
                  autofocus: true,
                  minLines: 2,
                  maxLines: 4,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Descreva o motivo',
                    hintText: 'Ex.: acesso ao destino bloqueado',
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ],
              const SizedBox(height: 18),
              AppButton(
                label: 'Confirmar finalização',
                icon: Icons.check_rounded,
                onPressed: canSubmit
                    ? () => Navigator.of(context).pop(
                          _FinishDecision(
                            reasonCode: selectedReason!,
                            reasonText: selectedReason == 'other'
                                ? otherController.text.trim()
                                : null,
                          ),
                        )
                    : null,
              ),
              const SizedBox(height: 10),
              AppButton(
                label: 'Continuar corrida',
                variant: AppButtonVariant.secondary,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> _requestBoardingCodeAndStart(BuildContext context) async {
  final code = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    requestFocus: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const _BoardingCodeSheet(),
  );

  if (code == null || !context.mounted) return;
  final success = await context.read<DriverController>().startActiveRide(boardingCode: code);
  if (success && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Embarque confirmado. Corrida iniciada.')),
    );
  }
}

class _BoardingCodeSheet extends StatefulWidget {
  const _BoardingCodeSheet();

  @override
  State<_BoardingCodeSheet> createState() => _BoardingCodeSheetState();
}

class _BoardingCodeSheetState extends State<_BoardingCodeSheet> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  bool _canSubmit = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _submit() {
    final code = _controller.text.trim();
    if (code.length != 4) return;
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).pop(code);
  }

  @override
  Widget build(BuildContext context) {
    final keyboardHeight = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: keyboardHeight),
      child: Material(
        color: AppTheme.cardColor(context),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 12, 22, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppTheme.borderColor(context),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                'Confirmar embarque',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 6),
              Text(
                'Digite o código de 4 dígitos exibido no app do cliente.',
                style: TextStyle(
                  color: AppTheme.mutedColor(context),
                  fontWeight: FontWeight.w300,
                ),
              ),
              const SizedBox(height: 18),
              TextField(
                controller: _controller,
                focusNode: _focusNode,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(4),
                ],
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 28,
                  letterSpacing: 12,
                  fontWeight: FontWeight.w500,
                ),
                decoration: const InputDecoration(
                  counterText: '',
                  hintText: '0000',
                ),
                onChanged: (value) {
                  final canSubmit = value.length == 4;
                  if (_canSubmit != canSubmit) {
                    setState(() => _canSubmit = canSubmit);
                  }
                },
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 18),
              AppButton(
                label: 'Iniciar corrida',
                icon: Icons.play_arrow_rounded,
                onPressed: _canSubmit ? _submit : null,
              ),
              const SizedBox(height: 10),
              AppButton(
                label: 'Cancelar',
                variant: AppButtonVariant.secondary,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}


class _NavigationTarget {
  final RideModel ride;
  final bool headingToPickup;
  final double lat;
  final double lng;
  final bool motorcycle;
  final String destinationName;

  const _NavigationTarget({
    required this.ride,
    required this.headingToPickup,
    required this.lat,
    required this.lng,
    required this.motorcycle,
    required this.destinationName,
  });
}

_NavigationTarget? _resolveNavigationTarget(DriverController controller) {
  final ride = controller.activeRide;
  if (ride == null) return null;
  final headingToPickup = controller.isHeadingToPickup;
  final lat = headingToPickup ? ride.pickupLat : ride.destinationLat;
  final lng = headingToPickup ? ride.pickupLng : ride.destinationLng;
  if (lat == null || lng == null) return null;
  final pickupName = ride.pickupAddress?.trim();
  final destinationName = ride.destinationAddress?.trim();
  return _NavigationTarget(
    ride: ride,
    headingToPickup: headingToPickup,
    lat: lat,
    lng: lng,
    motorcycle: (ride.vehicleCategory ?? '').toLowerCase().contains('moto'),
    destinationName: headingToPickup
        ? (pickupName?.isNotEmpty == true ? pickupName! : 'Local do cliente')
        : (destinationName?.isNotEmpty == true
            ? destinationName!
            : 'Destino da corrida'),
  );
}

Future<bool> _launchNavigationProvider(
  BuildContext context,
  DriverController controller,
  NavigationProvider provider,
) async {
  final target = _resolveNavigationTarget(controller);
  if (target == null) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('O destino da navegação não possui coordenadas.'),
        ),
      );
    }
    return false;
  }

  try {
    switch (provider) {
      case NavigationProvider.mapbox:
        // Hotfix 10.40.6: a navegação Mapbox passa a ocupar o mapa principal
        // da tela Flutter. O MapWidget continua sendo uma PlatformView nativa
        // Android, porém sem abrir uma segunda Activity por cima do app. Assim
        // NAV/TOP, 2D/3D, voz, recentralização e o bottom sheet permanecem na
        // UI antiga, enquanto o mapa usa a renderização nativa do Mapbox.
        await controller.refreshAndSendLocation();
        break;
      case NavigationProvider.waze:
        final opened = await const ExternalNavigationService().openWaze(
          lat: target.lat,
          lng: target.lng,
        );
        if (!opened) throw Exception('Não foi possível abrir o Waze.');
        break;
      case NavigationProvider.googleMaps:
        final opened = await const ExternalNavigationService().openGoogleMaps(
          lat: target.lat,
          lng: target.lng,
          motorcycle: target.motorcycle,
        );
        if (!opened) throw Exception('Não foi possível abrir o Google Maps.');
        break;
    }
    return true;
  } on NativeMapboxNavigationException catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(error.message)));
    }
  } catch (error) {
    if (context.mounted) {
      final message = error.toString().replaceFirst('Exception: ', '');
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    }
  }
  return false;
}

Future<void> _openMapboxFreeDrive(
  BuildContext context,
  DriverController controller,
) async {
  final darkTheme = AppTheme.isDark(context);
  try {
    final navigation = const NativeMapboxNavigationService();
    if (!await navigation.isAvailable()) {
      throw const NativeMapboxNavigationException(
        code: 'not_available',
        message: 'O Free Drive Mapbox não está disponível nesta instalação.',
      );
    }
    final result = await navigation.startFreeDrive(
      originLat: controller.currentPosition?.lat,
      originLng: controller.currentPosition?.lng,
      originBearing: controller.navigationCameraBearing,
      darkTheme: darkTheme,
    );
    if (!result.completed && result.reason != null) {
      throw NativeMapboxNavigationException(
        code: 'free_drive_failed',
        message: 'Não foi possível abrir o Free Drive (${result.reason}).',
      );
    }
  } on NativeMapboxNavigationException catch (error) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(error.message)),
    );
  } catch (_) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Não foi possível abrir o Free Drive.')),
    );
  }
}

Future<void> _showExternalNavigationPicker(
  BuildContext context,
  DriverController controller,
) async {
  final target = _resolveNavigationTarget(controller);
  if (target == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('O destino da navegação não possui coordenadas.'),
      ),
    );
    return;
  }

  final targetLabel =
      target.headingToPickup ? 'local do cliente' : 'destino da corrida';

  await showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    backgroundColor: AppTheme.cardColor(context),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
    ),
    builder: (sheetContext) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 42,
              height: 4,
              decoration: BoxDecoration(
                color: AppTheme.borderColor(sheetContext),
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Text(
            'Abrir navegação',
            style: Theme.of(sheetContext).textTheme.titleLarge,
          ),
          const SizedBox(height: 4),
          Text(
            'Escolha como chegar ao $targetLabel. A preferência automática fica nas configurações.',
            style: Theme.of(sheetContext).textTheme.bodyMedium,
          ),
          const SizedBox(height: 16),
          _NavigationAppTile(
            icon: Icons.navigation_rounded,
            title: 'Mapbox Navigation nativo',
            subtitle: target.motorcycle
                ? 'GPS nativo, map matching, reroute e câmera para moto'
                : 'GPS nativo, seta fluida, reroute e rotas alternativas',
            onTap: () {
              Navigator.of(sheetContext).pop();
              unawaited(
                _launchNavigationProvider(
                  context,
                  controller,
                  NavigationProvider.mapbox,
                ),
              );
            },
          ),
          const SizedBox(height: 10),
          _NavigationAppTile(
            icon: Icons.navigation_rounded,
            title: 'Waze',
            subtitle: 'Navegação com trânsito em tempo real',
            onTap: () {
              Navigator.of(sheetContext).pop();
              unawaited(
                _launchNavigationProvider(
                  context,
                  controller,
                  NavigationProvider.waze,
                ),
              );
            },
          ),
          const SizedBox(height: 10),
          _NavigationAppTile(
            icon: Icons.map_rounded,
            title: 'Google Maps',
            subtitle: target.motorcycle
                ? 'Abrir no modo duas rodas'
                : 'Abrir no modo carro',
            onTap: () {
              Navigator.of(sheetContext).pop();
              unawaited(
                _launchNavigationProvider(
                  context,
                  controller,
                  NavigationProvider.googleMaps,
                ),
              );
            },
          ),
          const SizedBox(height: 10),
          TextButton.icon(
            onPressed: () => Navigator.of(sheetContext).pop(),
            icon: const Icon(Icons.smartphone_rounded),
            label: const Text('Continuar no mapa Flutter'),
          ),
        ],
      ),
    ),
  );
}

class _NavigationBanner extends StatelessWidget {
  final DriverController controller;
  const _NavigationBanner({required this.controller});

  static IconData maneuverIcon(NavigationStepModel? step) {
    final type = (step?.maneuverType ?? '').toLowerCase();
    final modifier = (step?.maneuverModifier ?? '').toLowerCase();
    if (type.contains('roundabout') || type.contains('rotary')) {
      return Icons.roundabout_right_rounded;
    }
    if (modifier.contains('uturn')) {
      return modifier.contains('right')
          ? Icons.u_turn_right_rounded
          : Icons.u_turn_left_rounded;
    }
    if (modifier.contains('sharp left')) return Icons.turn_sharp_left;
    if (modifier.contains('slight left')) return Icons.turn_slight_left;
    if (modifier.contains('left')) return Icons.turn_left_rounded;
    if (modifier.contains('sharp right')) return Icons.turn_sharp_right;
    if (modifier.contains('slight right')) return Icons.turn_slight_right;
    if (modifier.contains('right')) return Icons.turn_right_rounded;
    if (type.contains('merge') || type.contains('fork')) {
      return Icons.fork_right_rounded;
    }
    if (type.contains('arrive')) return Icons.flag_rounded;
    return Icons.straight_rounded;
  }

  static String formatDistance(double? meters) {
    if (meters == null || !meters.isFinite) return '—';
    if (meters < 1000) {
      final rounded = meters < 100
          ? (meters / 10).round() * 10
          : (meters / 50).round() * 50;
      return '$rounded m';
    }
    return '${(meters / 1000).toStringAsFixed(1).replaceAll('.', ',')} km';
  }

  @override
  Widget build(BuildContext context) {
    final guidance = controller.guidanceNavigationStep;
    final following = controller.followingNavigationStep;
    final ride = controller.activeRide;
    final instruction = guidance?.instruction.trim() ?? '';
    final road = guidance?.roadLabel ??
        (controller.isHeadingToPickup
            ? ride?.pickupAddress
            : ride?.destinationAddress) ??
        'Rota indicada';
    final distance = formatDistance(controller.distanceToNextManeuverMeters);

    return Material(
      color: Colors.transparent,
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: const Color(0xFF3468F5),
          borderRadius: BorderRadius.circular(24),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(.28),
              blurRadius: 24,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 13),
              child: Row(
                children: [
                  SizedBox(
                    width: 62,
                    height: 62,
                    child: Icon(
                      maneuverIcon(guidance),
                      color: Colors.white,
                      size: 54,
                    ),
                  ),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Flexible(
                              child: Text(
                                distance,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 31,
                                  height: 1,
                                  fontWeight: FontWeight.w500,
                                  letterSpacing: -.7,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        Text(
                          road,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            height: 1.15,
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                        if (instruction.isNotEmpty && instruction != road) ...[
                          const SizedBox(height: 3),
                          Text(
                            instruction,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withOpacity(.82),
                              fontSize: 12.5,
                              fontWeight: FontWeight.w300,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (following != null)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(18, 8, 18, 9),
                decoration: BoxDecoration(
                  color: const Color(0xFF2857D7),
                  border: Border(
                    top: BorderSide(color: Colors.white.withOpacity(.13)),
                  ),
                ),
                child: Row(
                  children: [
                    const Text(
                      'Depois',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Icon(
                      maneuverIcon(following),
                      color: Colors.white,
                      size: 24,
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        following.roadLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withOpacity(.86),
                          fontSize: 12.5,
                          fontWeight: FontWeight.w300,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _NavigationSpeedPanel extends StatelessWidget {
  final DriverController controller;
  const _NavigationSpeedPanel({required this.controller});

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark(context);
    final current = math.max(0, (controller.currentSpeedMps ?? 0) * 3.6).round();
    final limit = controller.currentSpeedLimitKph?.round();
    final speeding = limit != null && current > limit + 3;
    final foreground = isDark ? Colors.white : AppTheme.ink;
    final muted = isDark ? Colors.white.withOpacity(.65) : AppTheme.textMuted;
    return Container(
      width: 82,
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xEC161A20) : const Color(0xF7FFFFFF),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppTheme.borderColor(context)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(isDark ? .24 : .10),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 64,
            padding: const EdgeInsets.symmetric(vertical: 7),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.black, width: 3),
            ),
            child: Column(
              children: [
                Text(
                  limit?.toString() ?? '—',
                  style: const TextStyle(
                    color: Colors.black,
                    fontSize: 25,
                    height: 1,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                const Text(
                  'km/h',
                  style: TextStyle(
                    color: Colors.black,
                    fontSize: 10,
                    height: 1,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 9),
          Text(
            '$current',
            style: TextStyle(
              color: speeding ? const Color(0xFFFF5A5F) : foreground,
              fontSize: 26,
              height: 1,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            'velocidade',
            style: TextStyle(
              color: muted,
              fontSize: 9.5,
              fontWeight: FontWeight.w300,
            ),
          ),
        ],
      ),
    );
  }
}

class _NavigationActionRail extends StatelessWidget {
  final bool navigationCameraMode;
  final bool showRecenter;
  final bool is3D;
  final bool liveNavigation;
  final bool voiceEnabled;
  final VoidCallback onInteraction;
  final VoidCallback onToggleCamera;
  final VoidCallback onToggle3D;
  final VoidCallback onToggleLiveNavigation;
  final VoidCallback onToggleVoice;
  final VoidCallback onRecenter;
  final VoidCallback onMenu;

  const _NavigationActionRail({
    required this.navigationCameraMode,
    required this.showRecenter,
    required this.is3D,
    required this.liveNavigation,
    required this.voiceEnabled,
    required this.onInteraction,
    required this.onToggleCamera,
    required this.onToggle3D,
    required this.onToggleLiveNavigation,
    required this.onToggleVoice,
    required this.onRecenter,
    required this.onMenu,
  });

  @override
  Widget build(BuildContext context) {
    VoidCallback interactThen(VoidCallback action) => () {
          onInteraction();
          action();
        };

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
          _NavigationActionButton(
            tooltip: liveNavigation ? 'Desativar Live Nav.' : 'Ativar Live Nav.',
            label: 'LIVE',
            active: liveNavigation,
            onTap: interactThen(onToggleLiveNavigation),
          ),
          const SizedBox(height: 10),
          _NavigationActionButton(
            tooltip: navigationCameraMode
                ? 'Alternar para Top View'
                : 'Alternar para navegação',
            icon: navigationCameraMode
                ? Icons.map_outlined
                : Icons.navigation_rounded,
            onTap: interactThen(onToggleCamera),
          ),
          const SizedBox(height: 10),
          _NavigationActionButton(
            tooltip: is3D ? 'Usar mapa 2D' : 'Usar mapa 3D',
            label: is3D ? '2D' : '3D',
            onTap: interactThen(onToggle3D),
          ),
          const SizedBox(height: 10),
          Visibility(
            visible: showRecenter,
            maintainSize: true,
            maintainAnimation: true,
            maintainState: true,
            child: IgnorePointer(
              ignoring: !showRecenter,
              child: _NavigationActionButton(
                tooltip: 'Centralizar navegação',
                icon: Icons.my_location_rounded,
                onTap: interactThen(onRecenter),
              ),
            ),
          ),
          const SizedBox(height: 10),
          _NavigationActionButton(
            tooltip: voiceEnabled
                ? 'Silenciar instruções'
                : 'Ativar instruções',
            icon: voiceEnabled
                ? Icons.volume_up_rounded
                : Icons.volume_off_rounded,
            onTap: interactThen(onToggleVoice),
          ),
          const SizedBox(height: 10),
          _NavigationActionButton(
            tooltip: 'Menu',
            icon: Icons.more_horiz_rounded,
            onTap: interactThen(onMenu),
          ),
        ],
    );
  }
}

/// Controla todos os overlays da navegação como um único sistema visual.
///
/// Após cinco segundos, o overlay fica 95% transparente e deixa de receber
/// toques. Assim, qualquer toque nessa região chega ao mapa nativo e restaura
/// todos os cards e controles ao mesmo tempo.
class _NavigationAutoFade extends StatelessWidget {
  final bool active;
  final VoidCallback onInteraction;
  final Widget child;

  const _NavigationAutoFade({
    required this.active,
    required this.onInteraction,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      opacity: active ? 1 : .05,
      child: IgnorePointer(
        ignoring: !active,
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (_) => onInteraction(),
          child: child,
        ),
      ),
    );
  }
}

class _NavigationActionButton extends StatelessWidget {
  final IconData? icon;
  final String? label;
  final String tooltip;
  final bool active;
  final VoidCallback onTap;

  const _NavigationActionButton({
    this.icon,
    this.label,
    required this.tooltip,
    this.active = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark(context);
    final foreground = active
        ? Colors.white
        : (isDark ? Colors.white : AppTheme.ink);
    final background = active
        ? const Color(0xFF2563EB)
        : (isDark ? const Color(0xEC161A20) : const Color(0xF7FFFFFF));
    return Tooltip(
      message: tooltip,
      child: Material(
        color: background,
        elevation: 5,
        shadowColor: Colors.black.withOpacity(isDark ? .25 : .10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: AppTheme.borderColor(context)),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: SizedBox(
            width: 58,
            height: 58,
            child: Center(
              child: label != null
                  ? Text(
                      label!,
                      style: TextStyle(
                        color: foreground,
                        fontSize: label == 'LIVE' ? 11 : 17,
                        fontWeight: FontWeight.w700,
                        letterSpacing: label == 'LIVE' ? .8 : 0,
                      ),
                    )
                  : Icon(icon, color: foreground, size: 27),
            ),
          ),
        ),
      ),
    );
  }
}

class _AlternativeRouteHint extends StatelessWidget {
  const _AlternativeRouteHint();

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark(context);
    final foreground = isDark ? Colors.white : AppTheme.ink;
    return IgnorePointer(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xE6161A20) : const Color(0xF7FFFFFF),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppTheme.borderColor(context)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(isDark ? .18 : .08),
              blurRadius: 14,
              offset: const Offset(0, 7),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.touch_app_rounded, color: foreground, size: 18),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                'Toque numa rota cinza para torná-la principal',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: foreground,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w300,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NavigationEtaPanel extends StatelessWidget {
  final DriverController controller;
  const _NavigationEtaPanel({required this.controller});

  @override
  Widget build(BuildContext context) {
    final duration = controller.activeRouteDurationMin;
    final distance = controller.activeRouteDistanceKm;
    final arrival = DateTime.now().add(Duration(minutes: duration ?? 0));
    final arrivalLabel = duration == null
        ? 'Calculando chegada'
        : '${arrival.hour.toString().padLeft(2, '0')}:${arrival.minute.toString().padLeft(2, '0')}';
    final detail = [
      if (duration != null) '$duration min',
      if (distance != null)
        '${distance.toStringAsFixed(1).replaceAll('.', ',')} km',
    ].join(' • ');
    final routeCount = controller.activeRouteOptions.length;
    final isDark = AppTheme.isDark(context);
    final foreground = isDark ? Colors.white : AppTheme.ink;
    final muted = isDark ? const Color(0xFFB4BDCC) : AppTheme.textMuted;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF171A1F) : Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTheme.borderColor(context)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(isDark ? .16 : .06),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              border: Border.all(
                color: isDark
                    ? const Color(0xFF3B4350)
                    : AppTheme.borderColor(context),
              ),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(Icons.route_rounded, color: foreground),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  arrivalLabel,
                  style: TextStyle(
                    color: foreground,
                    fontSize: 21,
                    height: 1.1,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  detail.isEmpty ? 'Atualizando rota' : detail,
                  style: TextStyle(
                    color: muted,
                    fontSize: 13,
                    fontWeight: FontWeight.w300,
                  ),
                ),
                if (routeCount > 1) ...[
                  const SizedBox(height: 2),
                  Text(
                    '$routeCount opções de rota disponíveis',
                    style: const TextStyle(
                      color: Color(0xFF7FA2FF),
                      fontSize: 10.5,
                      fontWeight: FontWeight.w300,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          Material(
            color: Colors.transparent,
            child: IconButton(
              tooltip: 'Abrir navegação externa',
              onPressed: () =>
                  _showExternalNavigationPicker(context, controller),
              icon: Icon(Icons.open_in_new_rounded, color: foreground),
            ),
          ),
        ],
      ),
    );
  }
}

class _NavigationAppTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  const _NavigationAppTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Material(
        color: AppTheme.isDark(context) ? const Color(0xFF222222) : const Color(0xFFF4F4F4),
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: AppTheme.isDark(context) ? const Color(0xFF303030) : Colors.white,
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: Icon(icon, color: AppTheme.textColor(context)),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: const TextStyle(fontWeight: FontWeight.w500)),
                      const SizedBox(height: 2),
                      Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: AppTheme.iconColor(context)),
              ],
            ),
          ),
        ),
      );
}

class _RideOfferRoute extends StatelessWidget {
  final String pickup;
  final String destination;
  final dynamic distance;
  final dynamic price;
  const _RideOfferRoute({required this.pickup, required this.destination, this.distance, this.price});

  @override
  Widget build(BuildContext context) {
    final priceText = price == null ? '—' : 'R\$ ${num.tryParse('$price')?.toStringAsFixed(2).replaceAll('.', ',') ?? price}';
    final distanceText = distance == null ? '—' : '${num.tryParse('$distance')?.toStringAsFixed(1).replaceAll('.', ',') ?? distance} km';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF181818) : const Color(0xFFF5F5F5),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.borderColor(context)),
      ),
      child: Column(
        children: [
          _RouteLine(icon: Icons.radio_button_checked_rounded, title: pickup, color: AppTheme.primary),
          Padding(padding: const EdgeInsets.only(left: 10), child: Align(alignment: Alignment.centerLeft, child: Container(height: 22, width: 1, color: AppTheme.primary.withOpacity(.24)))),
          _RouteLine(icon: Icons.location_on_rounded, title: destination, color: AppTheme.iconColor(context)),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: _MiniInfo(label: 'Até o cliente', value: distanceText)),
            const SizedBox(width: 10),
            Expanded(child: _MiniInfo(label: 'Valor estimado', value: priceText)),
          ]),
        ],
      ),
    );
  }
}

class _RouteLine extends StatelessWidget {
  final IconData icon;
  final String title;
  final Color color;
  const _RouteLine({required this.icon, required this.title, required this.color});

  @override
  Widget build(BuildContext context) => Row(children: [
        Icon(icon, color: color, size: 20),
        const SizedBox(width: 12),
        Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w300, fontSize: 14, color: AppTheme.textColor(context)))),
      ]);
}

class _MiniInfo extends StatelessWidget {
  final String label;
  final String value;
  const _MiniInfo({required this.label, required this.value});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppTheme.isDark(context) ? const Color(0xFF101010) : Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppTheme.borderColor(context)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 2),
          Text(value, style: TextStyle(fontWeight: FontWeight.w400, color: AppTheme.textColor(context))),
        ]),
      );
}

class _StatCard extends StatelessWidget {
  final String title;
  final String value;
  final IconData icon;
  const _StatCard({required this.title, required this.value, required this.icon});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: AppTheme.primary.withOpacity(.055), borderRadius: BorderRadius.circular(16), border: Border.all(color: AppTheme.primary.withOpacity(.10))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: AppTheme.primary, size: 22),
          const SizedBox(height: 10),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w400, fontSize: 16)),
          Text(title, style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 11)),
        ]),
      );
}

class _InlineError extends StatelessWidget {
  final String message;
  const _InlineError({required this.message});

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: const Color(0xFFFEF2F2), borderRadius: BorderRadius.circular(14), border: Border.all(color: const Color(0xFFFECACA))),
        child: Text(message, style: const TextStyle(color: Color(0xFF991B1B), fontWeight: FontWeight.w300)),
      );
}

class _SheetHandle extends StatelessWidget {
  const _SheetHandle();
  @override
  Widget build(BuildContext context) => Center(child: Container(height: 5, width: 46, decoration: BoxDecoration(color: const Color(0xFFD7DFEC), borderRadius: BorderRadius.circular(999))));
}

class _MapButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  const _MapButton({required this.icon, required this.onTap});
  @override
  Widget build(BuildContext context) => Material(color: AppTheme.isDark(context) ? const Color(0xFF101010) : Colors.white, borderRadius: BorderRadius.circular(16), child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(16), child: Container(height: 44, width: 44, decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), boxShadow: [BoxShadow(color: Colors.black.withOpacity(.045), blurRadius: 14, offset: const Offset(0, 6))]), child: Icon(icon, color: AppTheme.iconColor(context)))));
}

class _AvatarButton extends StatelessWidget {
  final VoidCallback onTap;
  const _AvatarButton({required this.onTap});
  @override
  Widget build(BuildContext context) => InkWell(onTap: onTap, borderRadius: BorderRadius.circular(16), child: Container(height: 44, width: 44, decoration: BoxDecoration(color: AppTheme.primary, borderRadius: BorderRadius.circular(16), boxShadow: [BoxShadow(color: AppTheme.primary.withOpacity(.10), blurRadius: 14, offset: const Offset(0, 6))]), child: const Icon(Icons.person_rounded, color: Colors.white)));
}

class _FooterAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _FooterAction({required this.icon, required this.label, required this.onTap});
  @override
  Widget build(BuildContext context) => OutlinedButton.icon(onPressed: onTap, icon: Icon(icon, size: 18), label: Text(label, style: const TextStyle(fontWeight: FontWeight.w300)), style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 13), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))));
}
