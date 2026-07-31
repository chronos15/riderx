import 'dart:async';
import 'dart:ui' as ui;
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:uber_client_app/core/maps/app_lat_lng.dart';
import 'package:provider/provider.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../../controllers/map_controller.dart';
import '../../controllers/ride_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../services/ride_service.dart';
import '../../services/location_service.dart';
import '../../models/map_point_model.dart';
import '../../models/pickup_candidate_model.dart';
import '../../models/saved_passenger_model.dart';
import '../../utils/client_ride_navigation_policy.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_map_view.dart';
import '../../widgets/native_driver_tracking_map.dart';
import '../../widgets/app_skeleton.dart';
import '../../widgets/trip_planner_sheet.dart';
import '../../widgets/status_badge.dart';
import '../../widgets/ride_cancellation_sheet.dart';
import '../profile/profile_page.dart';
import 'history_page.dart';
import 'payment_methods_page.dart';
import 'payment_receipt_page.dart';
import 'ride_detail_page.dart';
import 'ride_rating_page.dart';
import 'ride_safety_page.dart';
import 'ride_route_change_page.dart';
import 'support_page.dart';
import 'client_experience_pages.dart';

class ClientHomePage extends StatefulWidget {
  const ClientHomePage({super.key});

  @override
  State<ClientHomePage> createState() => _ClientHomePageState();
}

class _ClientHomePageState extends State<ClientHomePage>
    with WidgetsBindingObserver {
  final RideService _rideService = RideService();
  final pickupController = TextEditingController();
  final destinationController = TextEditingController();
  String paymentMethod = 'pix';
  String paymentTiming = 'prepaid';
  String paymentChannel = 'online';
  String selectedCategory = 'x_comfort';
  String? _fleetWatchKey;
  String? _presentedPaymentRequestId;
  bool _openingPayment = false;
  int _selectedTab = 0;
  bool _wakeLockEnabled = false;
  final NativeDriverTrackingMapController _driverTrackingMapController =
      NativeDriverTrackingMapController();
  bool _clientRideMap3D = true;
  final LocationService _locationService = LocationService();
  List<PickupCandidateModel> _pickupCandidates = const [];
  String? _selectedPickupCandidateId;
  bool _selectingPickupPoint = false;
  bool _loadingPickupCandidates = false;
  MapPoint? _pickupBeforeCandidateSelection;
  int _pickupCameraRevision = 0;
  int _mapRecenterRevision = 0;
  bool _mapCameraDetached = false;
  DateTime? _scheduledFor;
  SavedPassengerModel? _selectedPassenger;
  String? _activeRequestMapKey;
  bool _tripPlannerOpen = false;
  bool _rideCancellationOpen = false;

  bool get _isMoto => selectedCategory == 'x_moto';
  bool get _mapVisualsPaused =>
      _tripPlannerOpen || _rideCancellationOpen;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    RideService.defaultPaymentMethodNotifier.addListener(
      _handleDefaultPaymentMethodChanged,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _loadDefaultPaymentMethod();
      if (!mounted) return;
      await context.read<RideController>().loadActiveRide(
        silent: true,
        discardUnpaidPrepaymentOnRestore: true,
      );
    });
  }

  void _syncWakeLock(bool enabled) {
    if (_wakeLockEnabled == enabled) return;
    _wakeLockEnabled = enabled;
    unawaited(WakelockPlus.toggle(enable: enabled));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      _syncWakeLock(context.read<RideController>().shouldTrackDriver);
      unawaited(_restoreActiveRequestAfterResume());
    }
  }

  Future<void> _restoreActiveRequestAfterResume() async {
    final ride = context.read<RideController>();
    await ride.loadActiveRide(silent: true);
  }

  void _syncSearchingRequestMap(
    RideController ride,
    MapController map,
  ) {
    final request = ride.currentRequest;
    final canRestorePlanningRoute = request != null &&
        ride.currentRide == null &&
        const {'awaiting_payment', 'searching'}.contains(request.status);
    if (!canRestorePlanningRoute) {
      _activeRequestMapKey = null;
      return;
    }

    final pickupLat = request.pickupLat;
    final pickupLng = request.pickupLng;
    final destinationLat = request.destinationLat;
    final destinationLng = request.destinationLng;
    if (pickupLat == null ||
        pickupLng == null ||
        destinationLat == null ||
        destinationLng == null) {
      return;
    }

    final key = '${request.id}:${request.routeRevision}:'
        '${pickupLat.toStringAsFixed(6)},${pickupLng.toStringAsFixed(6)}:'
        '${destinationLat.toStringAsFixed(6)},${destinationLng.toStringAsFixed(6)}';
    if (_activeRequestMapKey == key) return;
    _activeRequestMapKey = key;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || context.read<RideController>().currentRequest?.id != request.id) {
        return;
      }
      final pickupAddress = request.pickupAddress ?? 'Origem da viagem';
      final destinationAddress =
          request.destinationAddress ?? 'Destino da viagem';
      if (pickupController.text != pickupAddress) {
        pickupController.text = pickupAddress;
      }
      if (destinationController.text != destinationAddress) {
        destinationController.text = destinationAddress;
      }
      unawaited(
        map.syncActiveRequestRoute(
          requestId: request.id,
          routeRevision: request.routeRevision,
          pickupAddress: pickupAddress,
          pickupLat: pickupLat,
          pickupLng: pickupLng,
          destinationAddress: destinationAddress,
          destinationLat: destinationLat,
          destinationLng: destinationLng,
          distanceKm: request.estimatedDistanceKm?.toDouble(),
          durationMin: request.estimatedDurationMin,
        ),
      );
    });
  }

  Future<void> _loadDefaultPaymentMethod() async {
    try {
      await _rideService.paymentMethods();
    } catch (_) {
      // Mantém o padrão seguro do app quando a Carteira estiver indisponível.
    }
  }

  void _handleDefaultPaymentMethodChanged() {
    if (!mounted) return;
    final defaultMethod = RideService.defaultPaymentMethodNotifier.value;
    final method = defaultMethod == null
        ? 'pix'
        : '${defaultMethod['type'] ?? ''}'.toLowerCase();
    if (!['pix', 'card', 'cash'].contains(method)) return;
    setState(() {
      paymentMethod = method;
      if (method == 'cash') {
        paymentTiming = 'postpaid';
        paymentChannel = 'physical';
      } else {
        paymentTiming = 'prepaid';
        paymentChannel = 'online';
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(WakelockPlus.disable());
    RideService.defaultPaymentMethodNotifier.removeListener(
      _handleDefaultPaymentMethodChanged,
    );
    pickupController.dispose();
    destinationController.dispose();
    super.dispose();
  }

  void _markMapCameraDetached() {
    if (_mapCameraDetached || !mounted) return;
    setState(() => _mapCameraDetached = true);
  }

  void _recenterClientMap({required bool native}) {
    if (!mounted) return;
    setState(() {
      _mapCameraDetached = false;
      if (!native) _mapRecenterRevision++;
    });
    if (native) {
      unawaited(_driverTrackingMapController.recenter());
    }
  }

  Future<void> _startNewRide() async {
    context.read<RideController>().resetFlow();
    context.read<MapController>().resetPlanning();
    pickupController.clear();
    destinationController.clear();
    if (!mounted) return;
    setState(() {
      selectedCategory = 'x_comfort';
      paymentMethod = 'pix';
      paymentTiming = 'prepaid';
      paymentChannel = 'online';
      _pickupCandidates = const [];
      _selectedPickupCandidateId = null;
      _selectingPickupPoint = false;
      _loadingPickupCandidates = false;
      _pickupBeforeCandidateSelection = null;
      _pickupCameraRevision++;
      _mapCameraDetached = false;
      _mapRecenterRevision++;
      _presentedPaymentRequestId = null;
      _openingPayment = false;
      _selectedTab = 0;
      _scheduledFor = null;
      _selectedPassenger = null;
      _activeRequestMapKey = null;
    });
    await _loadDefaultPaymentMethod();
    if (!mounted) return;
    await _openTripPlanner(destinationFocus: false);
  }

  Future<void> _loadCurrentLocation() async {
    final map = context.read<MapController>();
    final success = await map.loadCurrentPosition(
      pickupTextController: pickupController,
    );
    if (!mounted) return;
    if (success) {
      if (map.destination != null) {
        await map.previewRouteFromCurrentPoints();
        if (mounted) await _refreshCategoryOptions(silent: true);
      }
      return;
    }

    final message = map.error ??
        'Não foi possível acessar sua localização. Informe a origem manualmente.';
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  double _resolvePanelHeight({
    required double viewportHeight,
    required double factor,
    required double minimum,
    required double maximum,
  }) {
    final available = math.max(220.0, viewportHeight - 104.0);
    final upper = math.min(maximum, available);
    final lower = math.min(minimum, upper);
    return (viewportHeight * factor).clamp(lower, upper).toDouble();
  }

  Future<void> _openTripPlanner({bool destinationFocus = true}) async {
    if (_tripPlannerOpen) return;
    final ride = context.read<RideController>();
    ride.stopNearbyOnlineDrivers(clear: false);
    _fleetWatchKey = null;
    setState(() => _tripPlannerOpen = true);

    // Permite que o mapa entre no estado pausado antes da rota opaca cobri-lo.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;

    try {
      await Navigator.of(context).push<bool>(
        PageRouteBuilder<bool>(
          opaque: true,
          fullscreenDialog: true,
          transitionDuration: const Duration(milliseconds: 260),
          reverseTransitionDuration: const Duration(milliseconds: 220),
          pageBuilder: (routeContext, animation, secondaryAnimation) {
            return Scaffold(
              resizeToAvoidBottomInset: false,
              body: TripPlannerSheet(
                pickupController: pickupController,
                destinationController: destinationController,
                initialDestinationFocus: destinationFocus,
                onPickupSelected: (point) =>
                    context.read<MapController>().setPickup(point),
                onDestinationSelected: (point) =>
                    context.read<MapController>().setDestination(point),
                onPickPickupOnMap: () => context
                    .read<MapController>()
                    .startPicking(MapPickTarget.pickup),
                onPickDestinationOnMap: () => context
                    .read<MapController>()
                    .startPicking(MapPickTarget.destination),
                onDone: _previewRoute,
                searchCenter: context.read<MapController>().pickup,
                scheduledFor: _scheduledFor,
                onScheduledForChanged: (value) {
                  if (mounted) setState(() => _scheduledFor = value);
                },
                selectedPassenger: _selectedPassenger,
                onPassengerChanged: (value) {
                  if (mounted) setState(() => _selectedPassenger = value);
                },
              ),
            );
          },
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            final curved = CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutCubic,
              reverseCurve: Curves.easeInCubic,
            );
            return FadeTransition(
              opacity: curved,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, .025),
                  end: Offset.zero,
                ).animate(curved),
                child: child,
              ),
            );
          },
        ),
      );
    } finally {
      if (mounted) {
        _fleetWatchKey = null;
        setState(() => _tripPlannerOpen = false);
      }
    }
  }

  Future<bool> _showRideCancellation() async {
    if (_rideCancellationOpen || !mounted) return false;
    final ride = context.read<RideController>();
    ride.stopNearbyOnlineDrivers(clear: false);
    _fleetWatchKey = null;
    setState(() => _rideCancellationOpen = true);

    // Pausa e remove o PlatformView da composição antes da rota opaca abrir.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return false;

    try {
      return await RideCancellationSheet.show(context);
    } finally {
      if (mounted) {
        _fleetWatchKey = null;
        setState(() => _rideCancellationOpen = false);
      }
    }
  }

  Future<void> _previewRoute() async {
    final map = context.read<MapController>();
    if (map.pickup != null && map.destination != null) {
      await map.previewRouteFromCurrentPoints();
      if (mounted) await _refreshCategoryOptions();
      return;
    }

    if (pickupController.text.trim().isEmpty || destinationController.text.trim().isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Informe origem e destino.')));
      }
      return;
    }

    await map.previewRouteFromInputs(
      pickupAddress: pickupController.text.trim(),
      destinationAddress: destinationController.text.trim(),
    );
    if (mounted) await _refreshCategoryOptions();
  }

  Future<void> _refreshCategoryOptions({bool silent = false}) async {
    final map = context.read<MapController>();
    final route = map.route;
    final pickup = map.pickup;
    final destination = map.destination;
    if (route == null || pickup == null || destination == null) return;

    final ride = context.read<RideController>();
    await ride.loadCategoryOptions(
      pickupLat: pickup.lat,
      pickupLng: pickup.lng,
      destinationLat: destination.lat,
      destinationLng: destination.lng,
      distanceKm: route.distanceKm,
      durationMin: route.durationMin,
      silent: silent,
    );
    if (!mounted || ride.categoryOptions.isEmpty) return;
    _selectAvailableCategory(ride.categoryOptions);
  }

  Future<void> _confirmPickedPoint() async {
    await context.read<MapController>().confirmPickedPoint(
          pickupTextController: pickupController,
          destinationTextController: destinationController,
        );
    if (mounted) await _refreshCategoryOptions();
  }

  void _selectAvailableCategory(List<Map<String, dynamic>> options) {
    if (options.isEmpty) return;
    final codes = options.map((item) => '${item['code'] ?? ''}').toSet();
    if (codes.contains(selectedCategory)) return;
    final next = codes.contains('x_compact') ? 'x_compact' : '${options.first['code']}';
    if (next.isEmpty || next == selectedCategory) return;
    setState(() => selectedCategory = next);
  }

  void _ensureAvailableCategory(List<Map<String, dynamic>> options) {
    if (options.isEmpty) return;
    final codes = options.map((item) => '${item['code'] ?? ''}').toSet();
    if (codes.contains(selectedCategory)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _selectAvailableCategory(options);
    });
  }

  Future<void> _preparePickupSelection() async {
    if (_loadingPickupCandidates || _selectingPickupPoint) return;
    final map = context.read<MapController>();
    final pickup = map.pickup;
    final destination = map.destination;
    if (pickup == null || destination == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Confirme origem e destino primeiro.')),
      );
      return;
    }

    setState(() => _loadingPickupCandidates = true);
    try {
      final candidates = await _locationService.pickupCandidates(
        pickup: pickup,
        destination: destination,
      );
      if (!mounted) return;
      _pickupBeforeCandidateSelection = pickup;
      setState(() {
        _pickupCandidates = candidates;
        _selectedPickupCandidateId = candidates.first.id;
        _selectingPickupPoint = true;
        _pickupCameraRevision++;
        _mapCameraDetached = false;
      });
      await _selectPickupCandidate(candidates.first, refreshPrice: true);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Não foi possível sugerir pontos na via. Tente novamente.'),
        ),
      );
    } finally {
      if (mounted) setState(() => _loadingPickupCandidates = false);
    }
  }

  Future<void> _selectPickupCandidate(
    PickupCandidateModel candidate, {
    bool refreshPrice = true,
  }) async {
    if (!mounted) return;
    setState(() {
      _selectedPickupCandidateId = candidate.id;
      _pickupCameraRevision++;
      _mapCameraDetached = false;
    });
    final map = context.read<MapController>();
    map.setPickup(candidate.point);
    pickupController.text = candidate.address;
    if (refreshPrice && map.destination != null) {
      await map.previewRouteFromCurrentPoints();
      if (mounted) await _refreshCategoryOptions(silent: true);
    }
  }

  Future<void> _cancelPickupSelection() async {
    final original = _pickupBeforeCandidateSelection;
    setState(() {
      _selectingPickupPoint = false;
      _pickupCandidates = const [];
      _selectedPickupCandidateId = null;
      _pickupBeforeCandidateSelection = null;
      _pickupCameraRevision++;
      _mapCameraDetached = false;
    });
    if (original == null) return;
    final map = context.read<MapController>();
    map.setPickup(original);
    pickupController.text = original.address;
    if (map.destination != null) {
      await map.previewRouteFromCurrentPoints();
      if (mounted) await _refreshCategoryOptions(silent: true);
    }
  }

  Future<void> _confirmPickupSelection() async {
    if (_selectedPickupCandidateId == null) return;
    setState(() {
      _selectingPickupPoint = false;
      _pickupCandidates = const [];
      _selectedPickupCandidateId = null;
      _pickupBeforeCandidateSelection = null;
      _pickupCameraRevision++;
      _mapCameraDetached = false;
    });
    await _requestRide();
  }

  void _handlePickupMapTap(LatLng point) {
    if (!_selectingPickupPoint || _pickupCandidates.isEmpty) return;
    PickupCandidateModel? nearest;
    var nearestMeters = double.infinity;
    for (final candidate in _pickupCandidates) {
      final meters = _distanceMeters(
        point.latitude,
        point.longitude,
        candidate.lat,
        candidate.lng,
      );
      if (meters < nearestMeters) {
        nearestMeters = meters;
        nearest = candidate;
      }
    }
    if (nearest != null && nearestMeters <= 65) {
      unawaited(_selectPickupCandidate(nearest));
    }
  }

  static double _distanceMeters(
    double lat1,
    double lng1,
    double lat2,
    double lng2,
  ) {
    const radius = 6371000.0;
    double radians(double value) => value * math.pi / 180;
    final dLat = radians(lat2 - lat1);
    final dLng = radians(lng2 - lng1);
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(radians(lat1)) *
            math.cos(radians(lat2)) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return radius * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }

  Future<void> _requestRide() async {
    final map = context.read<MapController>();
    if (pickupController.text.trim().isEmpty || destinationController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Informe origem e destino.')));
      return;
    }

    if (map.route == null) await _previewRoute();
    if (!mounted) return;

    final ride = context.read<RideController>();
    // Revalida imediatamente antes da solicitação para que o valor exibido e o
    // snapshot gravado usem a configuração mais recente do Painel Admin.
    await _refreshCategoryOptions(silent: true);
    if (!mounted) return;
    if (ride.categoryOptionsError != null ||
        ride.categoryOptions.isEmpty ||
        !ride.categoryOptions.any((item) => '${item['code'] ?? ''}' == selectedCategory)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ride.categoryOptionsError ?? 'Tarifas indisponíveis. Tente novamente.')),
      );
      return;
    }

    final m = context.read<MapController>();
    await ride.requestRide(
          pickupAddress: pickupController.text.trim(),
          pickupLat: m.pickupLat,
          pickupLng: m.pickupLng,
          destinationAddress: destinationController.text.trim(),
          destinationLat: m.destinationLat,
          destinationLng: m.destinationLng,
          paymentMethod: paymentMethod,
          paymentTiming: paymentTiming,
          paymentChannel: paymentChannel,
          vehicleCategory: selectedCategory,
          estimatedDistanceKm: m.route?.distanceKm,
          estimatedDurationMin: m.route?.durationMin,
          scheduledFor: _scheduledFor,
          passengerName: _selectedPassenger?.name,
          passengerPhone: _selectedPassenger?.phone,
        );
    if (!mounted) return;
    final created = ride.lastCreatedRequest ?? ride.currentRequest;
    if (created?.status == 'scheduled') {
      final scheduledAt = created?.scheduledFor;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            scheduledAt == null
                ? 'Viagem agendada com sucesso.'
                : 'Viagem agendada para ${_formatScheduledDate(scheduledAt)}.',
          ),
        ),
      );
      _openPrepaymentIfNeeded(created);
      context.read<MapController>().resetPlanning();
      pickupController.clear();
      destinationController.clear();
      setState(() {
        _scheduledFor = null;
        _selectedPassenger = null;
        _pickupCandidates = const [];
        _selectedPickupCandidateId = null;
        _selectingPickupPoint = false;
      });
      return;
    }
    _openPrepaymentIfNeeded(created);
  }

  String _formatScheduledDate(DateTime value) {
    final local = value.toLocal();
    String two(int number) => number.toString().padLeft(2, '0');
    return '${two(local.day)}/${two(local.month)} às ${two(local.hour)}:${two(local.minute)}';
  }

  void _openPrepaymentIfNeeded(dynamic request) {
    final id = request?.id?.toString() ?? '';
    final status = request?.status?.toString() ?? '';
    final method = request?.paymentMethod?.toString() ?? '';
    final timing = request?.paymentTiming?.toString() ?? '';
    final channel = request?.paymentChannel?.toString() ?? '';
    if (id.isEmpty ||
        !['awaiting_payment', 'scheduled'].contains(status) ||
        !['pix', 'card'].contains(method) ||
        timing != 'prepaid' ||
        channel != 'online' ||
        _openingPayment ||
        _presentedPaymentRequestId == id) {
      return;
    }
    _presentedPaymentRequestId = id;
    _openingPayment = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      try {
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => PaymentReceiptPage(rideRequestId: id),
          ),
        );
      } finally {
        _openingPayment = false;
        if (mounted) {
          await context.read<RideController>().loadActiveRide(silent: true);
        }
      }
    });
  }

  LatLng? _point(double? lat, double? lng) {
    if (lat == null || lng == null) return null;
    return LatLng(lat, lng);
  }

  void _syncNearbyFleet({
    required RideController ride,
    required bool enabled,
    required LatLng? center,
    required String vehicleType,
  }) {
    final key = enabled && center != null
        ? '${vehicleType}_${center.latitude.toStringAsFixed(4)}_${center.longitude.toStringAsFixed(4)}'
        : 'off';
    if (_fleetWatchKey == key) return;
    _fleetWatchKey = key;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_mapVisualsPaused || !enabled || center == null) {
        ride.stopNearbyOnlineDrivers(clear: !_mapVisualsPaused);
        return;
      }
      ride.watchNearbyOnlineDrivers(
        centerLat: center.latitude,
        centerLng: center.longitude,
        vehicleType: vehicleType,
        radiusKm: ride.nearbyPreviewRadiusKm,
      );
    });
  }

  Future<void> _showActiveRideDetails() async {
    final ride = context.read<RideController>();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withOpacity(.46),
      builder: (_) => ChangeNotifierProvider<RideController>.value(
        value: ride,
        child: FractionallySizedBox(
          heightFactor: .88,
          child: _ActiveRideDetailsSheet(
            onNewRide: _startNewRide,
            onCancelRide: _showRideCancellation,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ride = context
        .select<RideController, _RideHomeSelection>(_RideHomeSelection.new)
        .controller;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncWakeLock(ride.shouldTrackDriver);
    });
    final map = context
        .select<MapController, _MapHomeSelection>(_MapHomeSelection.new)
        .controller;
    final request = ride.currentRequest;
    final activeRide = ride.currentRide;
    _syncSearchingRequestMap(ride, map);
    _openPrepaymentIfNeeded(request);
    _ensureAvailableCategory(ride.categoryOptions);

    final requestPickup = _point(request?.pickupLat, request?.pickupLng);
    final requestDestination = _point(request?.destinationLat, request?.destinationLng);
    final ridePickup = _point(activeRide?.pickupLat, activeRide?.pickupLng);
    final rideDestination = _point(activeRide?.destinationLat, activeRide?.destinationLng);

    final hasActiveRoute = request != null || activeRide != null;
    final mapPickup = hasActiveRoute
        ? (ridePickup ?? requestPickup ?? map.pickup?.toLatLng())
        : (map.pickup?.toLatLng() ?? ridePickup ?? requestPickup);
    final mapDestination = hasActiveRoute
        ? (rideDestination ?? requestDestination ?? map.destination?.toLatLng())
        : (map.destination?.toLatLng() ?? rideDestination ?? requestDestination);
    final pickingMapCenter = map.isPicking
        ? (map.pickingCenter ??
            (map.isPickingPickup ? mapPickup : mapDestination) ??
            mapPickup ??
            mapDestination)
        : null;
    final liveTracking = ride.shouldTrackDriver;
    final displayedRoute =
        liveTracking ? ride.liveRoutePoints : map.polyline;
    final nativeTrackingRoute = liveTracking &&
            ride.nativeTrackingRoutePoints.length >= 2
        ? ride.nativeTrackingRoutePoints
        : displayedRoute;
    final liveNavigationTarget = ClientRideNavigationPolicy.navigationTarget(
      rideInProgress: ride.isRideInProgress,
      pickup: mapPickup,
      destination: mapDestination,
    );
    final useNativeClientNavigation =
        ClientRideNavigationPolicy.useNativeTopView(
      nativeSupported: NativeDriverTrackingMap.isSupported,
      trackingDriver: liveTracking,
      hasDriverPosition: ride.driverPosition != null,
    );
    final activeStatus = activeRide?.status ?? request?.status ?? '';
    final showCompactTrackingUi = <String>{
      'queued',
      'accepted',
      'driver_arriving',
      'driver_arrived',
      'in_progress',
    }.contains(activeStatus);
    final showSearchCleanUi = activeStatus == 'searching';
    final rideVehicleType = (activeRide?.vehicleCategory ?? request?.vehicleCategory ?? selectedCategory).contains('moto')
        ? 'moto'
        : 'car';
    final showMap = map.isPicking || map.route != null || request != null || activeRide != null;
    final showNearbyFleet = showMap &&
        !liveTracking &&
        activeRide == null &&
        (request == null || request.status == 'searching');
    final fleetCenter = mapPickup ?? mapDestination;
    _syncNearbyFleet(
      ride: ride,
      enabled: !_mapVisualsPaused && showNearbyFleet && fleetCenter != null,
      center: fleetCenter,
      vehicleType: rideVehicleType,
    );
    final nearbyMapVehicles = showNearbyFleet
        ? ride.nearbyOnlineDrivers
            .map(
              (driver) => MapVehicleMarker(
                id: driver.driverId,
                position: LatLng(driver.lat, driver.lng),
                bearing: driver.bearing,
                vehicleType: driver.vehicleType,
              ),
            )
            .toList()
        : const <MapVehicleMarker>[];

    final pickupMapMarkers = _selectingPickupPoint
        ? _pickupCandidates
            .map(
              (candidate) => MapPickupMarker(
                id: candidate.id,
                position: candidate.position,
                selected: candidate.id == _selectedPickupCandidateId,
              ),
            )
            .toList(growable: false)
        : const <MapPickupMarker>[];

    PickupCandidateModel? selectedPickupCandidate;
    if (_selectingPickupPoint) {
      for (final candidate in _pickupCandidates) {
        if (candidate.id == _selectedPickupCandidateId) {
          selectedPickupCandidate = candidate;
          break;
        }
      }
    }
    final pickupCameraFocus = selectedPickupCandidate?.position;
    final manualRecenterTarget = liveTracking
        ? ride.driverPosition
        : pickupCameraFocus ?? pickingMapCenter ?? mapPickup ?? mapDestination;

    if (!showMap) {
      return _ClientMainShell(
        index: _selectedTab,
        onIndexChanged: (value) => setState(() => _selectedTab = value),
        home: _HomeShell(
          pickup: pickupController.text,
          loading: map.loading,
          onSearch: () => _openTripPlanner(destinationFocus: true),
          onCurrentLocation: _loadCurrentLocation,
          onMoto: () {
            setState(() => selectedCategory = 'x_moto');
            _openTripPlanner(destinationFocus: true);
          },
          onHistory: () => setState(() => _selectedTab = 2),
          onProfile: () => setState(() => _selectedTab = 3),
        ),
        options: ClientOptionsTab(onTrip: (category) {
          setState(() => selectedCategory = category);
          _openTripPlanner(destinationFocus: true);
        }),
        activity: const ClientActivityTab(),
        account: const ClientAccountTab(),
      );
    }

    return Scaffold(
      backgroundColor: AppTheme.isDark(context) ? Colors.black : Colors.white,
      body: SafeArea(
        top: true,
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final viewportHeight = constraints.maxHeight;
            final panelHeight = _selectingPickupPoint
              ? _resolvePanelHeight(
                  viewportHeight: viewportHeight,
                  factor: .42,
                  minimum: 330,
                  maximum: 430,
                )
              : map.isPicking
                  ? _resolvePanelHeight(
                      viewportHeight: viewportHeight,
                      factor: .30,
                      minimum: 230,
                      maximum: 320,
                    )
              : showCompactTrackingUi || showSearchCleanUi
                  ? 138.0
                  : ride.currentRequest != null || ride.currentRide != null
                      ? _resolvePanelHeight(
                          viewportHeight: viewportHeight,
                          factor: .40,
                          minimum: 300,
                          maximum: 440,
                        )
                      : _resolvePanelHeight(
                          viewportHeight: viewportHeight,
                          factor: .54,
                          minimum: 420,
                          maximum: 560,
                        );

            return Stack(
              fit: StackFit.expand,
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: Offstage(
                  offstage: _mapVisualsPaused,
                  child: TickerMode(
                    enabled: !_mapVisualsPaused,
                    child: RepaintBoundary(
                      child: useNativeClientNavigation
                      ? NativeDriverTrackingMap(
                          controller: _driverTrackingMapController,
                          currentPosition: nativeTrackingRoute.isNotEmpty
                              ? nativeTrackingRoute.first
                              : mapPickup,
                          destination: liveNavigationTarget,
                          intermediateStop: ride.queuedApproachWaypoint,
                          routePoints: nativeTrackingRoute,
                          showRoute: nativeTrackingRoute.length >= 2,
                          driverPosition: ride.driverPosition,
                          driverBearing: ride.driverBearing,
                          driverSpeedMps: ride.driverSpeedMps,
                          driverAccuracyMeters: ride.driverAccuracyMeters,
                          driverLocationAt: ride.driverLocationAt,
                          driverLocationListenable:
                              ride.driverTrackingTarget,
                          is3D: _clientRideMap3D,
                          bottomPadding: panelHeight + 24,
                          navigationZoom: 16.65,
                          onUserCameraInteraction: _markMapCameraDetached,
                        )
                      : AppMapView(
                          currentPosition: pickingMapCenter ?? mapPickup,
                          destination: map.isPicking
                              ? null
                              : (liveTracking
                                  ? liveNavigationTarget
                                  : mapDestination),
                          routePoints: displayedRoute,
                          showRoute: displayedRoute.length >= 2,
                          label: map.isPicking
                              ? 'Ajuste o pino no mapa'
                              : (request == null && activeRide == null
                                  ? null
                                  : (ride.liveRouteLoading
                                      ? '${ride.statusLabel} · recalculando rota'
                                      : ride.statusLabel)),
                          vehicleIcon: rideVehicleType == 'moto'
                              ? Icons.two_wheeler_rounded
                              : Icons.directions_car_filled_rounded,
                          vehicleType: rideVehicleType,
                          vehiclePosition:
                              liveTracking ? ride.driverPosition : null,
                          vehicleBearing:
                              liveTracking ? ride.driverBearing : null,
                          vehicleSpeedMps:
                              liveTracking ? ride.driverSpeedMps : 0,
                          showVehicleMarker:
                              liveTracking && ride.driverPosition != null,
                          animateVehiclePreview: false,
                          showPickupMarker:
                              !map.isPicking && displayedRoute.length >= 2,
                          showDestinationMarker:
                              !map.isPicking && displayedRoute.length >= 2,
                          pickingMode: map.isPicking,
                          onCameraMove: (center) => context
                              .read<MapController>()
                              .updatePickingCenter(center),
                          onMapTap: _selectingPickupPoint
                              ? _handlePickupMapTap
                              : null,
                          onUserCameraInteraction: _markMapCameraDetached,
                          cameraFocus: pickupCameraFocus,
                          cameraFocusZoom: 17.45,
                          cameraFocusRevision: _pickupCameraRevision,
                          recenterTarget: manualRecenterTarget,
                          recenterZoom: _selectingPickupPoint ? 17.45 : 16.4,
                          recenterRevision: _mapRecenterRevision,
                          automaticCameraUpdates: request == null &&
                              activeRide == null &&
                              !_selectingPickupPoint,
                          pickupMarkers: pickupMapMarkers,
                          bottomPadding: panelHeight + 24,
                          navigationMode: false,
                          // O fallback não acompanha automaticamente. No Android,
                          // a corrida usa a PlatformView nativa acima.
                          followVehicle: false,
                          navigationZoom: 16.4,
                          nearbyVehicles: nearbyMapVehicles,
                          updatesPaused: _mapVisualsPaused,
                        ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: PointerInterceptor(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _MapRoundButton(
                          icon: Icons.arrow_back_rounded,
                          onTap: () {
                            if (_selectingPickupPoint) {
                              unawaited(_cancelPickupSelection());
                            } else if (map.isPicking) {
                              context.read<MapController>().cancelPicking();
                            } else if (map.route != null &&
                                ride.currentRequest == null) {
                              context.read<MapController>().clearRoute();
                              context
                                  .read<RideController>()
                                  .clearCategoryOptions();
                            } else {
                              Navigator.of(context).maybePop();
                            }
                          },
                        ),
                        Row(
                          children: [
                            _MapRoundButton(
                              icon: Icons.layers_rounded,
                              label: useNativeClientNavigation
                                  ? (_clientRideMap3D ? '3D' : '2D')
                                  : null,
                              onTap: () {
                                if (!useNativeClientNavigation) return;
                                setState(() {
                                  _clientRideMap3D = !_clientRideMap3D;
                                });
                              },
                            ),
                            if (_mapCameraDetached &&
                                manualRecenterTarget != null) ...[
                              const SizedBox(width: 10),
                              _MapRoundButton(
                                icon: Icons.my_location_rounded,
                                onTap: () => _recenterClientMap(
                                  native: useNativeClientNavigation,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (showCompactTrackingUi || showSearchCleanUi)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: PointerInterceptor(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 76, 16, 0),
                      child: showSearchCleanUi
                          ? const _RideSearchMetricsCard()
                          : const _RideTrackingMetricsCard(),
                    ),
                  ),
                ),
              if (_selectingPickupPoint)
                _BottomSurface(
                  height: panelHeight,
                  child: _PickupCandidatePanel(
                    candidates: _pickupCandidates,
                    selectedId: _selectedPickupCandidateId,
                    loading: map.loading || ride.categoryOptionsLoading,
                    onSelected: (candidate) =>
                        unawaited(_selectPickupCandidate(candidate)),
                    onBack: () => unawaited(_cancelPickupSelection()),
                    onConfirm: () => unawaited(_confirmPickupSelection()),
                  ),
                )
              else if (map.isPicking)
                _BottomSurface(
                  height: panelHeight,
                  child: _PickOnMapPanel(
                    pickupController: pickupController,
                    destinationController: destinationController,
                    onConfirm: _confirmPickedPoint,
                  ),
                )
              else if (showCompactTrackingUi || showSearchCleanUi)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: PointerInterceptor(
                    child: SafeArea(
                      top: false,
                      minimum: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                      child: showSearchCleanUi
                          ? _CompactSearchStatusCard(
                              onMore: _showActiveRideDetails,
                            )
                          : _CompactDriverTrackingCard(
                              onMore: _showActiveRideDetails,
                            ),
                    ),
                  ),
                )
              else if (ride.currentRequest != null || ride.currentRide != null)
                _BottomSurface(
                  height: panelHeight,
                  child: _ActiveRidePanel(
                    onNewRide: _startNewRide,
                    onCancelRide: _showRideCancellation,
                  ),
                )
              else if (map.route != null)
                _BottomSurface(
                  height: panelHeight,
                  child: _CategoryPanel(
                    pickup: pickupController.text,
                    destination: destinationController.text,
                    selectedCategory: selectedCategory,
                    paymentMethod: paymentMethod,
                    paymentTiming: paymentTiming,
                    paymentChannel: paymentChannel,
                    distanceKm: map.route?.distanceKm,
                    durationMin: map.route?.durationMin,
                    options: ride.categoryOptions,
                    pricingLoading: ride.categoryOptionsLoading,
                    pricingError: ride.categoryOptionsError,
                    coverageBlocked: !ride.routeServiceable,
                    loading: ride.loading || map.loading || _loadingPickupCandidates,
                    error: ride.error ?? map.error,
                    onRetryPrices: () => _refreshCategoryOptions(),
                    onEditRoute: () =>
                        _openTripPlanner(destinationFocus: true),
                    onCategoryChanged: (value) =>
                        setState(() => selectedCategory = value),
                    onPaymentTap: () async {
                      await Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const PaymentMethodsPage(),
                        ),
                      );
                      if (mounted) await _loadDefaultPaymentMethod();
                    },
                    onPaymentChanged: (value) =>
                        setState(() {
                          paymentMethod = value.method;
                          paymentTiming = value.timing;
                          paymentChannel = value.channel;
                        }),
                    onConfirm: _preparePickupSelection,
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

class _RideHomeSelection {
  final RideController controller;
  final Object state;

  _RideHomeSelection(this.controller)
      : state = (
          controller.currentRequest,
          controller.currentRide,
          controller.shouldTrackDriver,
          controller.liveRoutePoints,
          controller.nativeTrackingRoutePoints,
          controller.driverPosition,
          controller.driverBearing,
          controller.driverSpeedMps,
          controller.driverAccuracyMeters,
          controller.driverLocationAt,
          controller.isRideInProgress,
          controller.liveRouteLoading,
          controller.nearbyOnlineDrivers,
          controller.queuedApproachWaypoint,
          controller.routeServiceable,
          controller.categoryOptions,
          controller.categoryOptionsLoading,
          controller.categoryOptionsError,
          controller.loading,
          controller.error,
          controller.statusLabel,
        );

  @override
  bool operator ==(Object other) =>
      other is _RideHomeSelection && state == other.state;

  @override
  int get hashCode => state.hashCode;
}

class _MapHomeSelection {
  final MapController controller;
  final Object state;

  _MapHomeSelection(this.controller)
      : state = (
          controller.pickup,
          controller.destination,
          controller.route,
          controller.polyline,
          controller.pickTarget,
          controller.pickingCenter,
          controller.loading,
          controller.error,
        );

  @override
  bool operator ==(Object other) =>
      other is _MapHomeSelection && state == other.state;

  @override
  int get hashCode => state.hashCode;
}

class _ClientMainShell extends StatelessWidget {
  final int index;
  final ValueChanged<int> onIndexChanged;
  final Widget home;
  final Widget options;
  final Widget activity;
  final Widget account;

  const _ClientMainShell({
    required this.index,
    required this.onIndexChanged,
    required this.home,
    required this.options,
    required this.activity,
    required this.account,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: index,
        children: [home, options, activity, account],
      ),
      bottomNavigationBar: _ClientBottomNavigation(
        index: index,
        onChanged: onIndexChanged,
      ),
    );
  }
}

class _ClientBottomNavigation extends StatelessWidget {
  final int index;
  final ValueChanged<int> onChanged;
  const _ClientBottomNavigation({required this.index, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark(context);
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(22, 0, 22, 12),
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 7),
        decoration: BoxDecoration(
          color: AppTheme.cardColor(context),
          borderRadius: BorderRadius.circular(34),
          border: Border.all(color: AppTheme.borderColor(context)),
          boxShadow: [
            if (!isDark)
              BoxShadow(
                color: Colors.black.withOpacity(.06),
                blurRadius: 24,
                offset: const Offset(0, 10),
              ),
          ],
        ),
        child: Row(
          children: [
            _item(context, 0, Icons.home_rounded, 'Início'),
            _item(context, 1, Icons.apps_rounded, 'Opções'),
            _item(context, 2, Icons.receipt_long_rounded, 'Atividade'),
            _item(context, 3, Icons.person_outline_rounded, 'Conta'),
          ],
        ),
      ),
    );
  }

  Widget _item(BuildContext context, int itemIndex, IconData icon, String label) {
    final active = index == itemIndex;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(26),
        onTap: () => onChanged(itemIndex),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            color: active ? AppTheme.softCardColor(context) : Colors.transparent,
            borderRadius: BorderRadius.circular(26),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: active ? AppTheme.textColor(context) : AppTheme.mutedColor(context), size: 23),
              const SizedBox(height: 3),
              Text(
                label,
                style: TextStyle(
                  color: active ? AppTheme.textColor(context) : AppTheme.mutedColor(context),
                  fontSize: 12,
                  fontWeight: active ? FontWeight.w500 : FontWeight.w300,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HomeShell extends StatelessWidget {
  final String pickup;
  final bool loading;
  final VoidCallback onSearch;
  final VoidCallback onCurrentLocation;
  final VoidCallback onMoto;
  final VoidCallback onHistory;
  final VoidCallback onProfile;

  const _HomeShell({
    required this.pickup,
    required this.loading,
    required this.onSearch,
    required this.onCurrentLocation,
    required this.onMoto,
    required this.onHistory,
    required this.onProfile,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 130),
        children: [
          _HomeTabs(onRide: onSearch, onMoto: onMoto),
          const SizedBox(height: 26),
          _WhereToButton(onTap: onSearch),
          const SizedBox(height: 18),
          _RecentLocationCard(
            title: pickup.trim().isEmpty ? 'Usar localização atual' : pickup,
            subtitle: pickup.trim().isEmpty ? 'Detectar automaticamente' : 'Partida selecionada',
            onTap: onCurrentLocation,
            loading: loading,
          ),
          const SizedBox(height: 28),
          Row(
            children: [
              Expanded(child: Text('Para você', style: Theme.of(context).textTheme.headlineSmall)),
              _SoftCircleButton(icon: Icons.arrow_forward_rounded, onTap: onSearch),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(child: _ServiceShortcut(asset: 'assets/vehicles/car_top.png', label: 'Viagem', onTap: onSearch)),
              const SizedBox(width: 14),
              Expanded(child: _ServiceShortcut(asset: 'assets/vehicles/moto_top.png', label: 'Moto', onTap: onMoto)),
              const SizedBox(width: 14),
              Expanded(child: _ServiceShortcutIcon(icon: Icons.schedule_rounded, label: 'Reserve', onTap: onSearch)),
              const SizedBox(width: 14),
              Expanded(child: _ServiceShortcutIcon(icon: Icons.person_pin_circle_rounded, label: 'Conta', onTap: onProfile)),
            ],
          ),
          const SizedBox(height: 28),
          _CityInfoCard(onTap: onSearch),
        ],
      ),
    );
  }
}

class _HomeTabs extends StatelessWidget {
  final VoidCallback onRide;
  final VoidCallback onMoto;
  const _HomeTabs({required this.onRide, required this.onMoto});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _TabLabel(asset: 'assets/vehicles/car_top.png', label: 'Corridas', active: true, onTap: onRide),
        const SizedBox(width: 30),
        _TabLabel(asset: 'assets/vehicles/moto_top.png', label: 'Moto', active: false, onTap: onMoto),
      ],
    );
  }
}

class _TabLabel extends StatelessWidget {
  final String asset;
  final String label;
  final bool active;
  final VoidCallback onTap;
  const _TabLabel({required this.asset, required this.label, required this.active, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final color = active ? AppTheme.textColor(context) : AppTheme.mutedColor(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset(asset, width: 30, height: 22, fit: BoxFit.contain),
            const SizedBox(width: 8),
            Text(label, style: TextStyle(color: color, fontSize: 22, fontWeight: FontWeight.w600, letterSpacing: -.4)),
          ],
        ),
        const SizedBox(height: 10),
        AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          height: 3,
          width: active ? 110 : 0,
          decoration: BoxDecoration(color: AppTheme.textColor(context), borderRadius: BorderRadius.circular(999)),
        ),
      ],
        ),
      ),
    );
  }
}

class _WhereToButton extends StatelessWidget {
  final VoidCallback onTap;
  const _WhereToButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.softCardColor(context),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          height: 72,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
          children: [
              Icon(Icons.search_rounded, color: AppTheme.textColor(context), size: 30),
              const SizedBox(width: 14),
              Expanded(child: Text('Para onde?', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontSize: 23, fontWeight: FontWeight.w500))),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(color: AppTheme.cardColor(context), borderRadius: BorderRadius.circular(999)),
                child: Row(children: [Icon(Icons.calendar_today_rounded, color: AppTheme.textColor(context), size: 17), const SizedBox(width: 8), Text('Mais tarde', style: TextStyle(color: AppTheme.textColor(context), fontWeight: FontWeight.w500))]),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RecentLocationCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final bool loading;
  final VoidCallback onTap;
  const _RecentLocationCard({required this.title, required this.subtitle, required this.loading, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.cardColor(context),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), border: Border.all(color: AppTheme.borderColor(context))),
          child: Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(color: AppTheme.softCardColor(context), borderRadius: BorderRadius.circular(15)),
                child: loading
                    ? const AppShimmer(
                        child: Padding(
                          padding: EdgeInsets.all(7),
                          child: SkeletonBox(height: 38, radius: 12),
                        ),
                      )
                    : Icon(Icons.history_rounded, color: AppTheme.textColor(context)),
              ),
              const SizedBox(width: 15),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 3),
                    Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodyMedium),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: AppTheme.mutedColor(context)),
            ],
          ),
        ),
      ),
    );
  }
}

class _SoftCircleButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  const _SoftCircleButton({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.softCardColor(context),
      shape: const CircleBorder(),
      child: InkWell(customBorder: const CircleBorder(), onTap: onTap, child: SizedBox(width: 52, height: 52, child: Icon(icon, color: AppTheme.textColor(context)))),
    );
  }
}

class _ServiceShortcut extends StatelessWidget {
  final String asset;
  final String label;
  final VoidCallback onTap;
  const _ServiceShortcut({required this.asset, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Column(
        children: [
          Container(
            width: 82,
            height: 82,
            decoration: BoxDecoration(color: AppTheme.softCardColor(context), shape: BoxShape.circle),
            child: Center(child: Image.asset(asset, width: 58, height: 45, fit: BoxFit.contain)),
          ),
          const SizedBox(height: 10),
          Text(label, maxLines: 1, style: TextStyle(color: AppTheme.textColor(context), fontSize: 15, fontWeight: FontWeight.w500)),
        ],
      ),
    );
  }
}

class _ServiceShortcutIcon extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _ServiceShortcutIcon({required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Column(
        children: [
          Container(width: 82, height: 82, decoration: BoxDecoration(color: AppTheme.softCardColor(context), shape: BoxShape.circle), child: Icon(icon, color: AppTheme.textColor(context), size: 30)),
          const SizedBox(height: 10),
          Text(label, maxLines: 1, style: TextStyle(color: AppTheme.textColor(context), fontSize: 15, fontWeight: FontWeight.w500)),
        ],
      ),
    );
  }
}

class _CityInfoCard extends StatelessWidget {
  final VoidCallback onTap;
  const _CityInfoCard({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        decoration: BoxDecoration(color: AppTheme.cardColor(context), borderRadius: BorderRadius.circular(18), border: Border.all(color: AppTheme.borderColor(context))),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              height: 148,
              decoration: BoxDecoration(color: AppTheme.softCardColor(context)),
              child: Center(child: Icon(Icons.local_taxi_rounded, color: AppTheme.mutedColor(context), size: 58)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('O app está disponível na sua cidade', style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 8),
                  Text('Viagens, moto e categorias com estimativa em tempo real.', style: Theme.of(context).textTheme.bodyLarge),
                  const SizedBox(height: 18),
                  Text('Planejar próxima viagem →', style: TextStyle(color: AppTheme.textColor(context), fontSize: 16, fontWeight: FontWeight.w500)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HomeBottomNav extends StatelessWidget {
  final VoidCallback onHistory;
  final VoidCallback onProfile;
  const _HomeBottomNav({required this.onHistory, required this.onProfile});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(24, 0, 24, 14),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        decoration: BoxDecoration(color: const Color(0xFF171717), borderRadius: BorderRadius.circular(34), border: Border.all(color: const Color(0xFF2A2A2A))),
        child: Row(
          children: [
            Expanded(child: _BottomNavItem(icon: Icons.home_rounded, label: 'Início', active: true, onTap: () {})),
            Expanded(child: _BottomNavItem(icon: Icons.apps_rounded, label: 'Opções', active: false, onTap: () {})),
            Expanded(child: _BottomNavItem(icon: Icons.receipt_long_rounded, label: 'Atividade', active: false, onTap: onHistory)),
            Expanded(child: _BottomNavItem(icon: Icons.person_outline_rounded, label: 'Conta', active: false, onTap: onProfile)),
          ],
        ),
      ),
    );
  }
}

class _BottomNavItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;
  const _BottomNavItem({required this.icon, required this.label, required this.active, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(26),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(color: active ? const Color(0xFF2A2A2A) : Colors.transparent, borderRadius: BorderRadius.circular(26)),
        child: Column(mainAxisSize: MainAxisSize.min, children: [Icon(icon, color: active ? Colors.white : const Color(0xFF9B9B9B), size: 23), const SizedBox(height: 3), Text(label, style: TextStyle(color: active ? Colors.white : const Color(0xFF9B9B9B), fontSize: 12, fontWeight: FontWeight.w400))]),
      ),
    );
  }
}

class _BottomSurface extends StatelessWidget {
  final double height;
  final Widget child;

  const _BottomSurface({
    required this.height,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      height: height,
      child: PointerInterceptor(
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (_) {},
          onPointerMove: (_) {},
          child: PhysicalModel(
            color: AppTheme.cardColor(context),
            elevation: 24,
            shadowColor: Colors.black87,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(22),
              topRight: Radius.circular(22),
            ),
            clipBehavior: Clip.antiAlias,
            child: ColoredBox(
              color: AppTheme.cardColor(context),
              child: SafeArea(
                top: false,
                child: SizedBox.expand(child: child),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PickupCandidatePanel extends StatelessWidget {
  final List<PickupCandidateModel> candidates;
  final String? selectedId;
  final bool loading;
  final ValueChanged<PickupCandidateModel> onSelected;
  final VoidCallback onBack;
  final VoidCallback onConfirm;

  const _PickupCandidatePanel({
    required this.candidates,
    required this.selectedId,
    required this.loading,
    required this.onSelected,
    required this.onBack,
    required this.onConfirm,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _PanelBackButton(onTap: onBack),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Onde o motorista deve parar?',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: AppTheme.textColor(context),
                        fontSize: 19,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Escolha um ponto seguro e acessível na rua.',
                      style: TextStyle(
                        color: AppTheme.mutedColor(context),
                        fontWeight: FontWeight.w300,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: ListView.separated(
              itemCount: candidates.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final candidate = candidates[index];
                final selected = candidate.id == selectedId;
                final walking = candidate.walkingDistanceM <= 5
                    ? 'No local informado'
                    : '${candidate.walkingDistanceM} m a pé';
                return Material(
                  color: selected
                      ? AppTheme.softCardColor(context)
                      : AppTheme.cardColor(context),
                  borderRadius: BorderRadius.circular(15),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(15),
                    onTap: loading ? null : () => onSelected(candidate),
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(15),
                        border: Border.all(
                          color: selected
                              ? AppTheme.textColor(context)
                              : AppTheme.borderColor(context),
                          width: selected ? 1.8 : 1,
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: selected
                                  ? AppTheme.textColor(context)
                                  : AppTheme.softCardColor(context),
                              shape: BoxShape.circle,
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              '${index + 1}',
                              style: TextStyle(
                                color: selected
                                    ? AppTheme.cardColor(context)
                                    : AppTheme.textColor(context),
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  candidate.address,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: AppTheme.textColor(context),
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  '$walking • ${candidate.routeDurationMin} min até o destino',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: AppTheme.mutedColor(context),
                                    fontSize: 13,
                                    fontWeight: FontWeight.w300,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Icon(
                            selected
                                ? Icons.check_circle_rounded
                                : Icons.radio_button_unchecked_rounded,
                            color: selected
                                ? AppTheme.textColor(context)
                                : AppTheme.mutedColor(context),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          AppButton(
            height: 54,
            label: 'Confirmar ponto de partida',
            icon: Icons.location_on_rounded,
            loading: loading,
            onPressed: selectedId == null || loading ? null : onConfirm,
          ),
        ],
      ),
    );
  }
}

class _PickOnMapPanel extends StatelessWidget {
  final TextEditingController pickupController;
  final TextEditingController destinationController;
  final Future<void> Function() onConfirm;
  const _PickOnMapPanel({
    required this.pickupController,
    required this.destinationController,
    required this.onConfirm,
  });

  @override
  Widget build(BuildContext context) {
    final map = context.watch<MapController>();
    final isPickup = map.isPickingPickup;
    final title = isPickup ? 'Confirme o local de partida' : 'Confirme o destino';
    final subtitle = isPickup ? pickupController.text : destinationController.text;

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 18, 24, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _PanelBackButton(onTap: () => context.read<MapController>().cancelPicking()),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: AppTheme.textColor(context), fontSize: 22, fontWeight: FontWeight.w600, letterSpacing: -.4)), const SizedBox(height: 3), Text(subtitle.trim().isEmpty ? 'Arraste o mapa até o pino' : subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: AppTheme.mutedColor(context), fontSize: 15, fontWeight: FontWeight.w300))])),
              IconButton(onPressed: () => context.read<MapController>().cancelPicking(), icon: Icon(Icons.search_rounded, color: AppTheme.textColor(context), size: 28)),
            ],
          ),
          const SizedBox(height: 16),
          _SelectedPointCard(label: isPickup ? 'Ponto de partida selecionado' : 'Destino selecionado', subtitle: 'Ajuste o mapa para definir o ponto exato.'),
          const SizedBox(height: 16),
          AppButton(height: 56, label: isPickup ? 'Confirmar partida' : 'Confirmar destino', loading: map.loading, onPressed: () => onConfirm()),
        ],
      ),
    );
  }
}

class _SelectedPointCard extends StatelessWidget {
  final String label;
  final String subtitle;
  const _SelectedPointCard({required this.label, required this.subtitle});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: AppTheme.softCardColor(context), borderRadius: BorderRadius.circular(16), border: Border.all(color: AppTheme.textColor(context), width: 1.5)),
      child: Row(children: [Icon(Icons.radio_button_checked_rounded, color: AppTheme.textColor(context)), const SizedBox(width: 12), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(label, style: TextStyle(color: AppTheme.textColor(context), fontWeight: FontWeight.w600, fontSize: 16)), const SizedBox(height: 3), Text(subtitle, style: TextStyle(color: AppTheme.mutedColor(context), fontWeight: FontWeight.w300))]))]),
    );
  }
}

class _CategoryPanel extends StatelessWidget {
  final String pickup;
  final String destination;
  final String selectedCategory;
  final String paymentMethod;
  final String paymentTiming;
  final String paymentChannel;
  final double? distanceKm;
  final int? durationMin;
  final List<Map<String, dynamic>> options;
  final bool pricingLoading;
  final String? pricingError;
  final bool coverageBlocked;
  final bool loading;
  final String? error;
  final VoidCallback onRetryPrices;
  final VoidCallback onEditRoute;
  final ValueChanged<String> onCategoryChanged;
  final VoidCallback onPaymentTap;
  final ValueChanged<_PaymentSelection> onPaymentChanged;
  final VoidCallback onConfirm;

  const _CategoryPanel({
    required this.pickup,
    required this.destination,
    required this.selectedCategory,
    required this.paymentMethod,
    required this.paymentTiming,
    required this.paymentChannel,
    required this.distanceKm,
    required this.durationMin,
    required this.options,
    required this.pricingLoading,
    required this.pricingError,
    required this.coverageBlocked,
    required this.loading,
    required this.error,
    required this.onRetryPrices,
    required this.onEditRoute,
    required this.onCategoryChanged,
    required this.onPaymentTap,
    required this.onPaymentChanged,
    required this.onConfirm,
  });

  @override
  Widget build(BuildContext context) {
    Map<String, dynamic>? selectedOption;
    for (final option in options) {
      if ('${option['code'] ?? ''}' == selectedCategory) {
        selectedOption = option;
        break;
      }
    }
    final canConfirm = selectedOption != null && !pricingLoading && pricingError == null;
    final selectedName = '${selectedOption?['name'] ?? 'viagem'}';

    return Column(
      mainAxisSize: MainAxisSize.max,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 16, 22, 8),
          child: Row(
            children: [
              _PanelBackButton(onTap: onEditRoute),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      destination.trim().isEmpty ? 'Escolha sua viagem' : destination,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: AppTheme.textColor(context),
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${durationMin ?? 0} min • ${distanceKm?.toStringAsFixed(1) ?? '--'} km',
                      style: TextStyle(
                        color: AppTheme.mutedColor(context),
                        fontWeight: FontWeight.w300,
                      ),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: onEditRoute,
                child: Text('Editar', style: TextStyle(color: AppTheme.textColor(context))),
              ),
            ],
          ),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22),
            child: _InlineError(message: error!),
          ),
        if (pricingError != null && options.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 6),
            child: _PricingWarning(message: pricingError!, onRetry: onRetryPrices),
          ),
        Expanded(
          child: Scrollbar(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(22, 4, 22, 12),
              children: [
                const _SurgeNote(),
                const SizedBox(height: 8),
                if (pricingLoading && options.isEmpty)
                  const _PricingLoading()
                else if (options.isEmpty)
                  _PricingUnavailable(
                    message: pricingError ?? 'Nenhuma categoria com tarifa ativa está disponível.',
                    onRetry: onRetryPrices,
                  )
                else
                  ...options.map((option) {
                    final code = '${option['code'] ?? ''}';
                    final title = '${option['name'] ?? code}';
                    final description = '${option['description'] ?? 'Viagem disponível'}';
                    final optionDuration = _intValue(option['duration_min']) ?? durationMin ?? 0;
                    final price = _doubleValue(option['estimated_price']);
                    final regionMultiplier = _doubleValue(option['region_multiplier'], fallback: 1);
                    final badge = regionMultiplier > 1.001
                        ? 'Tarifa regional × ${regionMultiplier.toStringAsFixed(2)}'
                        : null;
                    return _CategoryOption(
                      code: code,
                      title: title,
                      subtitle: '$optionDuration min • $description',
                      price: price,
                      asset: code == 'x_moto'
                          ? 'assets/vehicles/moto_top.png'
                          : 'assets/vehicles/car_top.png',
                      capacity: _capacity(code),
                      selected: selectedCategory == code,
                      badge: badge,
                      onTap: onCategoryChanged,
                    );
                  }),
              ],
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(22, 12, 22, 16),
          decoration: BoxDecoration(
            color: AppTheme.cardColor(context),
            border: Border(top: BorderSide(color: AppTheme.borderColor(context))),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: _PaymentMiniTile(
                      paymentMethod: paymentMethod,
                      paymentTiming: paymentTiming,
                      paymentChannel: paymentChannel,
                      onTap: onPaymentTap,
                      onChanged: onPaymentChanged,
                    ),
                  ),
                  const SizedBox(width: 12),
                  _ScheduleButton(),
                ],
              ),
              const SizedBox(height: 12),
              AppButton(
                height: 56,
                label: pricingLoading && options.isEmpty
                    ? 'Atualizando tarifas'
                    : coverageBlocked
                        ? 'Rota fora da área atendida'
                        : pricingError != null
                        ? 'Atualize as tarifas'
                        : 'Escolher $selectedName',
                loading: loading || (pricingLoading && options.isEmpty),
                onPressed: canConfirm ? onConfirm : null,
              ),
            ],
          ),
        ),
      ],
    );
  }

  static double _doubleValue(dynamic value, {double fallback = 0}) {
    if (value is num) return value.toDouble();
    return double.tryParse('${value ?? ''}') ?? fallback;
  }

  static int? _intValue(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.round();
    return int.tryParse('${value ?? ''}');
  }

  static int _capacity(String code) {
    switch (code) {
      case 'x_moto':
        return 1;
      case 'x_xl':
        return 6;
      default:
        return 4;
    }
  }
}

class _PricingLoading extends StatelessWidget {
  const _PricingLoading();

  @override
  Widget build(BuildContext context) {
    return AppShimmer(
      child: Column(
        children: [
          for (var index = 0; index < 3; index++) ...[
            Container(
              height: 82,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppTheme.softCardColor(context),
                borderRadius: BorderRadius.circular(18),
              ),
              child: const Row(
                children: [
                  SkeletonBox(width: 58, height: 48, radius: 14),
                  SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SkeletonBox(width: 150, height: 15),
                        SizedBox(height: 9),
                        SkeletonBox(width: 210, height: 11),
                      ],
                    ),
                  ),
                  SizedBox(width: 12),
                  SkeletonBox(width: 62, height: 18),
                ],
              ),
            ),
            if (index != 2) const SizedBox(height: 10),
          ],
        ],
      ),
    );
  }
}

class _PricingUnavailable extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _PricingUnavailable({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppTheme.softCardColor(context),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.borderColor(context)),
      ),
      child: Column(
        children: [
          Icon(Icons.price_change_outlined, color: AppTheme.textColor(context), size: 30),
          const SizedBox(height: 10),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(color: AppTheme.mutedColor(context), fontWeight: FontWeight.w300),
          ),
          const SizedBox(height: 12),
          TextButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Atualizar tarifas'),
          ),
        ],
      ),
    );
  }
}

class _PricingWarning extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _PricingWarning({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.softCardColor(context),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onRetry,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Row(
            children: [
              const Icon(Icons.sync_problem_rounded, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  message,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: AppTheme.mutedColor(context), fontWeight: FontWeight.w300),
                ),
              ),
              const Icon(Icons.refresh_rounded, size: 18),
            ],
          ),
        ),
      ),
    );
  }
}

class _CategoryOption extends StatelessWidget {
  final String code;
  final String title;
  final String subtitle;
  final double price;
  final String asset;
  final int capacity;
  final bool selected;
  final String? badge;
  final ValueChanged<String> onTap;
  const _CategoryOption({
    required this.code,
    required this.title,
    required this.subtitle,
    required this.price,
    required this.asset,
    required this.capacity,
    required this.selected,
    this.badge,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? Colors.transparent : AppTheme.cardColor(context),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => onTap(code),
        child: Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: selected ? AppTheme.textColor(context) : Colors.transparent, width: selected ? 2 : 1)),
          child: Row(
            children: [
              SizedBox(width: 72, height: 50, child: Image.asset(asset, fit: BoxFit.contain)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: AppTheme.textColor(context),
                              fontSize: 19,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 5),
                        Icon(Icons.person_rounded, color: AppTheme.textColor(context), size: 16),
                        Text(
                          '$capacity',
                          style: TextStyle(color: AppTheme.textColor(context), fontWeight: FontWeight.w500),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: AppTheme.mutedColor(context), fontWeight: FontWeight.w300),
                    ),
                    if (badge != null) ...[
                      const SizedBox(height: 7),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xFF4668B2),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.bolt_rounded, color: Colors.white, size: 15),
                            const SizedBox(width: 3),
                            Text(badge!, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w500)),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text('R\$ ${price.toStringAsFixed(2).replaceAll('.', ',')}', style: TextStyle(color: AppTheme.textColor(context), fontSize: 17, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }
}

class _TrackingGlassSurface extends StatelessWidget {
  final Widget child;
  final BorderRadius borderRadius;
  final double elevation;
  final VoidCallback? onTap;

  const _TrackingGlassSurface({
    required this.child,
    required this.borderRadius,
    this.elevation = 12,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark(context);
    final surfaceColor = isDark
        ? const Color(0xFF10131A).withOpacity(.66)
        : Colors.white.withOpacity(.78);
    final borderColor = isDark
        ? Colors.white.withOpacity(.13)
        : Colors.white.withOpacity(.72);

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
            color: surfaceColor,
            child: InkWell(
              onTap: onTap,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: borderRadius,
                  border: Border.all(color: borderColor, width: .8),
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


class _RideSearchMetricsCard extends StatelessWidget {
  const _RideSearchMetricsCard();

  @override
  Widget build(BuildContext context) {
    final ride = context.watch<RideController>();
    final request = ride.currentRequest;
    final distanceKm = request?.estimatedDistanceKm?.toDouble() ?? 0;
    final fare = request?.estimatedPrice?.toDouble();

    return _TrackingGlassSurface(
      borderRadius: BorderRadius.circular(24),
      elevation: 12,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 14, 12, 11),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: _TrackingMetricItem(
                    icon: Icons.account_balance_wallet_outlined,
                    iconColor: const Color(0xFFF28A32),
                    label: 'Valor',
                    value: _formatFare(fare),
                  ),
                ),
                const _TrackingMetricDivider(),
                Expanded(
                  child: _TrackingMetricItem(
                    icon: Icons.route_rounded,
                    iconColor: const Color(0xFF4D74F6),
                    label: 'Distância',
                    value: _formatDistance(distanceKm),
                  ),
                ),
                const _TrackingMetricDivider(),
                Expanded(
                  child: _TrackingMetricItem(
                    icon: Icons.radar_rounded,
                    iconColor: const Color(0xFF7766E8),
                    label: 'Tempo de busca',
                    value: ride.searchTimerLabel,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 9),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                minHeight: 3.5,
                value: ride.searchProgress,
                backgroundColor: AppTheme.borderColor(context).withOpacity(.55),
                valueColor: const AlwaysStoppedAnimation<Color>(
                  Color(0xFF6558E8),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CompactSearchStatusCard extends StatelessWidget {
  final VoidCallback onMore;

  const _CompactSearchStatusCard({required this.onMore});

  @override
  Widget build(BuildContext context) {
    final ride = context.watch<RideController>();
    final expandedSearch =
        ride.searchRadiusKm > ride.initialSearchRadiusKm ||
        (ride.searchTotalSeconds > 60 && ride.searchRemainingSeconds <= 60);
    final hasNearbyOffers = ride.offersCount > 0;

    final title = expandedSearch
        ? 'Aumentando espaço de busca'
        : hasNearbyOffers
            ? 'Chamando motoristas próximos'
            : 'Buscando motorista...';
    final subtitle = expandedSearch
        ? 'Ampliamos a área para ${ride.searchRadiusLabel} para encontrar mais opções.'
        : hasNearbyOffers
            ? 'Sua chamada foi enviada. Vá para o local de embarque e aguarde.'
            : 'Procurando motoristas disponíveis perto do embarque.';

    return _TrackingGlassSurface(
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
                    color: const Color(0xFF6558E8).withOpacity(
                      AppTheme.isDark(context) ? .20 : .11,
                    ),
                    borderRadius: BorderRadius.circular(17),
                  ),
                  child: const Icon(
                    Icons.radar_rounded,
                    color: Color(0xFF6558E8),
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
            Row(
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(99),
                    child: LinearProgressIndicator(
                      minHeight: 4,
                      value: ride.searchProgress,
                      backgroundColor:
                          AppTheme.borderColor(context).withOpacity(.55),
                      valueColor: const AlwaysStoppedAnimation<Color>(
                        Color(0xFF6558E8),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  ride.searchTimerLabel,
                  style: TextStyle(
                    color: AppTheme.textColor(context),
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _RideTrackingMetricsCard extends StatelessWidget {
  const _RideTrackingMetricsCard();

  @override
  Widget build(BuildContext context) {
    final ride = context.watch<RideController>();
    final request = ride.currentRequest;
    final currentRide = ride.currentRide;
    final status = currentRide?.status ?? request?.status ?? '';
    final distanceKm = ride.liveDistanceKm ??
        request?.estimatedDistanceKm?.toDouble() ??
        currentRide?.distanceKm?.toDouble() ??
        0;
    final remainingMinutes = status == 'driver_arrived'
        ? 0
        : ride.liveDurationMin ??
            request?.estimatedDurationMin ??
            currentRide?.durationMin ??
            0;
    final fare = (currentRide?.finalPrice ?? request?.estimatedPrice)?.toDouble();
    final arrival = TimeOfDay.fromDateTime(
      DateTime.now().add(Duration(minutes: remainingMinutes < 0 ? 0 : remainingMinutes)),
    ).format(context);

    return _TrackingGlassSurface(
      borderRadius: BorderRadius.circular(24),
      elevation: 12,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
        child: Row(
          children: [
            Expanded(
              child: _TrackingMetricItem(
                icon: Icons.route_rounded,
                iconColor: const Color(0xFF4D74F6),
                label: 'Faltam',
                value: _formatDistance(distanceKm),
              ),
            ),
            const _TrackingMetricDivider(),
            Expanded(
              child: _TrackingMetricItem(
                icon: Icons.schedule_rounded,
                iconColor: const Color(0xFF7766E8),
                label: 'Chegada',
                value: status == 'driver_arrived' ? 'Agora' : arrival,
              ),
            ),
            const _TrackingMetricDivider(),
            Expanded(
              child: _TrackingMetricItem(
                icon: Icons.timer_outlined,
                iconColor: const Color(0xFF20A879),
                label: 'Em',
                value: status == 'driver_arrived'
                    ? '0 min'
                    : '${remainingMinutes < 0 ? 0 : remainingMinutes} min',
              ),
            ),
            const _TrackingMetricDivider(),
            Expanded(
              child: _TrackingMetricItem(
                icon: Icons.account_balance_wallet_outlined,
                iconColor: const Color(0xFFF28A32),
                label: 'Total',
                value: _formatFare(fare),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TrackingMetricItem extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String label;
  final String value;

  const _TrackingMetricItem({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: iconColor.withOpacity(AppTheme.isDark(context) ? .18 : .11),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 17, color: iconColor),
        ),
        const SizedBox(height: 7),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: AppTheme.mutedColor(context),
            fontSize: 10.5,
            fontWeight: FontWeight.w300,
          ),
        ),
        const SizedBox(height: 2),
        SizedBox(
          height: 23,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              maxLines: 1,
              style: TextStyle(
                color: AppTheme.textColor(context),
                fontSize: 17,
                fontWeight: FontWeight.w600,
                letterSpacing: -.25,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _TrackingMetricDivider extends StatelessWidget {
  const _TrackingMetricDivider();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 54,
      color: AppTheme.borderColor(context).withOpacity(.75),
    );
  }
}

class _CompactDriverTrackingCard extends StatelessWidget {
  final VoidCallback onMore;

  const _CompactDriverTrackingCard({required this.onMore});

  @override
  Widget build(BuildContext context) {
    final ride = context.watch<RideController>();
    final request = ride.currentRequest;
    final currentRide = ride.currentRide;
    final profile = ride.driverProfileData ?? const <String, dynamic>{};
    final driver = ride.driverData ?? const <String, dynamic>{};
    final vehicle = ride.vehicleData ?? const <String, dynamic>{};
    final status = currentRide?.status ?? request?.status ?? '';

    final name = '${profile['name'] ?? ''}'.trim().isNotEmpty
        ? '${profile['name']}'.trim()
        : 'Motorista confirmado';
    final avatar = '${profile['avatar_url'] ?? ''}'.trim();
    final rating = num.tryParse('${driver['rating'] ?? ''}')?.toDouble();
    final model = <String>[
      '${vehicle['brand'] ?? ''}'.trim(),
      '${vehicle['model'] ?? ''}'.trim(),
    ].where((value) => value.isNotEmpty).join(' ');
    final plate = '${vehicle['plate'] ?? ''}'.trim().toUpperCase();
    final distanceKm = ride.liveDistanceKm ??
        request?.estimatedDistanceKm?.toDouble() ??
        currentRide?.distanceKm?.toDouble() ??
        0;
    final distanceCaption = status == 'driver_arrived'
        ? 'motorista chegou'
        : status == 'in_progress'
            ? 'restantes'
            : 'até você';
    final statusContext = status == 'driver_arrived'
        ? 'No local de embarque'
        : status == 'in_progress'
            ? 'Viagem em andamento'
            : 'Motorista próximo · vá ao embarque';
    final vehicleSubtitle = model.isEmpty
        ? statusContext
        : '$model · $statusContext';

    return _TrackingGlassSurface(
      borderRadius: BorderRadius.circular(25),
      elevation: 15,
      onTap: onMore,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 13, 11, 13),
        child: Row(
            children: [
              SizedBox(
                width: 58,
                height: 58,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(
                      child: CircleAvatar(
                        backgroundColor: AppTheme.softCardColor(context),
                        backgroundImage: avatar.isNotEmpty ? NetworkImage(avatar) : null,
                        child: avatar.isEmpty
                            ? Icon(
                                Icons.person_rounded,
                                color: AppTheme.textColor(context),
                                size: 27,
                              )
                            : null,
                      ),
                    ),
                    if (rating != null)
                      Positioned(
                        left: -2,
                        bottom: -7,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                            color: AppTheme.cardColor(context),
                            borderRadius: BorderRadius.circular(99),
                            border: Border.all(color: AppTheme.borderColor(context)),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withOpacity(.10),
                                blurRadius: 8,
                                offset: const Offset(0, 3),
                              ),
                            ],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.star_rounded, size: 13, color: Color(0xFF6558E8)),
                              const SizedBox(width: 2),
                              Text(
                                rating.toStringAsFixed(1),
                                style: TextStyle(
                                  color: AppTheme.textColor(context),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: AppTheme.textColor(context),
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -.25,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      vehicleSubtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: AppTheme.mutedColor(context),
                        fontSize: 13,
                        fontWeight: FontWeight.w300,
                      ),
                    ),
                    if (plate.isNotEmpty) ...[
                      const SizedBox(height: 5),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: AppTheme.softCardColor(context),
                          borderRadius: BorderRadius.circular(7),
                        ),
                        child: Text(
                          plate,
                          style: TextStyle(
                            color: AppTheme.textColor(context),
                            fontSize: 10.5,
                            fontWeight: FontWeight.w500,
                            letterSpacing: .35,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Container(
                width: 1,
                height: 47,
                margin: const EdgeInsets.symmetric(horizontal: 11),
                color: AppTheme.borderColor(context),
              ),
              SizedBox(
                width: 64,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        _formatDistance(distanceKm),
                        style: TextStyle(
                          color: AppTheme.textColor(context),
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      distanceCaption,
                      maxLines: 2,
                      style: TextStyle(
                        color: AppTheme.mutedColor(context),
                        fontSize: 10.5,
                        height: 1.15,
                        fontWeight: FontWeight.w300,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 7),
              Material(
                color: AppTheme.softCardColor(context),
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
      ),
    );
  }
}

class _ActiveRideDetailsSheet extends StatelessWidget {
  final VoidCallback onNewRide;
  final Future<bool> Function() onCancelRide;
  const _ActiveRideDetailsSheet({
    required this.onNewRide,
    required this.onCancelRide,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.cardColor(context),
      borderRadius: const BorderRadius.only(
        topLeft: Radius.circular(30),
        topRight: Radius.circular(30),
      ),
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
            padding: const EdgeInsets.fromLTRB(22, 12, 12, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    context.watch<RideController>().isSearchingDriver
                        ? 'Detalhes da busca'
                        : 'Detalhes da corrida',
                    style: TextStyle(
                      color: AppTheme.textColor(context),
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -.35,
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
          Expanded(
            child: _ActiveRidePanel(
              onNewRide: onNewRide,
              onCancelRide: onCancelRide,
            ),
          ),
        ],
      ),
    );
  }
}

String _formatDistance(double? distanceKm) {
  final safe = distanceKm == null || distanceKm.isNaN || distanceKm.isInfinite
      ? 0.0
      : math.max(0, distanceKm);
  return '${safe.toStringAsFixed(1).replaceAll('.', ',')} km';
}

String _formatFare(double? fare) {
  if (fare == null || fare.isNaN || fare.isInfinite) return 'R\$ --';
  return 'R\$ ${math.max(0, fare).toStringAsFixed(2).replaceAll('.', ',')}';
}

class _ActiveRidePanel extends StatelessWidget {
  final VoidCallback? onNewRide;
  final Future<bool> Function()? onCancelRide;
  const _ActiveRidePanel({this.onNewRide, this.onCancelRide});

  @override
  Widget build(BuildContext context) {
    Future<void> openCancellation() async {
      final callback = onCancelRide;
      if (callback != null) {
        await callback();
      } else {
        await RideCancellationSheet.show(context);
      }
    }

    final ride = context.watch<RideController>();
    final request = ride.currentRequest;
    final currentRide = ride.currentRide;
    final status = currentRide?.status ?? request?.status ?? 'searching';
    final double? price = (request?.estimatedPrice ?? currentRide?.finalPrice)?.toDouble();
    final double cancellationFee = (currentRide?.cancellationFee ?? request?.cancellationFee ?? 0).toDouble();
    final paymentMethod = request?.paymentMethod ?? currentRide?.paymentMethod ?? 'cash';
    final paymentTiming = request?.paymentTiming ?? currentRide?.paymentTiming ?? 'postpaid';
    final paymentChannel = request?.paymentChannel ?? currentRide?.paymentChannel ?? 'physical';
    final paymentStatus = request?.paymentStatus ?? currentRide?.paymentStatus ?? 'pending';

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 22, 24, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [Expanded(child: Text(ride.statusLabel, style: TextStyle(color: AppTheme.textColor(context), fontSize: 22, fontWeight: FontWeight.w600))), StatusBadge(label: _shortStatus(status), color: _statusColor(status), icon: _statusIcon(status))]),
          const SizedBox(height: 10),
          Text(_statusDescription(status, ride.offersCount), style: TextStyle(color: AppTheme.mutedColor(context), fontWeight: FontWeight.w300)),
          const SizedBox(height: 16),
          _RouteSummary(pickup: request?.pickupAddress ?? currentRide?.pickupAddress ?? '-', destination: request?.destinationAddress ?? currentRide?.destinationAddress ?? '-', price: price, duration: request?.estimatedDurationMin ?? currentRide?.durationMin),
          const SizedBox(height: 10),
          _RidePaymentTermsCard(
            method: paymentMethod,
            timing: paymentTiming,
            channel: paymentChannel,
            paid: paymentStatus == 'paid',
          ),
          if (status == 'cancelled' && cancellationFee > 0) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: AppTheme.softCardColor(context), borderRadius: BorderRadius.circular(16), border: Border.all(color: AppTheme.borderColor(context))),
              child: Row(children: [
                const Icon(Icons.receipt_long_outlined),
                const SizedBox(width: 10),
                Expanded(child: Text('Taxa de cancelamento', style: TextStyle(color: AppTheme.textColor(context), fontWeight: FontWeight.w400))),
                Text('R\$ ${cancellationFee.toStringAsFixed(2).replaceAll('.', ',')}', style: TextStyle(color: AppTheme.textColor(context), fontWeight: FontWeight.w600)),
              ]),
            ),
          ],
          if (status == 'searching') ...[
            const SizedBox(height: 14),
            const _DriverSearchProgressCard(),
            if (currentRide == null && request?.id.isNotEmpty == true) ...[
              const SizedBox(height: 10),
              AppButton(
                label: 'Alterar pagamento',
                icon: Icons.swap_horiz_rounded,
                variant: AppButtonVariant.secondary,
                onPressed: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => PaymentReceiptPage(
                        rideRequestId: request!.id,
                      ),
                    ),
                  );
                  if (context.mounted) {
                    await context.read<RideController>().loadActiveRide(
                          silent: true,
                        );
                  }
                },
              ),
            ],
          ],
          if (const {
            'awaiting_payment',
            'searching',
            'queued',
            'accepted',
            'driver_arriving',
            'driver_arrived',
            'in_progress',
          }.contains(status)) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                if (status != 'in_progress' &&
                    currentRide?.boardingConfirmedAt == null) ...[
                  Expanded(
                    child: AppButton(
                      label: 'Alterar partida',
                      icon: Icons.trip_origin_rounded,
                      variant: AppButtonVariant.secondary,
                      onPressed: () async {
                        await Navigator.of(context).push<bool>(
                          MaterialPageRoute(
                            builder: (_) => const RideRouteChangePage(
                              changeType: 'pickup',
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: AppButton(
                    label: 'Alterar destino',
                    icon: Icons.location_on_outlined,
                    variant: AppButtonVariant.secondary,
                    onPressed: () async {
                      await Navigator.of(context).push<bool>(
                        MaterialPageRoute(
                          builder: (_) => const RideRouteChangePage(
                            changeType: 'destination',
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ],
          if (status == 'queued' || status == 'driver_arriving' || status == 'accepted' || status == 'driver_arrived') ...[
            const SizedBox(height: 14),
            const _DriverFoundCard(),
            if (status == 'driver_arrived') ...[
              const SizedBox(height: 12),
              _BoardingCodeCard(code: ride.boardingCode),
              if (paymentChannel == 'physical' &&
                  paymentTiming == 'prepaid' &&
                  paymentStatus != 'paid') ...[
                const SizedBox(height: 10),
                AppButton(
                  label: 'Ver instruções de pagamento',
                  icon: paymentMethod == 'pix'
                      ? Icons.pix_rounded
                      : paymentMethod == 'card'
                          ? Icons.credit_card_rounded
                          : Icons.payments_rounded,
                  variant: AppButtonVariant.secondary,
                  onPressed: () {
                    final id = currentRide?.id;
                    if (id != null && id.isNotEmpty) {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => PaymentReceiptPage(rideId: id),
                        ),
                      );
                    }
                  },
                ),
              ],
            ],
          ],
          if (ride.error != null) ...[
            const SizedBox(height: 12),
            _InlineError(message: ride.error!),
          ],
          const SizedBox(height: 16),
          if (status == 'awaiting_payment')
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppButton(
                  label: 'Pagar e buscar motorista',
                  icon: request?.paymentMethod == 'pix'
                      ? Icons.pix_rounded
                      : Icons.credit_card_rounded,
                  onPressed: () {
                    final id = request?.id;
                    if (id != null && id.isNotEmpty) {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => PaymentReceiptPage(
                            rideRequestId: id,
                          ),
                        ),
                      );
                    }
                  },
                ),
                const SizedBox(height: 10),
                AppButton(
                  label: 'Cancelar solicitação',
                  icon: Icons.close_rounded,
                  variant: AppButtonVariant.secondary,
                  loading: ride.loading,
                  onPressed: openCancellation,
                ),
              ],
            )
          else if (status == 'completed')
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppButton(
                  label: currentRide?.paymentStatus == 'paid'
                      ? 'Ver comprovante'
                      : paymentChannel == 'physical'
                          ? 'Pagamento com motorista'
                          : 'Pagar corrida online',
                  icon: currentRide?.paymentStatus == 'paid'
                      ? Icons.verified_rounded
                      : paymentMethod == 'pix'
                          ? Icons.pix_rounded
                          : paymentMethod == 'card'
                              ? Icons.credit_card_rounded
                              : Icons.payments_rounded,
                  onPressed: () {
                    final id = currentRide?.id;
                    if (id != null && id.isNotEmpty) {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => PaymentReceiptPage(rideId: id),
                        ),
                      );
                    }
                  },
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: AppButton(
                        label: 'Avaliar',
                        icon: Icons.star_rounded,
                        variant: AppButtonVariant.secondary,
                        onPressed: () {
                          final id = currentRide?.id;
                          if (id != null && id.isNotEmpty) {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => RideRatingPage(rideId: id),
                              ),
                            );
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: AppButton(
                        label: 'Detalhes',
                        icon: Icons.receipt_long_rounded,
                        variant: AppButtonVariant.secondary,
                        onPressed: () {
                          final id = currentRide?.id;
                          if (id != null && id.isNotEmpty) {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => RideDetailPage(rideId: id),
                              ),
                            );
                          }
                        },
                      ),
                    ),
                  ],
                ),
                if (currentRide?.paymentStatus == 'paid' ||
                    currentRide?.paymentStatus == 'refunded' ||
                    currentRide?.paymentStatus == 'partially_refunded') ...[
                  const SizedBox(height: 10),
                  AppButton(
                    label: 'Nova corrida',
                    icon: Icons.add_rounded,
                    variant: AppButtonVariant.ghost,
                    onPressed: onNewRide ??
                        () => context.read<RideController>().resetFlow(),
                  ),
                ] else ...[
                  const SizedBox(height: 10),
                  AppButton(
                    label: 'Pagar depois e fazer nova corrida',
                    icon: Icons.schedule_rounded,
                    variant: AppButtonVariant.ghost,
                    loading: ride.loading,
                    onPressed: () async {
                      final dismissed = await context
                          .read<RideController>()
                          .dismissCompletedPayment();
                      if (!context.mounted || !dismissed) return;
                      onNewRide?.call();
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Pendência mantida no histórico. Você já pode solicitar outra corrida.',
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ],
            )
          else if (status == 'cancelled' || status == 'expired')
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (paymentChannel == 'online' &&
                    (paymentMethod == 'pix' || paymentMethod == 'card')) ...[
                  AppButton(
                    label: request?.paymentStatus == 'refund_pending'
                        ? 'Acompanhar estorno'
                        : 'Ver estorno',
                    icon: Icons.undo_rounded,
                    variant: AppButtonVariant.secondary,
                    onPressed: () {
                      final id = request?.id;
                      if (id != null && id.isNotEmpty) {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) =>
                                PaymentReceiptPage(rideRequestId: id),
                          ),
                        );
                      }
                    },
                  ),
                  const SizedBox(height: 10),
                ],
                AppButton(
                  label: 'Nova corrida',
                  icon: Icons.add_rounded,
                  onPressed: onNewRide ??
                      () => context.read<RideController>().resetFlow(),
                ),
              ],
            )
          else if (status == 'searching')
            Row(children: [Expanded(child: AppButton(label: 'Atualizar', icon: Icons.radar_rounded, loading: ride.loading, onPressed: () => context.read<RideController>().retrySearchDrivers())), const SizedBox(width: 10), Expanded(child: AppButton(label: 'Cancelar', icon: Icons.close_rounded, variant: AppButtonVariant.secondary, loading: ride.loading, onPressed: openCancellation))])
          else
            AppButton(label: 'Cancelar corrida', icon: Icons.close_rounded, variant: AppButtonVariant.secondary, loading: ride.loading, onPressed: openCancellation),
          const SizedBox(height: 10),
          if (status != 'completed') AppButton(label: 'Segurança', icon: Icons.shield_outlined, variant: AppButtonVariant.ghost, onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const RideSafetyPage()))),
        ],
      ),
    );
  }

  static String _statusDescription(String status, int offersCount) {
    switch (status) {
      case 'awaiting_payment': return 'Finalize o pagamento para iniciar a busca. Nenhum motorista foi chamado ainda.';
      case 'searching': return offersCount > 0 ? 'Chamada enviada para $offersCount motorista(s). Aguardando aceite.' : 'Buscando motoristas por perto.';
      case 'queued': return 'O motorista terminará a viagem atual e seguirá para o seu embarque. O quadrado mostra onde essa viagem termina.';
      case 'accepted':
      case 'driver_arriving': return 'Motorista confirmado. Acompanhe a chegada no mapa.';
      case 'driver_arrived': return 'Seu motorista chegou. Informe o código de embarque antes de iniciar.';
      case 'in_progress': return 'Sua viagem está em andamento.';
      case 'completed': return 'Viagem finalizada com sucesso.';
      case 'cancelled': return 'Esta corrida foi cancelada.';
      case 'expired': return 'A busca terminou sem motorista disponível.';
      default: return 'Acompanhando sua corrida em tempo real.';
    }
  }

  static String _shortStatus(String status) {
    switch (status) {
      case 'awaiting_payment': return 'Pagamento';
      case 'searching': return 'Buscando';
      case 'queued': return 'Próxima';
      case 'driver_arriving':
      case 'accepted': return 'A caminho';
      case 'driver_arrived': return 'No local';
      case 'in_progress': return 'Em viagem';
      case 'completed': return 'Finalizada';
      case 'cancelled': return 'Cancelada';
      case 'expired': return 'Expirada';
      default: return status;
    }
  }

  static Color _statusColor(String status) {
    switch (status) {
      case 'completed': return const Color(0xFF16A34A);
      case 'awaiting_payment': return AppTheme.primary;
      case 'cancelled':
      case 'expired': return const Color(0xFFEF4444);
      case 'queued': return const Color(0xFF7C3AED);
      case 'driver_arriving':
      case 'accepted': return const Color(0xFF4B5563);
      case 'driver_arrived': return const Color(0xFF16A34A);
      default: return const Color(0xFFF59E0B);
    }
  }

  static IconData _statusIcon(String status) {
    switch (status) {
      case 'completed': return Icons.check_rounded;
      case 'awaiting_payment': return Icons.lock_clock_rounded;
      case 'cancelled':
      case 'expired': return Icons.close_rounded;
      case 'queued': return Icons.playlist_add_check_rounded;
      case 'driver_arriving':
      case 'accepted': return Icons.local_taxi_rounded;
      case 'driver_arrived': return Icons.person_pin_circle_rounded;
      default: return Icons.radar_rounded;
    }
  }
}

class _PanelBackButton extends StatelessWidget {
  final VoidCallback onTap;
  const _PanelBackButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.softCardColor(context),
      shape: const CircleBorder(),
      child: InkWell(customBorder: const CircleBorder(), onTap: onTap, child: SizedBox(width: 44, height: 44, child: Icon(Icons.arrow_back_rounded, color: AppTheme.textColor(context)))),
    );
  }
}

class _MapRoundButton extends StatelessWidget {
  final IconData icon;
  final String? label;
  final VoidCallback onTap;
  const _MapRoundButton({
    required this.icon,
    required this.onTap,
    this.label,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withOpacity(.90),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 50,
          height: 50,
          child: label == null
              ? Icon(icon, color: Colors.white, size: 25)
              : Center(
                  child: Text(
                    label!,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

class _SurgeNote extends StatelessWidget {
  const _SurgeNote();

  @override
  Widget build(BuildContext context) {
    return const Row(children: [Icon(Icons.trending_up_rounded, color: Color(0xFF9E9E9E), size: 18), SizedBox(width: 6), Expanded(child: Text('Preços podem variar conforme demanda e disponibilidade.', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Color(0xFF9E9E9E), fontWeight: FontWeight.w300)))]);
  }
}

class _PaymentMiniTile extends StatelessWidget {
  final String paymentMethod;
  final String paymentTiming;
  final String paymentChannel;
  final VoidCallback onTap;
  final ValueChanged<_PaymentSelection> onChanged;
  const _PaymentMiniTile({
    required this.paymentMethod,
    required this.paymentTiming,
    required this.paymentChannel,
    required this.onTap,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final methodLabel = _methodLabel(paymentMethod);
    final timingLabel = paymentTiming == 'prepaid' ? 'Pré' : 'Pós';
    final channelLabel = paymentChannel == 'online' ? 'Online' : 'Físico';
    return InkWell(
      onTap: () => _showPaymentPicker(context),
      borderRadius: BorderRadius.circular(14),
      child: Container(
        height: 54,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(color: AppTheme.softCardColor(context), borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          Icon(paymentMethod == 'card' ? Icons.credit_card_rounded : paymentMethod == 'cash' ? Icons.payments_rounded : Icons.pix_rounded, color: AppTheme.textColor(context)),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              '$methodLabel\n$timingLabel · $channelLabel',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: AppTheme.textColor(context), fontWeight: FontWeight.w300, height: 1.18),
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: AppTheme.mutedColor(context)),
        ]),
      ),
    );
  }

  Future<void> _showPaymentPicker(BuildContext context) async {
    const options = <_PaymentSelection>[
      _PaymentSelection(
        method: 'pix', timing: 'prepaid', channel: 'online',
        title: 'Pix online',
        subtitle: 'Pague no app antes de buscar motorista',
      ),
      _PaymentSelection(
        method: 'card', timing: 'prepaid', channel: 'online',
        title: 'Cartão online',
        subtitle: 'Cartão, Google Pay ou Apple Pay pela Stripe',
      ),
      _PaymentSelection(
        method: 'pix', timing: 'postpaid', channel: 'physical',
        title: 'Pix com o motorista',
        subtitle: 'Pague no destino e mostre o comprovante',
      ),
      _PaymentSelection(
        method: 'card', timing: 'postpaid', channel: 'physical',
        title: 'Cartão na maquininha',
        subtitle: 'Pague no destino',
      ),
      _PaymentSelection(
        method: 'cash', timing: 'postpaid', channel: 'physical',
        title: 'Dinheiro',
        subtitle: 'Pague no destino',
      ),
    ];

    final result = await showModalBottomSheet<_PaymentSelection>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.cardColor(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetContext) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 42, height: 4,
                decoration: BoxDecoration(
                  color: AppTheme.borderColor(context),
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Text(
              'Como você quer pagar?',
              style: TextStyle(
                color: AppTheme.textColor(context),
                fontSize: 20,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              'Online é sempre pré-pago. Pagamentos ao motorista são feitos no destino.',
              style: TextStyle(
                color: AppTheme.mutedColor(context),
                fontWeight: FontWeight.w300,
              ),
            ),
            const SizedBox(height: 18),
            ...options.map((option) {
              final selected = option.method == paymentMethod &&
                  option.timing == paymentTiming &&
                  option.channel == paymentChannel;
              final icon = option.method == 'pix'
                  ? Icons.pix_rounded
                  : option.method == 'card'
                      ? Icons.credit_card_rounded
                      : Icons.payments_rounded;
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Material(
                  color: AppTheme.softCardColor(context),
                  borderRadius: BorderRadius.circular(17),
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 7,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(17),
                      side: BorderSide(
                        color: selected
                            ? AppTheme.primary
                            : AppTheme.borderColor(context),
                      ),
                    ),
                    leading: Icon(icon, color: AppTheme.primary),
                    title: Text(option.title ?? _methodLabel(option.method)),
                    subtitle: Text(option.subtitle ?? ''),
                    trailing: selected
                        ? const Icon(
                            Icons.check_circle_rounded,
                            color: Color(0xFF15803D),
                          )
                        : const Icon(Icons.chevron_right_rounded),
                    onTap: selected
                        ? null
                        : () => Navigator.of(sheetContext).pop(option),
                  ),
                ),
              );
            }),
          ],
        ),
      ),
    );
    if (result != null) onChanged(result);
  }

  static String _methodLabel(String method) =>
      method == 'card' ? 'Cartão' : method == 'cash' ? 'Dinheiro' : 'PIX';
}

class _PaymentSelection {
  final String method;
  final String timing;
  final String channel;
  final String? title;
  final String? subtitle;
  const _PaymentSelection({
    required this.method,
    required this.timing,
    required this.channel,
    this.title,
    this.subtitle,
  });
}

class _PaymentOptionChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;
  final bool expanded;
  final bool enabled;
  const _PaymentOptionChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.expanded = false,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) => Opacity(
    opacity: enabled ? 1 : .42,
    child: InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        width: expanded ? double.infinity : null,
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
        decoration: BoxDecoration(
          color: selected
              ? AppTheme.primary.withOpacity(.10)
              : AppTheme.softCardColor(context),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? AppTheme.primary : AppTheme.borderColor(context),
          ),
        ),
        child: Row(
          mainAxisSize: expanded ? MainAxisSize.max : MainAxisSize.min,
          children: [
            Icon(icon, size: 19, color: selected ? AppTheme.primary : AppTheme.textColor(context)),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: AppTheme.textColor(context),
                  fontWeight: selected ? FontWeight.w500 : FontWeight.w300,
                  fontSize: 13,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _ScheduleButton extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(width: 58, height: 54, decoration: BoxDecoration(color: AppTheme.softCardColor(context), borderRadius: BorderRadius.circular(14)), child: Icon(Icons.calendar_month_rounded, color: AppTheme.textColor(context)));
  }
}

class _RouteSummary extends StatelessWidget {
  final String pickup;
  final String destination;
  final double? price;
  final int? duration;
  const _RouteSummary({required this.pickup, required this.destination, this.price, this.duration});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(color: AppTheme.softCardColor(context), borderRadius: BorderRadius.circular(16)),
      child: Row(children: [
        Column(children: [Icon(Icons.radio_button_checked_rounded, size: 16, color: AppTheme.textColor(context)), Container(width: 2, height: 34, color: AppTheme.borderColor(context)), Icon(Icons.stop_rounded, size: 16, color: AppTheme.textColor(context))]),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(pickup, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: AppTheme.textColor(context), fontWeight: FontWeight.w500)), const SizedBox(height: 14), Text(destination, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: AppTheme.textColor(context), fontWeight: FontWeight.w500))])),
        if (price != null) Column(crossAxisAlignment: CrossAxisAlignment.end, children: [Text('R\$ ${price!.toStringAsFixed(2).replaceAll('.', ',')}', style: TextStyle(color: AppTheme.textColor(context), fontWeight: FontWeight.w600)), if (duration != null) Text('$duration min', style: TextStyle(color: AppTheme.mutedColor(context), fontWeight: FontWeight.w300))]),
      ]),
    );
  }
}

class _RidePaymentTermsCard extends StatelessWidget {
  final String method;
  final String timing;
  final String channel;
  final bool paid;
  const _RidePaymentTermsCard({
    required this.method,
    required this.timing,
    required this.channel,
    required this.paid,
  });

  @override
  Widget build(BuildContext context) {
    final methodLabel =
        method == 'card' ? 'Cartão' : method == 'cash' ? 'Dinheiro' : 'PIX';
    final timingLabel = timing == 'prepaid' ? 'Pré-pagamento' : 'Pós-pagamento';
    final channelLabel = channel == 'online' ? 'Online' : 'Com o motorista';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppTheme.softCardColor(context),
        borderRadius: BorderRadius.circular(16),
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
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$methodLabel · $timingLabel',
                  style: TextStyle(
                    color: AppTheme.textColor(context),
                    fontWeight: FontWeight.w400,
                  ),
                ),
                Text(
                  paid ? 'Pagamento confirmado' : channelLabel,
                  style: TextStyle(
                    color: AppTheme.mutedColor(context),
                    fontWeight: FontWeight.w300,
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

class _DriverSearchProgressCard extends StatelessWidget {
  const _DriverSearchProgressCard();

  @override
  Widget build(BuildContext context) {
    final ride = context.watch<RideController>();
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: AppTheme.softCardColor(context), borderRadius: BorderRadius.circular(16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Expanded(child: Text('Procurando motoristas', style: TextStyle(color: AppTheme.textColor(context), fontWeight: FontWeight.w500))), Text(ride.searchTimerLabel, style: TextStyle(color: AppTheme.textColor(context), fontWeight: FontWeight.w600))]),
        const SizedBox(height: 10),
        LinearProgressIndicator(value: ride.searchProgress, minHeight: 7, borderRadius: BorderRadius.circular(999), color: AppTheme.textColor(context), backgroundColor: AppTheme.borderColor(context)),
        const SizedBox(height: 9),
        Text('Raio atual: ${ride.searchRadiusLabel}', style: TextStyle(color: AppTheme.mutedColor(context), fontWeight: FontWeight.w300)),
      ]),
    );
  }
}

class _DriverFoundCard extends StatelessWidget {
  const _DriverFoundCard();

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<RideController>();
    final profile = controller.driverProfileData ?? const <String, dynamic>{};
    final driver = controller.driverData ?? const <String, dynamic>{};
    final vehicle = controller.vehicleData ?? const <String, dynamic>{};
    final name = profile['name']?.toString().trim().isNotEmpty == true
        ? profile['name'].toString()
        : 'Motorista confirmado';
    final rating = num.tryParse('${driver['rating'] ?? ''}')?.toDouble();
    final model = [vehicle['brand'], vehicle['model']]
        .where((value) => value != null && value.toString().trim().isNotEmpty)
        .join(' ');
    final plate = vehicle['plate']?.toString().toUpperCase() ?? '';
    final avatar = profile['avatar_url']?.toString();

    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: AppTheme.softCardColor(context),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          CircleAvatar(
            backgroundColor: AppTheme.cardColor(context),
            backgroundImage: avatar != null && avatar.isNotEmpty ? NetworkImage(avatar) : null,
            child: avatar == null || avatar.isEmpty
                ? Icon(Icons.person_rounded, color: AppTheme.textColor(context))
                : null,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  rating == null ? name : '$name  ${rating.toStringAsFixed(1)}★',
                  style: TextStyle(color: AppTheme.textColor(context), fontWeight: FontWeight.w500, fontSize: 18),
                ),
                Text(
                  [if (model.isNotEmpty) model, if (plate.isNotEmpty) plate].join(' • '),
                  style: TextStyle(color: AppTheme.mutedColor(context), fontWeight: FontWeight.w300),
                ),
              ],
            ),
          ),
          if (plate.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppTheme.borderColor(context)),
              ),
              child: Text(plate, style: TextStyle(color: AppTheme.textColor(context), fontWeight: FontWeight.w500)),
            ),
        ],
      ),
    );
  }
}

class _BoardingCodeCard extends StatelessWidget {
  final String? code;
  const _BoardingCodeCard({required this.code});

  @override
  Widget build(BuildContext context) {
    final value = (code == null || code!.isEmpty) ? '••••' : code!;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Código de embarque', style: TextStyle(color: Colors.black54, fontWeight: FontWeight.w400)),
          const SizedBox(height: 6),
          Text(
            value,
            style: const TextStyle(
              color: Colors.black,
              fontSize: 32,
              letterSpacing: 10,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Informe este código ao motorista somente quando estiver dentro do veículo.',
            style: TextStyle(color: Colors.black54, fontWeight: FontWeight.w300),
          ),
        ],
      ),
    );
  }
}


class _InlineError extends StatelessWidget {
  final String message;
  const _InlineError({required this.message});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: const Color(0xFFEF4444).withOpacity(.12), borderRadius: BorderRadius.circular(14), border: Border.all(color: const Color(0xFFEF4444).withOpacity(.24))),
      child: Row(children: [const Icon(Icons.error_outline_rounded, color: Color(0xFFEF4444), size: 19), const SizedBox(width: 9), Expanded(child: Text(message, style: const TextStyle(color: Color(0xFFEF4444), fontWeight: FontWeight.w300)))]),
    );
  }
}
