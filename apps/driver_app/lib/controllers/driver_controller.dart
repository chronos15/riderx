import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:uber_driver_app/core/maps/app_lat_lng.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/map_point_model.dart';
import '../models/ride_model.dart';
import '../services/driver_service.dart';
import '../services/location_service.dart';
import '../services/notification_service.dart';
import '../services/ride_service.dart';
import '../services/supabase_service.dart';
import '../utils/live_route_tracker.dart';
import '../widgets/map_models.dart';

enum _NativeLocationPipelineState {
  inactive,
  nativeActive,
  nativeSuspectedStall,
  fallbackStarting,
  fallbackActive,
  nativeRecovering,
}

class _LocationUploadSample {
  final double latitude;
  final double longitude;
  final double bearing;
  final double speedMps;
  final double accuracyMeters;
  final DateTime recordedAt;
  final String source;

  const _LocationUploadSample({
    required this.latitude,
    required this.longitude,
    required this.bearing,
    required this.speedMps,
    required this.accuracyMeters,
    required this.recordedAt,
    required this.source,
  });

  LatLng get position => LatLng(latitude, longitude);
}

class DriverController extends ChangeNotifier {
  final RideService _rideService = RideService();
  final DriverService _driverService = DriverService();
  final LocationService _locationService = LocationService();
  RealtimeChannel? _offersChannel;
  RealtimeChannel? _activeRideChannel;
  RealtimeChannel? _operationConfigChannel;
  StreamSubscription<Position>? _positionSubscription;
  StreamSubscription<CompassEvent>? _compassSubscription;
  DateTime? _lastCompassNotificationAt;
  Timer? _locationUploadTimer;
  Timer? _locationUiNotificationTimer;
  DateTime? _lastLocationUiNotificationAt;
  bool _locationUploadInFlight = false;
  _LocationUploadSample? _queuedLocation;
  Position? _lastAcceptedPosition;
  LatLng? _vehicleBearingAnchor;
  DateTime? _lastMovementBearingAt;
  _LocationUploadSample? _lastUploadedLocation;
  DateTime? _lastAcceptedPositionAt;
  Timer? _offersTimer;
  Timer? _activeRideSyncTimer;
  Timer? _offerExpiryTimer;
  String? _offerPresentationInFlightId;
  String? _presentedOfferId;
  String? _offerPresentationConfirmedId;
  DateTime? _offerPresentedAt;
  DateTime? _offerExpiresAt;
  int _activeOfferCountdownDurationSeconds = 0;
  Timer? _activeRouteDebounce;
  int _activeRouteGeneration = 0;
  int _incomingOfferRouteGeneration = 0;
  bool _routeRefreshPending = false;
  bool _routeRefreshPendingForce = false;
  bool? _locationLoopNavigationMode;
  String? _subscribedRideId;
  DateTime? _lastRouteRefreshAt;
  int _offRouteSamples = 0;
  DateTime? _offRouteCandidateStartedAt;
  LatLng? _offRouteCandidateStart;
  LatLng? _lastRouteSamplePosition;
  DateTime? _lastRouteSampleAt;
  double _offRouteTravelMeters = 0;
  double _routeSecondsPerMeter = 0;
  List<LatLng> _activeRouteGeometry = const [];
  List<double> _activeRouteCumulativeMeters = const [];
  int _activeRouteSegmentIndex = 0;
  double _activeRouteProgressMeters = 0;
  double _lastCommittedRouteProgressMeters = 0;
  DateTime? _lastRouteGeometryCommitAt;
  double? activeRouteBearing;
  bool _activeRouteIsTrusted = false;
  String? _visibleOfferId;
  String? _pendingAutomaticNavigationRideId;
  bool _nativeGuidanceActive = false;
  bool _nativeTelemetryFallbackActive = false;
  _NativeLocationPipelineState _nativeLocationPipelineState =
      _NativeLocationPipelineState.inactive;
  Timer? _nativeTelemetryWatchdog;
  DateTime? _lastNativeTelemetryAt;
  DateTime? _lastNativeTelemetryRecordedAt;
  _LocationUploadSample? _latestNativeLocation;
  int _nativeTelemetryEvents = 0;
  int _nativeTelemetryDiscarded = 0;
  int _nativeFallbackActivations = 0;
  int _locationUploadsSent = 0;
  int _locationUploadsDiscarded = 0;
  Timer? _debugNavigationMetricsTimer;
  int _locationUiNotifications = 0;
  int _navigationMapBuilds = 0;

  bool online = false;
  bool loading = false;
  bool onlineLoading = false;
  bool locationLoading = false;
  bool initialized = false;
  String approvalStatus = 'pending';
  String? error;
  String? matchingMessage;
  Map<String, dynamic>? incomingOffer;
  List<Map<String, dynamic>> availableOffers = <Map<String, dynamic>>[];
  RideModel? activeRide;
  RideModel? queuedRide;
  Map<String, dynamic>? activeClientData;
  Map<String, dynamic>? activeVehicleData;
  Map<String, dynamic>? queuedClientData;
  Map<String, dynamic>? queuedVehicleData;
  MapPoint? currentPosition;
  LatLng? navigationDisplayPosition;
  DateTime? lastLocationSentAt;
  DateTime? lastOfferCheckAt;
  int pendingOffersCount = 0;
  int createdOffersCount = 0;
  bool devFallbackUsed = false;
  Map<String, dynamic> operationConfig = const {};
  List<LatLng> activeRoutePoints = const [];
  List<LatLng> incomingOfferRoutePoints = const [];
  bool incomingOfferRouteLoading = false;
  String? incomingOfferRouteError;
  List<NavigationStepModel> activeNavigationSteps = const [];
  List<RouteOptionModel> activeRouteOptions = const [];
  int activeRouteOptionIndex = 0;
  List<double?> _activeRouteSpeedLimitsKph = const [];
  int activeNavigationStepIndex = 0;
  LatLng? _navigationStepCommitOrigin;
  int? _pendingNavigationStepIndex;
  double vehicleBearing = 0;
  double? deviceHeading;
  double? currentAccuracyMeters;
  double? currentSpeedMps;
  bool activeRouteLoading = false;
  double? activeRouteDistanceKm;
  int? activeRouteDurationMin;
  double nativeRouteProgress = 0;
  bool nativeOffRoute = false;
  bool nativeRouteProgressStale = false;
  int nativeRouteGeometryIndex = 0;
  int nativeCurrentStepIndex = 0;
  double? nativeDistanceToNextManeuverMeters;
  String nativeRouteProgressState = 'initialized';
  bool nativeArrived = false;
  String currentLocationSource = 'geolocator';
  int get offerVisibleSeconds => _configInt('offer_timeout_seconds', fallback: 15);
  int get locationUpdateSeconds => _configInt('location_update_seconds', fallback: 3);
  bool get allowTestMode {
    final value = operationConfig['allow_test_mode'];
    return value == true || value?.toString().toLowerCase() == 'true';
  }


  String? get pendingAutomaticNavigationRideId =>
      _pendingAutomaticNavigationRideId;

  bool consumePendingAutomaticNavigation(String rideId) {
    if (_pendingAutomaticNavigationRideId != rideId) return false;
    _pendingAutomaticNavigationRideId = null;
    return true;
  }


  bool get nativeGuidanceActive => _nativeGuidanceActive;

  void setNativeGuidanceActive(bool active) {
    if (_nativeGuidanceActive == active) {
      if (active) _armNativeTelemetryWatchdog();
      return;
    }

    _nativeGuidanceActive = active;
    if (active) {
      _resetOffRouteCandidate(resetLastPosition: true);
      _nativeTelemetryFallbackActive = false;
      _nativeLocationPipelineState = _NativeLocationPipelineState.nativeActive;
      _queuedLocation = _queuedLocation?.source == 'mapbox_enhanced'
          ? _queuedLocation
          : null;
      _cancelGeolocatorPipeline();
      _armNativeTelemetryWatchdog();
      _startDebugNavigationMetrics();
    } else {
      _nativeTelemetryWatchdog?.cancel();
      _nativeTelemetryWatchdog = null;
      _nativeTelemetryFallbackActive = false;
      _nativeLocationPipelineState = _NativeLocationPipelineState.inactive;
      nativeOffRoute = false;
      nativeRouteProgressStale = false;
      _stopDebugNavigationMetrics();
      if (online) _startLocationLoop();
    }
  }

  void applyNativeNavigationTelemetry(NativeNavigationTelemetry telemetry) {
    if (!_nativeGuidanceActive || !telemetry.isEnhancedLocation) {
      _nativeTelemetryDiscarded++;
      return;
    }

    final recordedAt = telemetry.recordedAt;
    final previousRecordedAt = _lastNativeTelemetryRecordedAt;
    if (previousRecordedAt != null && !recordedAt.isAfter(previousRecordedAt)) {
      _nativeTelemetryDiscarded++;
      return;
    }

    final now = DateTime.now();
    final age = now.difference(recordedAt).abs();
    if (age > const Duration(seconds: 8)) {
      _nativeTelemetryDiscarded++;
      return;
    }

    _lastNativeTelemetryAt = now;
    _lastNativeTelemetryRecordedAt = recordedAt;
    _nativeTelemetryEvents++;

    if (_nativeTelemetryFallbackActive ||
        _nativeLocationPipelineState ==
            _NativeLocationPipelineState.nativeSuspectedStall) {
      _nativeLocationPipelineState =
          _NativeLocationPipelineState.nativeRecovering;
      _nativeTelemetryFallbackActive = false;
      _cancelGeolocatorPipeline();
    }
    _nativeLocationPipelineState = _NativeLocationPipelineState.nativeActive;
    _armNativeTelemetryWatchdog();

    final normalizedBearing =
        ((telemetry.bearing % 360) + 360) % 360;
    final speed = telemetry.speedMps.isFinite
        ? math.max(0.0, telemetry.speedMps).toDouble()
        : 0.0;
    final accuracy = telemetry.accuracyMeters.isFinite
        ? math.max(0.0, telemetry.accuracyMeters).toDouble()
        : 999.0;

    currentPosition = MapPoint(
      label: 'Localização do motorista',
      address: currentPosition?.address ?? 'Localização do motorista',
      lat: telemetry.latitude,
      lng: telemetry.longitude,
    );
    navigationDisplayPosition = telemetry.position;
    vehicleBearing = normalizedBearing;
    currentSpeedMps = speed;
    currentAccuracyMeters = accuracy;
    nativeOffRoute = telemetry.offRoute;
    nativeRouteProgress =
        telemetry.routeProgress.clamp(0.0, 1.0).toDouble();
    nativeRouteProgressStale = telemetry.routeProgressStale;
    nativeRouteGeometryIndex = telemetry.routeGeometryIndex;
    nativeCurrentStepIndex = telemetry.currentStepIndex;
    nativeDistanceToNextManeuverMeters =
        telemetry.distanceToNextManeuverMeters.isFinite
            ? math.max(0.0, telemetry.distanceToNextManeuverMeters).toDouble()
            : null;
    nativeRouteProgressState = telemetry.routeProgressState;
    nativeArrived = telemetry.arrived;
    if (activeNavigationSteps.isNotEmpty) {
      activeNavigationStepIndex = telemetry.currentStepIndex
          .clamp(0, activeNavigationSteps.length - 1)
          .toInt();
    }
    currentLocationSource = 'mapbox_enhanced';

    if (telemetry.remainingDistanceMeters.isFinite &&
        telemetry.remainingDistanceMeters >= 0) {
      activeRouteDistanceKm = telemetry.remainingDistanceMeters / 1000;
    }
    if (telemetry.remainingDurationSeconds.isFinite &&
        telemetry.remainingDurationSeconds >= 0) {
      activeRouteDurationMin = telemetry.remainingDurationSeconds <= 0
          ? 0
          : math.max(
              1,
              (telemetry.remainingDurationSeconds / 60).ceil(),
            ).toInt();
    }

    final sample = _LocationUploadSample(
      latitude: telemetry.latitude,
      longitude: telemetry.longitude,
      bearing: normalizedBearing,
      speedMps: speed,
      accuracyMeters: accuracy,
      recordedAt: recordedAt,
      source: 'mapbox_enhanced',
    );
    _latestNativeLocation = sample;
    if (accuracy <= 100) {
      _queueLocationForUpload(sample);
      _scheduleLocationUpload();
    }

    _notifyLocationUiThrottled();
  }

  void _armNativeTelemetryWatchdog() {
    _nativeTelemetryWatchdog?.cancel();
    if (!_nativeGuidanceActive) return;

    _nativeTelemetryWatchdog = Timer(const Duration(seconds: 8), () {
      if (!_nativeGuidanceActive) return;
      final last = _lastNativeTelemetryAt;
      final staleFor = last == null
          ? const Duration(days: 1)
          : DateTime.now().difference(last);
      if (staleFor < const Duration(seconds: 8)) {
        _nativeLocationPipelineState =
            _NativeLocationPipelineState.nativeActive;
        _armNativeTelemetryWatchdog();
        return;
      }

      if (_nativeLocationPipelineState ==
          _NativeLocationPipelineState.nativeActive) {
        _nativeLocationPipelineState =
            _NativeLocationPipelineState.nativeSuspectedStall;
        _nativeTelemetryWatchdog = Timer(const Duration(seconds: 3), () {
          if (!_nativeGuidanceActive) return;
          final confirmationLast = _lastNativeTelemetryAt;
          final confirmationStaleFor = confirmationLast == null
              ? const Duration(days: 1)
              : DateTime.now().difference(confirmationLast);
          if (confirmationStaleFor < const Duration(seconds: 11)) {
            _nativeLocationPipelineState =
                _NativeLocationPipelineState.nativeActive;
            _armNativeTelemetryWatchdog();
            return;
          }

          _nativeLocationPipelineState =
              _NativeLocationPipelineState.fallbackStarting;
          _nativeTelemetryFallbackActive = true;
          _nativeFallbackActivations++;
          _startLocationLoop();
          _nativeLocationPipelineState =
              _NativeLocationPipelineState.fallbackActive;
        });
        return;
      }

      if (_nativeTelemetryFallbackActive) {
        _nativeLocationPipelineState =
            _NativeLocationPipelineState.fallbackActive;
      }
    });
  }

  void _cancelGeolocatorPipeline() {
    final subscription = _positionSubscription;
    _positionSubscription = null;
    _locationLoopNavigationMode = null;
    if (subscription != null) {
      unawaited(subscription.cancel());
    }
  }

  void applyNativeNavigationRoute({
    required String routeId,
    required List<LatLng> points,
    required double distanceKm,
    required int durationMin,
    required bool rerouted,
    List<NavigationStepModel> navigationSteps = const [],
  }) {
    if (activeRide == null || points.length < 2) return;

    _activeRouteDebounce?.cancel();
    _activeRouteDebounce = null;
    _routeRefreshPending = false;
    _routeRefreshPendingForce = false;
    activeRouteLoading = false;
    _activeRouteGeometry = List<LatLng>.unmodifiable(points);
    _activeRouteCumulativeMeters =
        LiveRouteTracker.cumulativeDistances(_activeRouteGeometry);
    _activeRouteIsTrusted = true;
    activeRoutePoints = _activeRouteGeometry;
    activeRouteDistanceKm = distanceKm > 0 ? distanceKm : activeRouteDistanceKm;
    activeRouteDurationMin = durationMin > 0 ? durationMin : activeRouteDurationMin;
    if ((activeRouteDistanceKm ?? 0) > 0 && (activeRouteDurationMin ?? 0) > 0) {
      _routeSecondsPerMeter =
          (activeRouteDurationMin! * 60) / (activeRouteDistanceKm! * 1000);
    }

    final latest = currentPosition?.toLatLng();
    if (latest != null) {
      final snapshot = LiveRouteTracker.advance(
        position: latest,
        route: _activeRouteGeometry,
        startSegmentIndex: 0,
        backwardSegmentAllowance: 0,
        maxForwardSearchMeters: 1200,
        snapThresholdMeters: math.max(28.0, math.min(80.0, (currentAccuracyMeters ?? 20) * 2.0)).toDouble(),
        movementBearing: currentSpeedMps != null && currentSpeedMps! >= .8
            ? vehicleBearing
            : null,
        maxProgressAdvanceMeters: 1200,
        cumulativeMeters: _activeRouteCumulativeMeters,
      );
      _activeRouteSegmentIndex = snapshot?.segmentIndex ?? 0;
      _activeRouteProgressMeters = snapshot?.progressMeters ?? 0;
      _lastCommittedRouteProgressMeters = _activeRouteProgressMeters;
      navigationDisplayPosition = snapshot?.projectedPosition ?? latest;
    } else {
      _activeRouteSegmentIndex = 0;
      _activeRouteProgressMeters = 0;
      _lastCommittedRouteProgressMeters = 0;
    }
    if (navigationSteps.isNotEmpty) {
      activeNavigationSteps =
          List<NavigationStepModel>.unmodifiable(navigationSteps);
      activeNavigationStepIndex = nativeCurrentStepIndex
          .clamp(0, activeNavigationSteps.length - 1)
          .toInt();
      _pendingNavigationStepIndex = null;
      _navigationStepCommitOrigin = null;
    }
    _lastRouteGeometryCommitAt = DateTime.now();
    _lastRouteRefreshAt = DateTime.now();
    _resetOffRouteCandidate(resetLastPosition: true);
    notifyListeners();
  }

  bool get approved => approvalStatus == 'approved';
  bool get canReceiveNextRide => queuedRide == null;
  bool get hasQueuedRide => queuedRide != null;

  LatLng? get incomingOfferPickup {
    final request = incomingOffer?['ride_requests'];
    if (request is! Map) return null;
    final lat = num.tryParse('${request['pickup_lat'] ?? ''}')?.toDouble();
    final lng = num.tryParse('${request['pickup_lng'] ?? ''}')?.toDouble();
    return lat == null || lng == null ? null : LatLng(lat, lng);
  }

  LatLng? get incomingOfferDestination {
    final request = incomingOffer?['ride_requests'];
    if (request is! Map) return null;
    final lat = num.tryParse('${request['destination_lat'] ?? ''}')?.toDouble();
    final lng = num.tryParse('${request['destination_lng'] ?? ''}')?.toDouble();
    return lat == null || lng == null ? null : LatLng(lat, lng);
  }

  int get currentOfferVisibleSeconds {
    final offer = incomingOffer;
    final value = int.tryParse(
      '${offer?['visible_duration_seconds'] ?? offer?['visible_seconds'] ?? offerVisibleSeconds}',
    );
    return (value ?? offerVisibleSeconds).clamp(5, 120).toInt();
  }

  bool get offerCountdownStarted =>
      incomingOffer != null &&
      _presentedOfferId == incomingOffer?['id']?.toString() &&
      _offerExpiresAt != null;

  bool get offerCanBeAccepted =>
      offerCountdownStarted && offerCountdownSeconds > 0 && canReceiveNextRide;

  int get offerCountdownDurationSeconds =>
      _activeOfferCountdownDurationSeconds > 0
          ? _activeOfferCountdownDurationSeconds
          : currentOfferVisibleSeconds;

  int get offerCountdownSeconds {
    final expiresAt = _offerExpiresAt;
    if (!offerCountdownStarted || expiresAt == null) {
      return currentOfferVisibleSeconds;
    }
    final milliseconds = expiresAt.difference(DateTime.now()).inMilliseconds;
    if (milliseconds <= 0) return 0;
    return (milliseconds / 1000).ceil();
  }

  double get offerProgress {
    if (!offerCountdownStarted) return 1;
    final expiresAt = _offerExpiresAt;
    final total = offerCountdownDurationSeconds * 1000;
    if (expiresAt == null || total <= 0) return 0;
    final remaining = expiresAt.difference(DateTime.now()).inMilliseconds;
    return (remaining / total).clamp(0.0, 1.0).toDouble();
  }

  List<LatLng> get activeRoutePreview => activeRoutePoints;

  // Uma linha provisória/reta nunca deve ser apresentada como rota viária.
  bool get hasReliableActiveRoute =>
      _activeRouteIsTrusted && activeRoutePoints.length >= 2;

  LatLng? get vehicleMapPosition =>
      activeRide == null ? currentPosition?.toLatLng() :
      (navigationDisplayPosition ?? currentPosition?.toLatLng());

  // A navegação e o Realtime usam o sentido real do deslocamento.
  // O magnetômetro do aparelho não deve girar o mapa de lado quando o
  // celular está inclinado ou desalinhado no suporte.
  double get navigationBearing => vehicleBearing;

  // A câmera usa o rumo da via obtido pelo map matching. O heading físico do
  // veículo continua sendo usado no ícone e no backend.
  double get navigationCameraBearing => activeRouteBearing ?? vehicleBearing;

  // Fora de uma corrida, prioriza o rumo obtido pelo deslocamento real por
  // alguns segundos. Só volta para a bússola quando o veículo está realmente
  // parado. Isso evita que velocidade GPS subestimada deixe o ícone preso em
  // uma direção fixa enquanto o carro continua andando.
  double get mapVehicleBearing {
    if (activeRide != null) return vehicleBearing;
    final lastMovement = _lastMovementBearingAt;
    final recentlyMoved = lastMovement != null &&
        DateTime.now().difference(lastMovement) <=
            const Duration(milliseconds: 2800);
    return recentlyMoved
        ? vehicleBearing
        : (deviceHeading ?? vehicleBearing);
  }

  NavigationStepModel? get currentNavigationStep {
    if (activeNavigationSteps.isEmpty) return null;
    final index = activeNavigationStepIndex.clamp(
      0,
      activeNavigationSteps.length - 1,
    ).toInt();
    return activeNavigationSteps[index];
  }

  NavigationStepModel? get nextNavigationStep {
    final index = activeNavigationStepIndex + 1;
    if (index < 0 || index >= activeNavigationSteps.length) return null;
    return activeNavigationSteps[index];
  }

  NavigationStepModel? get guidanceNavigationStep =>
      nextNavigationStep ?? currentNavigationStep;

  NavigationStepModel? get followingNavigationStep {
    final index = activeNavigationStepIndex + 2;
    if (index < 0 || index >= activeNavigationSteps.length) return null;
    return activeNavigationSteps[index];
  }

  String? get activeRouteOptionId {
    if (activeRouteOptions.isEmpty ||
        activeRouteOptionIndex < 0 ||
        activeRouteOptionIndex >= activeRouteOptions.length) {
      return null;
    }
    return activeRouteOptions[activeRouteOptionIndex].id;
  }

  double? get currentSpeedLimitKph {
    if (_activeRouteSpeedLimitsKph.isEmpty) return null;
    final index = _activeRouteSegmentIndex.clamp(
      0,
      _activeRouteSpeedLimitsKph.length - 1,
    ).toInt();
    return _activeRouteSpeedLimitsKph[index];
  }

  double? get distanceToNextManeuverMeters {
    if (_nativeGuidanceActive && nativeDistanceToNextManeuverMeters != null) {
      return nativeDistanceToNextManeuverMeters;
    }
    final position = vehicleMapPosition;
    final step = guidanceNavigationStep;
    if (position == null || step == null) return null;
    return _distanceMeters(position, step.location.toLatLng());
  }

  bool get isHeadingToPickup =>
      ['accepted', 'driver_arriving', 'driver_arrived'].contains(activeRide?.status);

  bool get hasArrivedAtPickup => activeRide?.status == 'driver_arrived';

  bool get isRideInProgress => activeRide?.status == 'in_progress';

  double? get distanceToDestinationMeters {
    final ride = activeRide;
    final position = currentPosition;
    if (ride == null ||
        position == null ||
        ride.destinationLat == null ||
        ride.destinationLng == null) {
      return null;
    }
    return _distanceMeters(
      position.toLatLng(),
      LatLng(ride.destinationLat!, ride.destinationLng!),
    );
  }

  String get availabilityLabel {
    if (!approved) return 'Aguardando aprovação';
    return online ? 'Online e recebendo chamadas' : 'Offline';
  }

  Future<void> loadOperationConfig({bool silent = false}) async {
    try {
      final config = await _rideService.operationConfig(
        lat: currentPosition?.lat,
        lng: currentPosition?.lng,
      );
      _applyOperationConfig(config);
      if (!silent) notifyListeners();
    } catch (e) {
      if (!silent) {
        error = e.toString().replaceAll('Exception:', '').trim();
        notifyListeners();
      }
    }
  }

  void _applyOperationConfig(Map<String, dynamic> config) {
    if (config.isEmpty) return;
    final previousGpsSeconds = locationUpdateSeconds;
    operationConfig = Map<String, dynamic>.unmodifiable(config);
    if (online && previousGpsSeconds != locationUpdateSeconds) {
      _startLocationLoop();
    }
    // O tempo de uma chamada já exibida é um snapshot. Mudanças no painel
    // administrativo valem para a próxima oferta e nunca reiniciam o contador.
  }

  int _configInt(String key, {required int fallback}) =>
      int.tryParse('${operationConfig[key] ?? ''}') ?? fallback;

  void _subscribeOperationConfig() {
    _operationConfigChannel ??= _rideService.subscribeOperationConfig(
      onChange: () => loadOperationConfig(silent: true),
    );
  }

  Future<void> loadDriverState({bool silent = false}) async {
    if (!silent) {
      loading = true;
      error = null;
      notifyListeners();
    }

    try {
      await loadOperationConfig(silent: true);
      _subscribeOperationConfig();
      final driver = await _driverService.ensureCurrentDriver()
          .timeout(const Duration(seconds: 15));
      approvalStatus = driver['approval_status']?.toString() ?? 'pending';
      online = driver['is_online'] == true;
      final storedLat = num.tryParse('${driver['current_lat'] ?? ''}')?.toDouble();
      final storedLng = num.tryParse('${driver['current_lng'] ?? ''}')?.toDouble();
      final lastLocationAt = DateTime.tryParse('${driver['last_location_at'] ?? ''}');
      final locationIsRecent = lastLocationAt != null &&
          DateTime.now().difference(lastLocationAt.toLocal()).abs() <=
              const Duration(minutes: 5);
      if (storedLat != null &&
          storedLng != null &&
          locationIsRecent &&
          !_isLegacyFallbackCoordinate(storedLat, storedLng)) {
        currentPosition = MapPoint(
          label: 'Última localização',
          address: 'Última posição enviada há poucos minutos',
          lat: storedLat,
          lng: storedLng,
        );
      } else {
        currentPosition = null;
      }
      initialized = true;

      await loadActiveRide(silent: true);

      if (approved && online) {
        _startLocationLoop();
        _subscribeOffers();
        _startOffersLoop();
        if (canReceiveNextRide) {
          await loadPendingOffers(silent: true);
        }
        if (activeRide != null) {
          await refreshAndSendLocation(refreshOffersAfter: false);
        }
      }
    } catch (e) {
      error = e.toString().replaceAll('Exception:', '').trim();
    } finally {
      if (!silent) loading = false;
      notifyListeners();
    }
  }

  Future<void> loadActiveRide({bool silent = false}) async {
    try {
      final previousRide = activeRide;
      final response = await _rideService.driverActiveRide();
      final ride = response['ride'];
      final client = response['client'];
      final vehicle = response['vehicle'];
      final queued = response['queued_ride'];
      final queuedClient = response['queued_client'];
      final queuedVehicle = response['queued_vehicle'];
      queuedRide = queued is Map && queued.isNotEmpty
          ? RideModel.fromMap(Map<String, dynamic>.from(queued))
          : null;
      queuedClientData = queuedClient is Map
          ? Map<String, dynamic>.from(queuedClient)
          : null;
      queuedVehicleData = queuedVehicle is Map
          ? Map<String, dynamic>.from(queuedVehicle)
          : null;
      if (queuedRide != null) {
        incomingOffer = null;
        availableOffers = <Map<String, dynamic>>[];
        pendingOffersCount = 0;
        _visibleOfferId = null;
        _stopOfferVisibilityCountdown(reset: true);
        _resetIncomingOfferRoute();
      }
      if (ride is Map && ride.isNotEmpty) {
        final restoredRide = RideModel.fromMap(Map<String, dynamic>.from(ride));
        final rideChanged = previousRide?.id != restoredRide.id;
        final statusChanged = previousRide?.status != restoredRide.status;
        activeRide = restoredRide;
        activeClientData =
            client is Map ? Map<String, dynamic>.from(client) : null;
        activeVehicleData =
            vehicle is Map ? Map<String, dynamic>.from(vehicle) : null;
        _subscribeActiveRide(restoredRide.id);
        _startActiveRideSyncLoop();

        // Ao reabrir o app durante uma corrida, activeRide começa nulo. Sem
        // reagendar a navegação automática, a UI permanecia no mapa Flutter
        // legado e nenhuma personalização da Activity Mapbox era executada.
        final shouldResumeNativeNavigation = previousRide == null &&
            ['accepted', 'driver_arriving', 'in_progress']
                .contains(restoredRide.status);
        if (shouldResumeNativeNavigation) {
          _pendingAutomaticNavigationRideId = restoredRide.id;
        }

        // O polling de recuperação não pode recalcular a rota nem reiniciar o
        // GPS a cada 12 segundos. Recalcula somente ao restaurar outra corrida,
        // trocar de etapa ou quando ainda não existe geometria válida.
        if (rideChanged || statusChanged || _activeRouteGeometry.length < 2) {
          _scheduleActiveRouteRefresh(force: true);
        }
        if (online) _startLocationLoop();
      } else if (activeRide != null &&
          !['completed', 'cancelled'].contains(activeRide!.status)) {
        activeRide = null;
        activeClientData = null;
        activeVehicleData = null;
        _resetActiveNavigationState();
        _stopActiveRideSyncLoop();
        await _activeRideChannel?.unsubscribe();
        _activeRideChannel = null;
        _subscribedRideId = null;
        if (online) _startLocationLoop();
        if (online) {
          _subscribeOffers();
          _startOffersLoop();
          if (canReceiveNextRide) {
            await loadPendingOffers(silent: true);
          }
        }
      }
    } catch (_) {
      if (!silent) {
        error = 'Não foi possível restaurar a corrida ativa do motorista.';
      }
    }
  }

  Future<void> approveForTestMode() async {
    loading = true;
    error = null;
    notifyListeners();

    try {
      final response = await _driverService.approveForTestMode();
      final driver = Map<String, dynamic>.from((response['driver'] as Map?) ?? {});
      approvalStatus = driver['approval_status']?.toString() ?? 'approved';
      online = driver['is_online'] == true;
      initialized = true;
      matchingMessage = 'Motorista teste aprovado. Agora ligue o modo online.';
    } catch (e) {
      final message = e.toString().replaceAll('Exception:', '').trim();
      error = message.contains('modo de motorista teste')
          ? message
          : 'Não foi possível ativar o motorista teste. Detalhe: $message';
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<void> setOnline(bool value) async {
    if (onlineLoading) return;
    onlineLoading = true;
    error = null;
    matchingMessage = value ? 'Preparando sua conexão…' : 'Ficando offline…';
    notifyListeners();

    try {
      await _performOnlineChange(value).timeout(const Duration(seconds: 25));
    } on TimeoutException {
      error = 'A operação demorou mais que o esperado. Verifique a permissão de localização e tente novamente.';
      await _syncOnlineStateAfterFailure();
    } catch (e) {
      error = e.toString().replaceAll('Exception:', '').trim();
      await _syncOnlineStateAfterFailure();
    } finally {
      onlineLoading = false;
      notifyListeners();
    }
  }

  Future<void> _performOnlineChange(bool value) async {
    if (value && !approved) {
      throw Exception(
        'Seu cadastro ainda não foi aprovado. Envie veículo e documentos para análise.',
      );
    }

    if (value) {
      // Barreira obrigatória: nenhuma fonte em cache ou telemetria nativa pode
      // colocar o motorista online quando o serviço de localização do aparelho
      // está desligado ou sem permissão. Isso também evita restaurar a navegação
      // ativa com o Navigation SDK sem uma fonte real de GPS.
      await _locationService
          .ensureLocationAccess()
          .timeout(const Duration(seconds: 10));
      matchingMessage = 'Obtendo localização…';
      notifyListeners();
      await refreshAndSendLocation(refreshOffersAfter: false)
          .timeout(const Duration(seconds: 14));
    }

    matchingMessage = value ? 'Ativando recebimento de chamadas…' : 'Encerrando chamadas…';
    notifyListeners();

    try {
      await SupabaseService.client
          .rpc('set_driver_online_v2', params: {'p_status': value})
          .timeout(const Duration(seconds: 10));
    } on PostgrestException catch (e) {
      final message = e.message.toLowerCase();
      if (!message.contains('set_driver_online_v2') &&
          !message.contains('function') &&
          e.code != 'PGRST202') {
        rethrow;
      }
      await SupabaseService.client
          .rpc('set_driver_online', params: {'p_status': value})
          .timeout(const Duration(seconds: 10));
    }

    online = value;
    if (online) {
      _subscribeOffers();
      _startLocationLoop();
      _startOffersLoop();
      await loadActiveRide(silent: true).timeout(const Duration(seconds: 10));
      if (canReceiveNextRide) {
        await loadPendingOffers(silent: true).timeout(const Duration(seconds: 12));
      }
      if (activeRide != null) {
        _subscribeActiveRide(activeRide!.id);
        _startActiveRideSyncLoop();
      }
      matchingMessage = activeRide == null
          ? 'Online. Procurando chamadas próximas.'
          : 'Online. Corrida ativa restaurada.';
    } else {
      _stopLocationLoop();
      _stopOffersLoop();
      await _offersChannel?.unsubscribe();
      _offersChannel = null;
      incomingOffer = null;
      availableOffers = <Map<String, dynamic>>[];
      _visibleOfferId = null;
      _stopOfferVisibilityCountdown(reset: true);
      _resetIncomingOfferRoute();
      _activeRouteDebounce?.cancel();
      pendingOffersCount = 0;
      matchingMessage = 'Motorista offline.';
    }
  }

  Future<void> _syncOnlineStateAfterFailure() async {
    try {
      final driver = await _driverService.currentDriver()
          .timeout(const Duration(seconds: 6));
      if (driver != null) {
        online = driver['is_online'] == true;
        approvalStatus = driver['approval_status']?.toString() ?? approvalStatus;
      }
    } catch (_) {
      // Mantém o último estado local quando a sincronização também falhar.
    }
  }

  Future<void> refreshCurrentLocation() async {
    if (locationLoading) return;
    locationLoading = true;
    error = null;
    notifyListeners();
    try {
      await refreshAndSendLocation(refreshOffersAfter: false)
          .timeout(const Duration(seconds: 15));
    } on TimeoutException {
      error = 'Não foi possível obter a localização a tempo.';
    } catch (e) {
      error = e.toString().replaceAll('Exception:', '').trim();
    } finally {
      locationLoading = false;
      notifyListeners();
    }
  }

  Future<void> refreshAndSendLocation({bool refreshOffersAfter = true}) async {
    if (_nativeGuidanceActive) {
      final nativeLocation = _latestNativeLocation;
      if (nativeLocation != null) {
        _queueLocationForUpload(nativeLocation);
      } else if (_nativeTelemetryFallbackActive) {
        final position = await _locationService.currentRawPosition();
        await _handlePosition(position, scheduleUpload: false);
      } else {
        _armNativeTelemetryWatchdog();
      }
    } else {
      final position = await _locationService.currentRawPosition();
      await _handlePosition(position, scheduleUpload: false);
    }
    final response = await _uploadQueuedLocation(force: true);

    final matching = response?['matching'];
    if (matching is Map) {
      _applyMatchingResult(Map<String, dynamic>.from(matching));
    }

    notifyListeners();

    if (refreshOffersAfter && online && incomingOffer == null && canReceiveNextRide) {
      await loadPendingOffers(silent: true);
    }
  }

  Future<void> _handlePosition(
    Position position, {
    bool scheduleUpload = true,
  }) async {
    if (_nativeGuidanceActive && !_nativeTelemetryFallbackActive) return;

    final recordedAt = position.timestamp.toLocal();
    if (_lastAcceptedPositionAt != null &&
        recordedAt.isBefore(_lastAcceptedPositionAt!)) {
      return;
    }

    final accuracy = position.accuracy.isFinite ? position.accuracy : 999.0;
    if (accuracy > (activeRide == null ? 100 : 65) &&
        _lastAcceptedPosition != null) {
      return;
    }

    final previous = _lastAcceptedPosition;
    var movementDistance = 0.0;
    var elapsedMilliseconds = 0;
    if (previous != null) {
      elapsedMilliseconds =
          recordedAt.difference(previous.timestamp.toLocal()).inMilliseconds;
      movementDistance = LiveRouteTracker.distanceMeters(
        LatLng(previous.latitude, previous.longitude),
        LatLng(position.latitude, position.longitude),
      );
      if (elapsedMilliseconds > 0) {
        final impliedSpeed =
            movementDistance / (elapsedMilliseconds / 1000);
        if (impliedSpeed > 70 && accuracy > 15) return;
      }
    }

    final point = _locationService.pointFromPosition(
      position,
      previousAddress: currentPosition?.address,
    );
    final currentLatLng = LatLng(position.latitude, position.longitude);
    final bearingAnchor = _vehicleBearingAnchor ??
        (previous == null
            ? null
            : LatLng(previous.latitude, previous.longitude));
    final bearingAnchorDistance = bearingAnchor == null
        ? 0.0
        : LiveRouteTracker.distanceMeters(bearingAnchor, currentLatLng);
    final movementBearing = bearingAnchor != null &&
            bearingAnchorDistance >= 2.2 &&
            elapsedMilliseconds > 0
        ? LiveRouteTracker.bearing(bearingAnchor, currentLatLng)
        : null;

    if (_vehicleBearingAnchor == null || movementBearing != null) {
      _vehicleBearingAnchor = currentLatLng;
    }
    if (movementBearing != null) {
      _lastMovementBearingAt = recordedAt;
    }

    final hasGpsCourse = position.heading.isFinite &&
        position.heading >= 0 &&
        position.speed >= 1.2;
    final gpsCourse = hasGpsCourse
        ? ((position.heading % 360) + 360) % 360
        : null;

    // Em alguns aparelhos o course do GPS chega congelado ou atrasado. O rumo
    // calculado pelo deslocamento acumulado é priorizado quando há divergência
    // relevante, fazendo o carro realmente apontar para onde está andando.
    final double rawBearing;
    if (movementBearing != null && gpsCourse != null) {
      final disagreement = LiveRouteTracker.bearingDistance(
        movementBearing,
        gpsCourse,
      );
      rawBearing = disagreement <= 38
          ? LiveRouteTracker.interpolateBearing(
              movementBearing,
              gpsCourse,
              .28,
            )
          : movementBearing;
    } else {
      rawBearing = movementBearing ?? gpsCourse ?? vehicleBearing;
    }

    final bearingChange = LiveRouteTracker.bearingDistance(
      vehicleBearing,
      rawBearing,
    );
    final bearingSmoothing = previous == null
        ? 1.0
        : bearingChange >= 75
            ? .52
            : bearingChange >= 35
                ? .40
                : .30;
    vehicleBearing = LiveRouteTracker.interpolateBearing(
      vehicleBearing,
      rawBearing,
      bearingSmoothing,
    );
    currentPosition = point;
    currentAccuracyMeters = accuracy;
    currentSpeedMps = position.speed.isFinite
        ? math.max(0.0, position.speed).toDouble()
        : 0.0;
    _lastAcceptedPosition = position;
    _lastAcceptedPositionAt = recordedAt;
    currentLocationSource = _nativeGuidanceActive
        ? 'geolocator_fallback'
        : 'geolocator';

    final visibleOfferId = incomingOffer?['id']?.toString();
    if (visibleOfferId != null &&
        visibleOfferId.isNotEmpty &&
        incomingOfferRoutePoints.length < 2 &&
        !incomingOfferRouteLoading &&
        incomingOfferRouteError?.startsWith('Aguardando') == true) {
      unawaited(_loadIncomingOfferRoute(visibleOfferId));
    }

    _queueLocationForUpload(
      _LocationUploadSample(
        latitude: position.latitude,
        longitude: position.longitude,
        bearing: vehicleBearing,
        speedMps: currentSpeedMps ?? 0,
        accuracyMeters: currentAccuracyMeters ?? accuracy,
        recordedAt: recordedAt,
        source: currentLocationSource,
      ),
    );

    if (!_nativeGuidanceActive || _nativeTelemetryFallbackActive) {
      _advanceActiveRoute(position);
    }
    _notifyLocationUiThrottled();

    if (scheduleUpload) {
      _scheduleLocationUpload();
    }
  }

  /// O puck e a câmera são atualizados diretamente pelo Mapbox nativo.
  /// Reconstruir toda a árvore Flutter a cada amostra GNSS disputa o main
  /// thread com a PlatformView e produz frames truncados. Os textos e cards
  /// continuam atualizados a cada 1 s, enquanto o mapa permanece totalmente nativo.
  void _notifyLocationUiThrottled() {
    final interval = activeRide == null
        ? const Duration(milliseconds: 1000)
        : const Duration(milliseconds: 1000);
    final now = DateTime.now();
    final last = _lastLocationUiNotificationAt;
    if (last == null || now.difference(last) >= interval) {
      _locationUiNotificationTimer?.cancel();
      _locationUiNotificationTimer = null;
      _lastLocationUiNotificationAt = now;
      _locationUiNotifications++;
      notifyListeners();
      return;
    }

    if (_locationUiNotificationTimer?.isActive == true) return;
    final remaining = interval - now.difference(last);
    _locationUiNotificationTimer = Timer(remaining, () {
      _locationUiNotificationTimer = null;
      _lastLocationUiNotificationAt = DateTime.now();
      _locationUiNotifications++;
      notifyListeners();
    });
  }


  void recordNavigationMapBuild() {
    assert(() {
      _navigationMapBuilds++;
      return true;
    }());
  }

  void _startDebugNavigationMetrics() {
    assert(() {
      if (_debugNavigationMetricsTimer?.isActive == true) return true;
      _debugNavigationMetricsTimer = Timer.periodic(
        const Duration(seconds: 10),
        (_) => _reportDebugNavigationMetrics(),
      );
      return true;
    }());
  }

  void _stopDebugNavigationMetrics() {
    _debugNavigationMetricsTimer?.cancel();
    _debugNavigationMetricsTimer = null;
  }

  void _reportDebugNavigationMetrics() {
    final nativeAgeMs = _lastNativeTelemetryAt == null
        ? -1
        : DateTime.now().difference(_lastNativeTelemetryAt!).inMilliseconds;
    debugPrint(
      '[RiderXFlutterNavMetrics] nativeEvents=$_nativeTelemetryEvents '
      'nativeDiscarded=$_nativeTelemetryDiscarded nativeAgeMs=$nativeAgeMs '
      'fallbacks=$_nativeFallbackActivations source=$currentLocationSource pipeline=${_nativeLocationPipelineState.name} '
      'uploadsSent=$_locationUploadsSent uploadsDiscarded=$_locationUploadsDiscarded '
      'uiNotifications=$_locationUiNotifications mapBuilds=$_navigationMapBuilds '
      'uploadInFlight=$_locationUploadInFlight queued=${_queuedLocation != null}',
    );
    _nativeTelemetryEvents = 0;
    _nativeTelemetryDiscarded = 0;
    _nativeFallbackActivations = 0;
    _locationUploadsSent = 0;
    _locationUploadsDiscarded = 0;
    _locationUiNotifications = 0;
    _navigationMapBuilds = 0;
  }

  void _queueLocationForUpload(_LocationUploadSample sample) {
    final current = _queuedLocation;
    if (current != null && sample.recordedAt.isBefore(current.recordedAt)) {
      _locationUploadsDiscarded++;
      return;
    }
    if (current != null && !identical(current, sample)) {
      _locationUploadsDiscarded++;
    }
    _queuedLocation = sample;
  }

  void _scheduleLocationUpload() {
    final queued = _queuedLocation;
    if (!online || queued == null) return;

    final interval = activeRide == null
        ? Duration(
            milliseconds:
                math.max(1500, locationUpdateSeconds * 1000).toInt(),
          )
        : const Duration(milliseconds: 1000);
    final elapsed = _lastUploadedLocation == null
        ? interval
        : DateTime.now().difference(lastLocationSentAt ?? DateTime(1970));
    final displacement = _lastUploadedLocation == null
        ? double.infinity
        : LiveRouteTracker.distanceMeters(
            _lastUploadedLocation!.position,
            queued.position,
          );
    final meaningfulMovement =
        activeRide != null && displacement >= 12 && elapsed.inMilliseconds >= 500;

    if (elapsed >= interval || meaningfulMovement) {
      unawaited(_uploadQueuedLocation().catchError((_) => null));
      return;
    }

    _locationUploadTimer?.cancel();
    _locationUploadTimer = Timer(interval - elapsed, () {
      unawaited(_uploadQueuedLocation().catchError((_) => null));
    });
  }

  Future<Map<String, dynamic>?> _uploadQueuedLocation({
    bool force = false,
  }) async {
    if (_locationUploadInFlight || (!online && !force)) return null;
    final sample = _queuedLocation;
    if (sample == null) return null;

    final previous = _lastUploadedLocation;
    if (previous != null &&
        !sample.recordedAt.isAfter(previous.recordedAt) &&
        !force) {
      if (identical(_queuedLocation, sample)) _queuedLocation = null;
      _locationUploadsDiscarded++;
      return null;
    }

    _locationUploadInFlight = true;
    _locationUploadTimer?.cancel();
    try {
      final response = await _rideService
          .updateLocation(
            lat: sample.latitude,
            lng: sample.longitude,
            bearing: sample.bearing,
            speedMps: sample.speedMps,
            accuracyMeters: sample.accuracyMeters,
            recordedAt: sample.recordedAt,
            source: sample.source,
          )
          .timeout(const Duration(seconds: 8));
      _lastUploadedLocation = sample;
      lastLocationSentAt = DateTime.now();
      _locationUploadsSent++;
      if (identical(_queuedLocation, sample)) _queuedLocation = null;
      return response;
    } finally {
      _locationUploadInFlight = false;
      if (_queuedLocation != null && !identical(_queuedLocation, sample)) {
        _scheduleLocationUpload();
      }
    }
  }

  Future<void> refreshOffersNow() async {
    if (!online) {
      await setOnline(true);
      return;
    }

    loading = true;
    error = null;
    notifyListeners();

    try {
      await refreshAndSendLocation(refreshOffersAfter: false);
      await loadPendingOffers(silent: true);
    } catch (e) {
      error = e.toString().replaceAll('Exception:', '').trim();
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<void> loadPendingOffers({bool silent = false}) async {
    try {
      final result = await _rideService.pendingOffersResult();
      _applyMatchingResult(result);
      notifyListeners();
    } catch (e) {
      if (!silent) {
        error = e.toString().replaceAll('Exception:', '').trim();
      }
      notifyListeners();
    }
  }

  void _applyMatchingResult(Map<String, dynamic> result) {
    if (!canReceiveNextRide) {
      incomingOffer = null;
      availableOffers = <Map<String, dynamic>>[];
      pendingOffersCount = 0;
      matchingMessage = 'Próxima corrida já reservada.';
      _visibleOfferId = null;
      _stopOfferVisibilityCountdown(reset: true);
      _resetIncomingOfferRoute();
      return;
    }
    final config = result['operation_config'];
    if (config is Map) {
      _applyOperationConfig(Map<String, dynamic>.from(config));
    }
    final offers = result['offers'];
    availableOffers = offers is List
        ? offers.map((item) => Map<String, dynamic>.from(item as Map)).toList()
        : <Map<String, dynamic>>[];

    final nextOffer = availableOffers.isNotEmpty ? availableOffers.first : null;
    final nextOfferId = nextOffer?['id']?.toString();

    if (nextOfferId != null && nextOfferId.isNotEmpty) {
      if (_visibleOfferId == nextOfferId && incomingOffer != null) {
        incomingOffer = <String, dynamic>{...incomingOffer!, ...nextOffer!};
      } else {
        incomingOffer = nextOffer;
        _visibleOfferId = nextOfferId;
        _prepareOfferForPresentation();
        unawaited(
          NotificationService.instance.showRideOfferInFreeDrive(nextOffer!),
        );
        unawaited(_loadIncomingOfferRoute(nextOfferId));
      }
    } else {
      incomingOffer = null;
      _visibleOfferId = null;
      _stopOfferVisibilityCountdown(reset: true);
      _resetIncomingOfferRoute();
    }

    pendingOffersCount = int.tryParse('${result['pending_offers_count'] ?? availableOffers.length}') ?? availableOffers.length;
    createdOffersCount = int.tryParse('${result['created_offers_count'] ?? 0}') ?? 0;
    devFallbackUsed = result['dev_fallback_used'] == true;
    matchingMessage = result['message']?.toString() ??
        (incomingOffer == null ? 'Procurando chamadas próximas automaticamente.' : 'Chamada disponível por $offerVisibleSeconds segundos.');
    lastOfferCheckAt = DateTime.now();
  }

  void _resetIncomingOfferRoute() {
    _incomingOfferRouteGeneration++;
    incomingOfferRouteLoading = false;
    incomingOfferRouteError = null;
    incomingOfferRoutePoints = const [];
  }

  Future<void> _loadIncomingOfferRoute(String offerId) async {
    final pickup = incomingOfferPickup;
    final destination = incomingOfferDestination;
    final driver = currentPosition;
    if (pickup == null || destination == null || driver == null) {
      incomingOfferRoutePoints = const [];
      incomingOfferRouteLoading = false;
      incomingOfferRouteError = 'Aguardando coordenadas reais da chamada.';
      notifyListeners();
      return;
    }

    final generation = ++_incomingOfferRouteGeneration;
    incomingOfferRouteLoading = true;
    incomingOfferRouteError = null;
    notifyListeners();

    try {
      final firstLeg = await _locationService.buildSmartRoute(
        pickup: MapPoint(
          label: 'Motorista',
          address: 'Localização atual do motorista',
          lat: driver.lat,
          lng: driver.lng,
        ),
        destination: MapPoint(
          label: 'Embarque',
          address: 'Origem da nova corrida',
          lat: pickup.latitude,
          lng: pickup.longitude,
        ),
        originBearing: vehicleBearing,
        originAccuracyMeters: currentAccuracyMeters,
        allowLocalFallback: false,
      );
      final secondLeg = await _locationService.buildSmartRoute(
        pickup: MapPoint(
          label: 'Embarque',
          address: 'Origem da nova corrida',
          lat: pickup.latitude,
          lng: pickup.longitude,
        ),
        destination: MapPoint(
          label: 'Destino',
          address: 'Destino da nova corrida',
          lat: destination.latitude,
          lng: destination.longitude,
        ),
        allowLocalFallback: false,
      );
      if (generation != _incomingOfferRouteGeneration ||
          incomingOffer?['id']?.toString() != offerId) {
        return;
      }
      final points = <LatLng>[
        ...firstLeg.points.map((point) => point.toLatLng()),
        ...secondLeg.points.skip(1).map((point) => point.toLatLng()),
      ];
      if (points.length < 2) throw StateError('Geometria viária insuficiente.');
      incomingOfferRoutePoints = List<LatLng>.unmodifiable(points);
    } catch (_) {
      if (generation != _incomingOfferRouteGeneration) return;
      incomingOfferRoutePoints = const [];
      incomingOfferRouteError = 'Não foi possível carregar a rota viária agora.';
    } finally {
      if (generation == _incomingOfferRouteGeneration) {
        incomingOfferRouteLoading = false;
        notifyListeners();
      }
    }
  }

  Future<void> snoozeIncomingOffer({bool automatic = false}) async {
    final offerId = incomingOffer?['id']?.toString();
    if (offerId == null || offerId.isEmpty) return;

    final previousOfferId = offerId;
    unawaited(NotificationService.instance.cancelRideOffer(previousOfferId));
    incomingOffer = null;
    availableOffers = availableOffers.where((offer) => offer['id']?.toString() != previousOfferId).toList();
    _visibleOfferId = null;
    _stopOfferVisibilityCountdown(reset: true);
    _resetIncomingOfferRoute();
    matchingMessage = automatic
        ? 'Tempo da chamada encerrado. Procurando a próxima melhor opção.'
        : 'Chamada pausada. Procurando outras opções.';
    notifyListeners();

    try {
      await _rideService.snoozeRideOffer(offerId);
      if (online && canReceiveNextRide) {
        await Future<void>.delayed(const Duration(milliseconds: 650));
        await loadPendingOffers(silent: true);
      }
    } catch (e) {
      error = e.toString().replaceAll('Exception:', '').trim();
      notifyListeners();
    }
  }

  void _prepareOfferForPresentation() {
    _offerExpiryTimer?.cancel();
    _offerExpiryTimer = null;
    _offerPresentationInFlightId = null;
    _presentedOfferId = null;
    _offerPresentationConfirmedId = null;
    _offerPresentedAt = null;
    _offerExpiresAt = null;
    _activeOfferCountdownDurationSeconds = 0;
  }

  /// Deve ser chamado pelo widget somente depois do primeiro frame em que a
  /// chamada ficou visível. Assim o motorista sempre recebe a janela inteira
  /// configurada, independentemente do atraso de Realtime, rede ou renderização.
  Future<void> presentIncomingOffer(String offerId) async {
    final currentId = incomingOffer?['id']?.toString();
    if (currentId == null || currentId != offerId || !canReceiveNextRide || !online) {
      return;
    }
    if (_presentedOfferId == offerId || _offerPresentationInFlightId == offerId) {
      return;
    }

    _offerPresentationInFlightId = offerId;

    final serverPresentedAt =
        DateTime.tryParse('${incomingOffer?['presented_at'] ?? ''}')?.toLocal();
    final serverVisibleUntil =
        DateTime.tryParse('${incomingOffer?['visible_until'] ?? ''}')?.toLocal();
    final serverRemainingMs = serverPresentedAt != null &&
            serverVisibleUntil != null &&
            serverVisibleUntil.isAfter(DateTime.now())
        ? serverVisibleUntil.difference(DateTime.now()).inMilliseconds
        : null;
    final configuredSeconds = currentOfferVisibleSeconds;
    final countdownMs = serverRemainingMs == null
        ? configuredSeconds * 1000
        : serverRemainingMs.clamp(1000, configuredSeconds * 1000).toInt();

    _presentedOfferId = offerId;
    _offerPresentedAt = DateTime.now();
    _offerExpiresAt = _offerPresentedAt!.add(Duration(milliseconds: countdownMs));
    _activeOfferCountdownDurationSeconds = (countdownMs / 1000).ceil();
    _scheduleOfferExpiry(offerId, Duration(milliseconds: countdownMs));
    notifyListeners();

    try {
      final result = await _rideService.presentRideOffer(offerId);
      if (incomingOffer?['id']?.toString() != offerId) return;
      final returnedOffer = result['offer'];
      if (returnedOffer is Map) {
        incomingOffer = <String, dynamic>{
          ...incomingOffer!,
          ...Map<String, dynamic>.from(returnedOffer),
        };
      }
      _offerPresentationConfirmedId = offerId;
      notifyListeners();
    } catch (e) {
      if (incomingOffer?['id']?.toString() == offerId) {
        matchingMessage =
            'A chamada continua disponível. O aceite será validado diretamente no servidor.';
        notifyListeners();
      }
    } finally {
      if (_offerPresentationInFlightId == offerId) {
        _offerPresentationInFlightId = null;
      }
    }
  }

  void _scheduleOfferExpiry(String offerId, Duration remaining) {
    _offerExpiryTimer?.cancel();
    _offerExpiryTimer = Timer(remaining, () {
      if (incomingOffer?['id']?.toString() == offerId && canReceiveNextRide) {
        unawaited(snoozeIncomingOffer(automatic: true));
      }
    });
  }

  void _stopOfferVisibilityCountdown({bool reset = false}) {
    _offerExpiryTimer?.cancel();
    _offerExpiryTimer = null;
    _offerPresentationInFlightId = null;
    _presentedOfferId = null;
    _offerPresentationConfirmedId = null;
    _offerPresentedAt = null;
    _offerExpiresAt = null;
    _activeOfferCountdownDurationSeconds = 0;
  }

  Future<void> runMatchingDiagnostics() async {
    loading = true;
    error = null;
    notifyListeners();

    try {
      final result = await _rideService.matchingDiagnostics();
      final refresh = result['refresh_result'];
      if (refresh is Map) {
        _applyMatchingResult(Map<String, dynamic>.from(refresh));
      }
      matchingMessage = 'Diagnóstico: ${result['active_searching_rides'] ?? 0} corrida(s) buscando, ${result['online_approved_drivers'] ?? 0} motorista(s) online, ${result['pending_offers_for_current_driver'] ?? 0} oferta(s) para você.';
    } catch (e) {
      error = e.toString().replaceAll('Exception:', '').trim();
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<void> handleRideOfferNotification({
    required String offerId,
    required String action,
    String? rideRequestId,
    Map<String, dynamic>? notificationData,
  }) async {
    if (offerId.trim().isEmpty || SupabaseService.client.auth.currentUser == null) {
      return;
    }

    final normalizedAction = action.trim().toLowerCase();
    final normalizedRequestId = rideRequestId?.trim() ?? '';

    // As ações nativas não dependem de abrir a tela, consultar o GPS ou reler
    // a oferta. A RPC por offerId é atômica e idempotente; o servidor decide
    // se a corrida entra como ativa ou como a única próxima corrida reservada.
    if (normalizedAction == 'accept') {
      incomingOffer = <String, dynamic>{
        'id': offerId,
        'ride_request_id': normalizedRequestId,
      };
      _visibleOfferId = offerId;
      notifyListeners();
      await NotificationService.instance.cancelRideOffer(offerId);
      await acceptIncomingRide();
      return;
    }
    if (normalizedAction == 'reject' && normalizedRequestId.isNotEmpty) {
      incomingOffer = <String, dynamic>{
        'id': offerId,
        'ride_request_id': normalizedRequestId,
      };
      _visibleOfferId = offerId;
      notifyListeners();
      await NotificationService.instance.cancelRideOffer(offerId);
      await rejectIncomingRide();
      return;
    }

    await loadDriverState(silent: true);
    if (!canReceiveNextRide) {
      error = 'Você já reservou a próxima corrida.';
      notifyListeners();
      await NotificationService.instance.cancelRideOffer(offerId);
      return;
    }
    if (!approved || !online) {
      error = !approved
          ? 'Seu cadastro precisa estar aprovado para aceitar chamadas.'
          : 'Você precisa estar online para aceitar esta chamada.';
      notifyListeners();
      await NotificationService.instance.cancelRideOffer(offerId);
      return;
    }

    await loadPendingOffers(silent: true);
    Map<String, dynamic>? targetOffer;
    for (final offer in availableOffers) {
      if (offer['id']?.toString() == offerId) {
        targetOffer = offer;
        break;
      }
    }

    if (targetOffer == null && incomingOffer?['id']?.toString() == offerId) {
      targetOffer = incomingOffer;
    }
    if (targetOffer == null) {
      final fetched = await _rideService.offerById(offerId);
      if (fetched.isNotEmpty) targetOffer = fetched;
    }
    if (targetOffer == null && rideRequestId != null && rideRequestId.isNotEmpty) {
      final payload = notificationData ?? const <String, dynamic>{};
      targetOffer = <String, dynamic>{
        'id': offerId,
        'ride_request_id': rideRequestId,
        'distance_to_pickup_km': payload['distance_to_pickup_km'],
        'visible_duration_seconds': payload['visible_duration_seconds'],
        'visible_until': payload['visible_until'],
        'ride_requests': <String, dynamic>{
          'id': rideRequestId,
          'passenger_name': payload['passenger_name'],
          'passenger_phone': payload['passenger_phone'],
          'pickup_address': payload['pickup_address'],
          'pickup_lat': payload['pickup_lat'],
          'pickup_lng': payload['pickup_lng'],
          'destination_address': payload['destination_address'],
          'destination_lat': payload['destination_lat'],
          'destination_lng': payload['destination_lng'],
          'estimated_price': payload['estimated_price'],
          'estimated_distance_km': payload['estimated_distance_km'],
          'estimated_duration_min': payload['estimated_duration_min'],
        },
      };
    }
    if (targetOffer == null) {
      matchingMessage = 'Esta chamada não está mais disponível.';
      notifyListeners();
      await NotificationService.instance.cancelRideOffer(offerId);
      return;
    }

    incomingOffer = Map<String, dynamic>.from(targetOffer);
    _visibleOfferId = offerId;
    _prepareOfferForPresentation();
    unawaited(_loadIncomingOfferRoute(offerId));
    notifyListeners();

    if (normalizedAction == 'reject') {
      await NotificationService.instance.cancelRideOffer(offerId);
      await rejectIncomingRide();
      return;
    }

    if (normalizedAction == 'accept') {
      await NotificationService.instance.cancelRideOffer(offerId);
      await acceptIncomingRide();
      return;
    }
    await presentIncomingOffer(offerId);
  }

  Future<void> acceptIncomingRide() async {
    final rideRequestId = incomingOffer?['ride_request_id']?.toString().trim() ?? '';
    final offerId = incomingOffer?['id']?.toString().trim() ?? '';
    if (rideRequestId.isEmpty && offerId.isEmpty) return;

    loading = true;
    error = null;
    notifyListeners();

    try {
      // O aceite nunca pode depender de uma nova leitura de GPS. A última
      // posição válida já está no Supabase e esta atualização é apenas best effort.
      try {
        await refreshAndSendLocation(refreshOffersAfter: false)
            .timeout(const Duration(seconds: 6));
      } catch (_) {
        // Continua com o aceite atômico mesmo se o GPS estiver temporariamente lento.
      }

      final response = await _rideService
          .acceptRide(
            rideRequestId: rideRequestId,
            rideOfferId: offerId,
          )
          .timeout(const Duration(seconds: 18));
      final acceptedRide = RideModel.fromMap(
        Map<String, dynamic>.from(response['ride'] as Map),
      );
      final queued =
          response['queued'] == true || acceptedRide.status == 'queued';
      if (queued) {
        queuedRide = acceptedRide;
        matchingMessage =
            'Próxima corrida reservada. Termine a atual normalmente.';
      } else {
        activeRide = acceptedRide;
        _pendingAutomaticNavigationRideId = acceptedRide.id;
        _subscribeActiveRide(acceptedRide.id);
        _startActiveRideSyncLoop();
        _scheduleActiveRouteRefresh(force: true);
      }
      await _finishAcceptedOfferUi(offerId);
      await loadActiveRide(silent: true);
      _subscribeOffers();
      _startOffersLoop();
    } on TimeoutException {
      // A função pode ter confirmado a corrida antes de a conexão HTTP voltar.
      // Reconsulta o banco e trata o resultado como sucesso, sem aceitar duas vezes.
      final recovered = await _recoverAcceptedRequest(
        rideRequestId: rideRequestId,
        offerId: offerId,
      );
      if (!recovered) {
        error =
            'O aceite não respondeu a tempo. A chamada foi atualizada sem duplicar a corrida.';
        await loadPendingOffers(silent: true);
      }
    } catch (e) {
      // Também reconcilia respostas idempotentes, por exemplo um segundo toque
      // depois de o servidor já ter gravado a mesma corrida.
      final recovered = await _recoverAcceptedRequest(
        rideRequestId: rideRequestId,
        offerId: offerId,
      );
      if (!recovered) {
        error = e.toString().replaceAll('Exception:', '').trim();
        await loadPendingOffers(silent: true);
      }
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<bool> _recoverAcceptedRequest({
    required String rideRequestId,
    String? offerId,
  }) async {
    try {
      await loadActiveRide(silent: true)
          .timeout(const Duration(seconds: 9));
      var resolvedRequestId = rideRequestId;
      if (resolvedRequestId.isEmpty && offerId != null && offerId.isNotEmpty) {
        try {
          final offer = await _rideService.offerById(offerId);
          resolvedRequestId = offer['ride_request_id']?.toString().trim() ?? '';
        } catch (_) {
          // A leitura pode falhar enquanto a RPC já foi confirmada.
        }
      }
      final accepted = resolvedRequestId.isNotEmpty
          ? activeRide?.rideRequestId == resolvedRequestId ||
              queuedRide?.rideRequestId == resolvedRequestId
          : activeRide != null || queuedRide != null;
      if (!accepted) return false;
      matchingMessage = queuedRide?.rideRequestId == resolvedRequestId
          ? 'Próxima corrida reservada. Termine a atual normalmente.'
          : 'Corrida aceita. Preparando a navegação.';
      await _finishAcceptedOfferUi(offerId);
      _subscribeOffers();
      _startOffersLoop();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _finishAcceptedOfferUi(String? offerId) async {
    _startLocationLoop();
    incomingOffer = null;
    availableOffers = <Map<String, dynamic>>[];
    _visibleOfferId = null;
    _stopOfferVisibilityCountdown(reset: true);
    _resetIncomingOfferRoute();
    if (offerId != null && offerId.isNotEmpty) {
      await NotificationService.instance.cancelRideOffer(offerId);
    }
  }

  Future<void> rejectIncomingRide() async {
    final rideRequestId = incomingOffer?['ride_request_id']?.toString();
    final offerId = incomingOffer?['id']?.toString();
    if (rideRequestId == null) return;

    loading = true;
    error = null;
    notifyListeners();

    try {
      await _rideService.rejectRide(rideRequestId);
      incomingOffer = null;
      availableOffers = <Map<String, dynamic>>[];
      _visibleOfferId = null;
      _stopOfferVisibilityCountdown(reset: true);
      _resetIncomingOfferRoute();
      if (offerId != null) {
        await NotificationService.instance.cancelRideOffer(offerId);
      }
      await loadPendingOffers(silent: true);
    } catch (e) {
      error = e.toString().replaceAll('Exception:', '').trim();
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<Map<String, dynamic>> cancellationOptions() async {
    final ride = activeRide;
    if (ride == null) return const {};
    return _rideService.cancellationOptions(ride.id);
  }

  Future<bool> cancelActiveRide({
    required String reasonCode,
    String? reasonText,
  }) async {
    final ride = activeRide;
    if (ride == null || loading) return false;
    final hadQueuedRide = queuedRide != null;
    loading = true;
    error = null;
    notifyListeners();
    try {
      final response = await _rideService.cancelRideSecure(
        rideId: ride.id,
        reasonCode: reasonCode,
        reasonText: reasonText,
      );
      final rideData = response['ride'];
      if (rideData is Map && rideData.isNotEmpty) {
        activeRide = RideModel.fromMap(Map<String, dynamic>.from(rideData));
      } else {
        activeRide = null;
      }
      _stopActiveRideSyncLoop();
      await _activeRideChannel?.unsubscribe();
      _activeRideChannel = null;
      _subscribedRideId = null;
      _resetActiveNavigationState();

      if (hadQueuedRide) {
        online = true;
        final promoted = await _activatePromotedQueuedRide(ride.id);
        if (promoted) {
          matchingMessage =
              'Corrida anterior cancelada. Indo para o próximo cliente.';
        } else {
          // O trigger pode levar alguns instantes para ficar visível no Realtime.
          // Mantém o motorista online e reconcilia sem abandonar a reserva B.
          _startLocationLoop();
          _subscribeOffers();
          _startOffersLoop();
          unawaited(Future<void>.delayed(const Duration(seconds: 2), () async {
            await loadActiveRide(silent: true);
          }));
        }
      } else {
        online = false;
        _stopLocationLoop();
        _stopOffersLoop();
      }
      return true;
    } catch (e) {
      error = e.toString().replaceAll('Exception:', '').trim();
      return false;
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<void> markArrivedAtPickup() async {
    final ride = activeRide;
    if (ride == null || loading) return;
    loading = true;
    error = null;
    notifyListeners();
    try {
      await refreshAndSendLocation(refreshOffersAfter: false);
      activeRide = await _rideService.markDriverArrived(ride.id);
      _startLocationLoop();
      _scheduleActiveRouteRefresh(force: true);
    } catch (e) {
      error = e.toString().replaceAll('Exception:', '').trim();
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<bool> startActiveRide({required String boardingCode}) async {
    final ride = activeRide;
    if (ride == null || loading) return false;
    loading = true;
    error = null;
    notifyListeners();
    try {
      await refreshAndSendLocation(refreshOffersAfter: false);
      activeRide = await _rideService.startRide(
        ride.id,
        boardingCode: boardingCode.trim(),
      );
      _pendingAutomaticNavigationRideId = activeRide!.id;
      _startLocationLoop();
      _scheduleActiveRouteRefresh(force: true);
      return true;
    } catch (e) {
      error = e.toString().replaceAll('Exception:', '').trim();
      return false;
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<bool> finishActiveRide({
    required String reasonCode,
    String? reasonText,
  }) async {
    final ride = activeRide;
    if (ride == null || loading) return false;
    final hadQueuedRide = queuedRide != null;
    loading = true;
    error = null;
    notifyListeners();
    try {
      await refreshAndSendLocation(refreshOffersAfter: false);
      final position = currentPosition;
      if (position == null) {
        throw Exception('Não foi possível validar sua localização. Atualize o GPS e tente novamente.');
      }
      final completedRide = await _rideService.finishRide(
        ride.id,
        distanceKm: activeRouteDistanceKm,
        durationMin: activeRouteDurationMin,
        finishLat: position.lat,
        finishLng: position.lng,
        finishReasonCode: reasonCode,
        finishReasonText: reasonText,
      );
      activeRide = completedRide;
      _resetActiveNavigationState();
      _stopActiveRideSyncLoop();
      await _activeRideChannel?.unsubscribe();
      _activeRideChannel = null;
      _subscribedRideId = null;

      final waitsForPhysicalPayment =
          completedRide.paymentChannel == 'physical' &&
          completedRide.paymentStatus != 'paid';
      if (hadQueuedRide && !waitsForPhysicalPayment) {
        final promoted = await _activatePromotedQueuedRide(completedRide.id);
        if (!promoted) {
          // Não deixa o app parado caso a leitura imediatamente após o trigger
          // ainda encontre A. O loop ativo fará a reconciliação de B.
          _startOffersLoop();
          if (online) _startLocationLoop();
          unawaited(Future<void>.delayed(const Duration(seconds: 2), () async {
            await loadActiveRide(silent: true);
          }));
        }
      } else {
        _startOffersLoop();
        if (online) _startLocationLoop();
      }
      return true;
    } catch (e) {
      error = e.toString().replaceAll('Exception:', '').trim();
      return false;
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<bool> confirmCashPayment() async {
    final ride = activeRide;
    if (ride == null || loading) return false;
    loading = true;
    error = null;
    notifyListeners();
    try {
      activeRide = await _rideService.confirmCashPayment(ride.id);
      if (queuedRide != null) {
        await _activatePromotedQueuedRide(ride.id);
      }
      return true;
    } catch (e) {
      error = e.toString().replaceAll('Exception:', '').trim();
      return false;
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<bool> confirmDriverPayment({
    String? receiptReference,
    String? confirmationNote,
  }) async {
    final ride = activeRide;
    if (ride == null || loading) return false;
    loading = true;
    error = null;
    notifyListeners();
    try {
      activeRide = await _rideService.confirmDriverPayment(
        ride.id,
        receiptReference: receiptReference,
        confirmationNote: confirmationNote,
      );
      if (queuedRide != null) {
        await _activatePromotedQueuedRide(ride.id);
      }
      return true;
    } catch (e) {
      error = e.toString().replaceAll('Exception:', '').trim();
      return false;
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<bool> _activatePromotedQueuedRide(String previousRideId) async {
    try {
      await Future<void>.delayed(const Duration(milliseconds: 180));
      await loadActiveRide(silent: true)
          .timeout(const Duration(seconds: 10));
      final promoted = activeRide != null &&
          activeRide!.id != previousRideId &&
          ['accepted', 'driver_arriving', 'driver_arrived', 'in_progress']
              .contains(activeRide!.status);
      if (!promoted) return false;
      queuedRide = null;
      queuedClientData = null;
      queuedVehicleData = null;
      _pendingAutomaticNavigationRideId = activeRide!.id;
      _subscribeActiveRide(activeRide!.id);
      _startActiveRideSyncLoop();
      _scheduleActiveRouteRefresh(force: true);
      if (online) {
        _startLocationLoop();
        _subscribeOffers();
        _startOffersLoop();
      }
      matchingMessage = 'Próxima corrida iniciada. Siga para o novo embarque.';
      return true;
    } catch (_) {
      return false;
    }
  }

  void clearCompletedRideAndSearch() {
    final completedRideId = activeRide?.id;
    if (completedRideId != null && queuedRide != null) {
      unawaited(_activatePromotedQueuedRide(completedRideId).then((promoted) {
        if (!promoted) _clearCompletedRideWithoutQueue();
        notifyListeners();
      }));
      return;
    }
    _clearCompletedRideWithoutQueue();
    notifyListeners();
  }

  void _clearCompletedRideWithoutQueue() {
    activeRide = null;
    activeClientData = null;
    activeVehicleData = null;
    _stopActiveRideSyncLoop();
    _activeRideChannel?.unsubscribe();
    _activeRideChannel = null;
    _subscribedRideId = null;
    _resetActiveNavigationState();
    if (online) _startLocationLoop();
    incomingOffer = null;
    availableOffers = <Map<String, dynamic>>[];
    _visibleOfferId = null;
    _stopOfferVisibilityCountdown(reset: true);
    _resetIncomingOfferRoute();
    if (online) {
      _subscribeOffers();
      _startOffersLoop();
      loadPendingOffers(silent: true);
    }
  }

  void _subscribeActiveRide(String rideId) {
    if (_activeRideChannel != null && _subscribedRideId == rideId) return;
    _activeRideChannel?.unsubscribe();
    _subscribedRideId = rideId;
    _activeRideChannel = _rideService.subscribeActiveRide(
      rideId: rideId,
      onChange: (ride) {
        final previousStatus = activeRide?.status;
        activeRide = ride;
        if (ride.status == 'cancelled' || ride.status == 'completed') {
          _resetActiveNavigationState();
          _stopActiveRideSyncLoop();
        } else if (previousStatus != ride.status) {
          _scheduleActiveRouteRefresh(force: true);
          if (online) _startLocationLoop();
        }
        notifyListeners();
      },
    );
  }

  void _startActiveRideSyncLoop() {
    if (_activeRideSyncTimer != null) return;
    _activeRideSyncTimer = Timer.periodic(const Duration(seconds: 12), (_) async {
      if (activeRide == null || loading) return;
      try {
        await loadActiveRide(silent: true);
      } catch (_) {
        // Realtime é a fonte principal; polling recupera conexões interrompidas.
      }
    });
  }

  void _stopActiveRideSyncLoop() {
    _activeRideSyncTimer?.cancel();
    _activeRideSyncTimer = null;
  }

  void _subscribeOffers() {
    _offersChannel?.unsubscribe();
    _offersChannel = _rideService.subscribeOffers(onChange: (_) {
      if (online && canReceiveNextRide) {
        loadPendingOffers(silent: true);
      }
    });
  }

  void _startLocationLoop() {
    _startCompassLoop();

    // Em Active Guidance o Mapbox enhancedLocation é a única fonte oficial.
    // Geolocator só volta em baixa frequência quando o watchdog confirma que
    // a telemetria nativa deixou de chegar.
    if (_nativeGuidanceActive && !_nativeTelemetryFallbackActive) {
      _cancelGeolocatorPipeline();
      return;
    }

    final navigation =
        activeRide != null && !_nativeTelemetryFallbackActive;
    if (_positionSubscription != null &&
        _locationLoopNavigationMode == navigation) {
      return;
    }

    _cancelGeolocatorPipeline();
    _locationLoopNavigationMode = navigation;
    _positionSubscription = _locationService
        .positionStream(navigation: navigation)
        .listen(
      (position) => unawaited(_handlePosition(position)),
      onError: (_) {
        // Uma leitura ruim não deve interromper a operação do motorista.
      },
      cancelOnError: false,
    );
  }

  void _startCompassLoop() {
    if (_compassSubscription != null) return;
    _compassSubscription = FlutterCompass.events?.listen((event) {
      final raw = event.heading ?? event.headingForCameraMode;
      if (raw == null || !raw.isFinite) return;
      final normalized = ((raw % 360) + 360) % 360;
      final previous = deviceHeading ?? vehicleBearing;
      final difference = LiveRouteTracker.bearingDistance(previous, normalized);
      if (difference < 1.1) return;

      final amount = difference > 65
          ? .48
          : difference > 25
              ? .38
              : .30;
      deviceHeading = LiveRouteTracker.interpolateBearing(
        previous,
        normalized,
        amount,
      );

      // Durante uma corrida o magnetómetro não participa da navegação.
      // Notificar a tela a cada evento da bússola só reconstrói o mapa e disputa
      // a ponte nativa com GPS/câmera. Fora da corrida ele continua orientando
      // o ícone quando o motorista está parado.
      if (activeRide != null) return;

      final now = DateTime.now();
      if (_lastCompassNotificationAt == null ||
          now.difference(_lastCompassNotificationAt!).inMilliseconds >= 120) {
        _lastCompassNotificationAt = now;
        notifyListeners();
      }
    }, onError: (_) {
      // Aparelhos sem magnetômetro continuam usando o heading do GPS.
    });
  }

  void _stopCompassLoop() {
    _compassSubscription?.cancel();
    _compassSubscription = null;
    _lastCompassNotificationAt = null;
    deviceHeading = null;
  }

  void _startOffersLoop() {
    _offersTimer?.cancel();
    _offersTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
      // Enquanto o card está visível, não substitui/mescla a mesma oferta a
      // cada polling. Essas notificações reconstruíam toda a tela sobre a
      // PlatformView do mapa e podiam produzir um frame branco. Realtime
      // continua removendo a oferta em cancelamento/aceite e o timer local
      // controla a expiração.
      if (!online ||
          !canReceiveNextRide ||
          loading ||
          incomingOffer != null) {
        return;
      }
      try {
        await loadPendingOffers(silent: true);
      } catch (_) {
        // Polling deve ser resiliente e não interromper o app.
      }
    });
  }

  void _stopLocationLoop() {
    _positionSubscription?.cancel();
    _positionSubscription = null;
    _locationLoopNavigationMode = null;
    _locationUploadTimer?.cancel();
    _locationUploadTimer = null;
    _locationUiNotificationTimer?.cancel();
    _locationUiNotificationTimer = null;
    _lastLocationUiNotificationAt = null;
    _queuedLocation = null;
    _latestNativeLocation = null;
    _nativeTelemetryWatchdog?.cancel();
    _nativeTelemetryWatchdog = null;
    _nativeTelemetryFallbackActive = false;
    _stopDebugNavigationMetrics();
    _vehicleBearingAnchor = null;
    _lastMovementBearingAt = null;
    _stopCompassLoop();
  }

  void _stopOffersLoop() {
    _offersTimer?.cancel();
    _offersTimer = null;
  }

  void _scheduleActiveRouteRefresh({bool force = false}) {
    if (activeRide == null || currentPosition == null) return;
    // No Android, após a Active Guidance nativa assumir a corrida, qualquer
    // novo cálculo passa pelo Mapbox local. Evita duplicar request de rota na
    // Edge Function e impede que uma resposta antiga sobrescreva o reroute.
    if (_nativeGuidanceActive) return;

    if (activeRouteLoading) {
      _routeRefreshPending = true;
      _routeRefreshPendingForce = _routeRefreshPendingForce || force;
      return;
    }

    if (!force &&
        _lastRouteRefreshAt != null &&
        DateTime.now().difference(_lastRouteRefreshAt!) <
            const Duration(seconds: 18)) {
      return;
    }

    // Chamadas sucessivas do GPS não podem empurrar o debounce para sempre.
    // Mantém o primeiro recálculo agendado; somente um evento forçado substitui
    // um agendamento normal ainda pendente.
    if (_activeRouteDebounce?.isActive == true) {
      if (!force) return;
      _activeRouteDebounce?.cancel();
    }
    _activeRouteDebounce = Timer(
      Duration(milliseconds: force ? 80 : 700),
      () {
        _activeRouteDebounce = null;
        unawaited(_refreshActiveRoute());
      },
    );
  }

  Future<void> _refreshActiveRoute() async {
    final ride = activeRide;
    final requestOrigin = currentPosition;
    if (ride == null || requestOrigin == null) return;

    if (activeRouteLoading) {
      _routeRefreshPending = true;
      return;
    }

    final target = _activeRouteTarget(ride);
    if (target == null) return;

    final generation = ++_activeRouteGeneration;
    final requestRideId = ride.id;
    final requestRideStatus = ride.status;
    activeRouteLoading = true;
    _lastRouteRefreshAt = DateTime.now();
    notifyListeners();

    try {
      final route = await _locationService.buildSmartRoute(
        pickup: MapPoint(
          label: 'Motorista',
          address: requestOrigin.address,
          lat: requestOrigin.lat,
          lng: requestOrigin.lng,
        ),
        destination: target,
        originBearing: navigationBearing,
        originAccuracyMeters: currentAccuracyMeters,
        allowLocalFallback: false,
        includeAlternatives: true,
      );
      if (generation != _activeRouteGeneration ||
          activeRide?.id != requestRideId ||
          activeRide?.status != requestRideStatus) {
        return;
      }

      final options = route.routeOptions.isNotEmpty
          ? route.routeOptions
          : <RouteOptionModel>[
              RouteOptionModel(
                id: 'route-0',
                distanceKm: route.distanceKm,
                durationMin: route.durationMin,
                points: route.points,
                navigationSteps: route.navigationSteps,
                segmentSpeedLimitsKph: route.segmentSpeedLimitsKph,
              ),
            ];
      activeRouteOptions = List<RouteOptionModel>.unmodifiable(options);
      activeRouteOptionIndex = 0;
      _applyActiveRouteOption(
        activeRouteOptions.first,
        latest: currentPosition?.toLatLng() ?? requestOrigin.toLatLng(),
        accuracy: currentAccuracyMeters ?? 20,
      );
      _resetOffRouteCandidate(resetLastPosition: true);
    } catch (_) {
      if (generation != _activeRouteGeneration) return;

      // Nunca substitui uma rota real por uma curva artificial. Se já existe
      // rota, ela permanece. Na primeira falha exibe apenas uma ligação direta
      // temporária, sem snap, até o próximo recálculo válido.
      if (_activeRouteGeometry.length < 2) {
        final latest = currentPosition?.toLatLng() ?? requestOrigin.toLatLng();
        final fallback = <LatLng>[latest, target.toLatLng()];
        _activeRouteGeometry = List<LatLng>.unmodifiable(fallback);
        _activeRouteCumulativeMeters =
            LiveRouteTracker.cumulativeDistances(fallback);
        _activeRouteIsTrusted = false;
        activeRoutePoints = List<LatLng>.unmodifiable(fallback);
        activeRouteOptions = const [];
        activeRouteOptionIndex = 0;
        _activeRouteSpeedLimitsKph = const [];
        navigationDisplayPosition = latest;
        activeRouteBearing = vehicleBearing;
        _activeRouteSegmentIndex = 0;
        _activeRouteProgressMeters = 0;
        _lastCommittedRouteProgressMeters = 0;
        _lastRouteGeometryCommitAt = DateTime.now();
        activeNavigationSteps = const [];
        activeNavigationStepIndex = 0;
        _pendingNavigationStepIndex = null;
        _navigationStepCommitOrigin = null;
        activeRouteDistanceKm =
            _distanceMeters(latest, target.toLatLng()) / 1000;
        activeRouteDurationMin = math.max(
          1,
          ((activeRouteDistanceKm ?? 0) / 28 * 60).round(),
        );
      }
    } finally {
      if (generation == _activeRouteGeneration) {
        activeRouteLoading = false;
        notifyListeners();
      }

      if (_routeRefreshPending && activeRide != null) {
        final pendingForce = _routeRefreshPendingForce;
        _routeRefreshPending = false;
        _routeRefreshPendingForce = false;
        _scheduleActiveRouteRefresh(force: pendingForce);
      }
    }
  }

  void _applyActiveRouteOption(
    RouteOptionModel option, {
    required LatLng latest,
    required double accuracy,
  }) {
    final geometry =
        option.points.map((point) => point.toLatLng()).toList(growable: false);
    if (geometry.length < 2) {
      throw const LocationAccessException(
        'O serviço de rotas retornou uma geometria inválida.',
      );
    }

    final cumulative = LiveRouteTracker.cumulativeDistances(geometry);
    final snapshot = LiveRouteTracker.advance(
      position: latest,
      route: geometry,
      startSegmentIndex: 0,
      backwardSegmentAllowance: 0,
      maxForwardSearchMeters: 800,
      snapThresholdMeters:
          math.max(24.0, math.min(52.0, accuracy * 1.6)).toDouble(),
      movementBearing: currentSpeedMps != null && currentSpeedMps! >= .8
          ? vehicleBearing
          : null,
      maxProgressAdvanceMeters: 800,
      cumulativeMeters: cumulative,
    );

    _activeRouteGeometry = List<LatLng>.unmodifiable(geometry);
    _activeRouteCumulativeMeters = cumulative;
    _activeRouteIsTrusted = true;
    _activeRouteSpeedLimitsKph =
        List<double?>.unmodifiable(option.segmentSpeedLimitsKph);
    final routeMeters = math.max(1.0, option.distanceKm * 1000).toDouble();
    _routeSecondsPerMeter =
        math.max(1, option.durationMin * 60).toDouble() / routeMeters;
    _activeRouteSegmentIndex = 0;
    _activeRouteProgressMeters = 0;
    _lastCommittedRouteProgressMeters = 0;
    _lastRouteGeometryCommitAt = DateTime.now();

    final rebaseLimit =
        math.max(32.0, math.min(85.0, accuracy * 2.2)).toDouble();
    if (snapshot != null && snapshot.distanceToRouteMeters <= rebaseLimit) {
      _activeRouteSegmentIndex = snapshot.segmentIndex;
      _activeRouteProgressMeters = snapshot.progressMeters;
      _lastCommittedRouteProgressMeters = snapshot.progressMeters;
      navigationDisplayPosition = snapshot.projectedPosition;
      activeRoutePoints = List<LatLng>.unmodifiable(
        LiveRouteTracker.simplifyPolyline(
          LiveRouteTracker.remainingRoute(
            route: _activeRouteGeometry,
            segmentIndex: snapshot.segmentIndex,
            projectedPosition: snapshot.projectedPosition,
          ),
          toleranceMeters: 1.2,
        ),
      );
      activeRouteBearing = snapshot.bearing;
      activeRouteDistanceKm = snapshot.remainingDistanceMeters / 1000;
      activeRouteDurationMin = math.max(
        1,
        (snapshot.remainingDistanceMeters * _routeSecondsPerMeter / 60).ceil(),
      );
    } else {
      navigationDisplayPosition = latest;
      activeRoutePoints = List<LatLng>.unmodifiable(
        LiveRouteTracker.simplifyPolyline(
          geometry,
          toleranceMeters: 1.2,
        ),
      );
      activeRouteBearing =
          _routeBearingNearPosition(latest, geometry) ?? vehicleBearing;
      activeRouteDistanceKm = option.distanceKm;
      activeRouteDurationMin = option.durationMin;
    }

    activeNavigationSteps =
        List<NavigationStepModel>.unmodifiable(option.navigationSteps);
    activeNavigationStepIndex = 0;
    _pendingNavigationStepIndex = null;
    _navigationStepCommitOrigin = null;
  }

  bool selectActiveRouteOption(String routeId) {
    final index = activeRouteOptions.indexWhere((option) => option.id == routeId);
    if (index < 0 || index == activeRouteOptionIndex || activeRide == null) {
      return false;
    }
    final latest = currentPosition?.toLatLng() ?? vehicleMapPosition;
    if (latest == null) return false;

    try {
      _applyActiveRouteOption(
        activeRouteOptions[index],
        latest: latest,
        accuracy: currentAccuracyMeters ?? 20,
      );
      activeRouteOptionIndex = index;
      _lastRouteRefreshAt = DateTime.now();
      _resetOffRouteCandidate(resetLastPosition: true);
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  void _advanceActiveRoute(Position position) {
    if (activeRide == null || _activeRouteGeometry.length < 2) {
      if (activeRide != null) _scheduleActiveRouteRefresh();
      navigationDisplayPosition = currentPosition?.toLatLng();
      return;
    }

    final current = LatLng(position.latitude, position.longitude);
    if (!_activeRouteIsTrusted) {
      // A ligação direta de contingência é apenas informativa. Ela não pode
      // fazer map matching nem alterar o rumo/câmera como se fosse uma rua.
      navigationDisplayPosition = current;
      _scheduleActiveRouteRefresh();
      return;
    }
    final previousRoutePosition = _lastRouteSamplePosition;
    final previousRouteSampleAt = _lastRouteSampleAt;
    final sampleAt = position.timestamp.toLocal();
    final movedSinceLast = previousRoutePosition == null
        ? 0.0
        : LiveRouteTracker.distanceMeters(previousRoutePosition, current);
    _lastRouteSamplePosition = current;
    _lastRouteSampleAt = sampleAt;

    final elapsedSeconds = previousRouteSampleAt == null
        ? .35
        : math.max(
            .1,
            sampleAt.difference(previousRouteSampleAt).inMilliseconds / 1000,
          ).toDouble();
    final measuredSpeed = position.speed.isFinite
        ? math.max(0.0, position.speed).toDouble()
        : 0.0;
    final impliedSpeed = movedSinceLast / elapsedSeconds;
    final effectiveSpeed = math.max(measuredSpeed, impliedSpeed).toDouble();
    final movingEnough = effectiveSpeed >= .8 || movedSinceLast >= 1.4;

    final maxAdvance = math.max(
      75.0,
      math.min(220.0, effectiveSpeed * elapsedSeconds * 4.0 + 55),
    ).toDouble();
    final forwardWindow = math.max(
      220.0,
      math.min(430.0, 220 + effectiveSpeed * 10),
    ).toDouble();

    final snapshot = LiveRouteTracker.advance(
      position: current,
      route: _activeRouteGeometry,
      startSegmentIndex: _activeRouteSegmentIndex,
      backwardSegmentAllowance: 2,
      maxForwardSearchMeters: forwardWindow,
      snapThresholdMeters:
          math.max(18.0, math.min(42.0, position.accuracy * 1.35)).toDouble(),
      movementBearing: movingEnough ? vehicleBearing : null,
      previousProgressMeters: _activeRouteProgressMeters,
      maxProgressAdvanceMeters: maxAdvance,
      cumulativeMeters: _activeRouteCumulativeMeters,
      includeRemainingPoints: false,
    );
    if (snapshot == null) return;

    // Rejeita saltos incompatíveis com o deslocamento físico. Esse caso é
    // comum em cruzamentos, vias paralelas e alças que passam muito próximas.
    final progressDelta = snapshot.progressMeters - _activeRouteProgressMeters;
    final plausibleProgress = _activeRouteProgressMeters <= 0 ||
        (progressDelta >= -7 && progressDelta <= maxAdvance);
    if (!plausibleProgress) {
      navigationDisplayPosition = current;
      return;
    }

    final visualSnapLimit =
        math.max(18.0, math.min(42.0, position.accuracy * 1.35)).toDouble();
    final onRoute = snapshot.distanceToRouteMeters <= visualSnapLimit;
    navigationDisplayPosition = onRoute ? snapshot.projectedPosition : current;

    if (onRoute) {
      if (snapshot.segmentIndex >= _activeRouteSegmentIndex ||
          progressDelta >= -2.5) {
        _activeRouteSegmentIndex = math.max(
          _activeRouteSegmentIndex,
          snapshot.segmentIndex,
        );
        _activeRouteProgressMeters = math.max(
          _activeRouteProgressMeters,
          snapshot.progressMeters,
        );
      }

      if (movingEnough) {
        activeRouteBearing = activeRouteBearing == null
            ? snapshot.bearing
            : LiveRouteTracker.interpolateBearing(
                activeRouteBearing!,
                snapshot.bearing,
                LiveRouteTracker.bearingDistance(
                          activeRouteBearing!,
                          snapshot.bearing,
                        ) >
                        45
                    ? .42
                    : .28,
              );
      }

      activeRouteDistanceKm = snapshot.remainingDistanceMeters / 1000;
      if (_routeSecondsPerMeter > 0) {
        activeRouteDurationMin = math.max(
          1,
          (snapshot.remainingDistanceMeters * _routeSecondsPerMeter / 60)
              .ceil(),
        );
      }

      // A geometria renderizada possui um único escritor e é atualizada em
      // commits espaçados. O carro continua animando a cada amostra, mas a
      // polyline não é reconstruída 3 vezes por segundo.
      final now = DateTime.now();
      final progressSinceCommit =
          _activeRouteProgressMeters - _lastCommittedRouteProgressMeters;
      final commitElapsed = _lastRouteGeometryCommitAt == null
          ? const Duration(seconds: 10)
          : now.difference(_lastRouteGeometryCommitAt!);
      // A polyline não precisa ser recortada a cada poucos metros. Cada
      // commit recria camadas/annotations nativas e, quando feito em bursts,
      // bloqueia o mesmo thread que anima puck e câmera. Mantemos a geometria
      // estável e atualizamos somente após avanço visual relevante.
      final commitDistance = math.max(24.0, math.min(45.0,
              effectiveSpeed * 2.2 + 18.0))
          .toDouble();
      final shouldCommit = movingEnough &&
          (progressSinceCommit >= commitDistance ||
              (progressSinceCommit >= 12.0 &&
                  commitElapsed >= const Duration(milliseconds: 5000)));
      if (shouldCommit) {
        activeRoutePoints = List<LatLng>.unmodifiable(
          LiveRouteTracker.simplifyPolyline(
            LiveRouteTracker.remainingRoute(
              route: _activeRouteGeometry,
              segmentIndex: snapshot.segmentIndex,
              projectedPosition: snapshot.projectedPosition,
            ),
            toleranceMeters: 1.2,
          ),
        );
        _lastCommittedRouteProgressMeters = _activeRouteProgressMeters;
        _lastRouteGeometryCommitAt = now;
      }
    }

    _advanceNavigationInstruction(
      current,
      movingEnough: movingEnough,
      accuracyMeters: position.accuracy,
    );

    // Quando a PlatformView nativa está em Active Guidance, o próprio Mapbox
    // detecta a saída, solicita a rota mais próxima e publica a nova geometria.
    // O detector Dart fica apenas como fallback para plataformas sem SDK nativo.
    if (_nativeGuidanceActive) {
      _resetOffRouteCandidate();
      return;
    }

    final offRouteLimit =
        math.max(30.0, math.min(65.0, position.accuracy * 2.0)).toDouble();
    final reliableGps = position.accuracy.isFinite && position.accuracy <= 35;
    final isOutsideRoute =
        snapshot.distanceToRouteMeters > offRouteLimit && reliableGps;

    if (!isOutsideRoute) {
      _resetOffRouteCandidate();
      return;
    }
    if (!movingEnough) return;

    final now = DateTime.now();
    _offRouteCandidateStartedAt ??= now;
    _offRouteCandidateStart ??= current;
    _offRouteTravelMeters += movedSinceLast;
    _offRouteSamples++;

    final candidateElapsed =
        now.difference(_offRouteCandidateStartedAt!).inMilliseconds;
    final displacement = LiveRouteTracker.distanceMeters(
      _offRouteCandidateStart!,
      current,
    );
    final refreshCooldownOk = _lastRouteRefreshAt == null ||
        now.difference(_lastRouteRefreshAt!) >= const Duration(seconds: 18);
    final confirmedDeviation = refreshCooldownOk &&
        _offRouteSamples >= 4 &&
        candidateElapsed >= 4200 &&
        _offRouteTravelMeters >= 12 &&
        displacement >= 10;

    if (confirmedDeviation) {
      _resetOffRouteCandidate(resetLastPosition: true);
      _scheduleActiveRouteRefresh();
    }
  }

  void _advanceNavigationInstruction(
    LatLng current, {
    required bool movingEnough,
    required double accuracyMeters,
  }) {
    if (activeNavigationSteps.length < 2) return;
    final nextIndex = activeNavigationStepIndex + 1;
    if (nextIndex >= activeNavigationSteps.length) return;

    final nextLocation = activeNavigationSteps[nextIndex].location.toLatLng();
    final distanceToManeuver =
        LiveRouteTracker.distanceMeters(current, nextLocation);
    final triggerRadius = math.max(
      16.0,
      math.min(30.0, accuracyMeters * 1.25),
    ).toDouble();

    if (_pendingNavigationStepIndex != nextIndex) {
      if (distanceToManeuver <= triggerRadius) {
        _pendingNavigationStepIndex = nextIndex;
        _navigationStepCommitOrigin = current;
      }
      return;
    }

    if (!movingEnough || _navigationStepCommitOrigin == null) return;
    final movedAfterManeuver = LiveRouteTracker.distanceMeters(
      _navigationStepCommitOrigin!,
      current,
    );
    if (movedAfterManeuver < 10) return;

    activeNavigationStepIndex = nextIndex;
    _pendingNavigationStepIndex = null;
    _navigationStepCommitOrigin = null;
  }

  void _resetActiveNavigationState() {
    _pendingAutomaticNavigationRideId = null;
    _nativeGuidanceActive = false;
    _nativeTelemetryFallbackActive = false;
    _nativeLocationPipelineState = _NativeLocationPipelineState.inactive;
    _nativeTelemetryWatchdog?.cancel();
    _nativeTelemetryWatchdog = null;
    _lastNativeTelemetryAt = null;
    _lastNativeTelemetryRecordedAt = null;
    _latestNativeLocation = null;
    _stopDebugNavigationMetrics();
    nativeRouteProgress = 0;
    nativeOffRoute = false;
    nativeRouteProgressStale = false;
    nativeRouteGeometryIndex = 0;
    nativeCurrentStepIndex = 0;
    nativeDistanceToNextManeuverMeters = null;
    nativeRouteProgressState = 'initialized';
    nativeArrived = false;
    currentLocationSource = 'geolocator';
    _activeRouteGeneration++;
    _activeRouteDebounce?.cancel();
    _activeRouteDebounce = null;
    _routeRefreshPending = false;
    _routeRefreshPendingForce = false;
    activeRouteLoading = false;
    activeRoutePoints = const [];
    _activeRouteGeometry = const [];
    _activeRouteCumulativeMeters = const [];
    _activeRouteIsTrusted = false;
    _activeRouteSegmentIndex = 0;
    _activeRouteProgressMeters = 0;
    _lastCommittedRouteProgressMeters = 0;
    _lastRouteGeometryCommitAt = null;
    activeRouteBearing = null;
    navigationDisplayPosition = null;
    activeNavigationSteps = const [];
    activeRouteOptions = const [];
    activeRouteOptionIndex = 0;
    _activeRouteSpeedLimitsKph = const [];
    activeNavigationStepIndex = 0;
    _pendingNavigationStepIndex = null;
    _navigationStepCommitOrigin = null;
    activeRouteDistanceKm = null;
    activeRouteDurationMin = null;
    _lastRouteRefreshAt = null;
    _routeSecondsPerMeter = 0;
    _resetOffRouteCandidate(resetLastPosition: true);
  }

  void _resetOffRouteCandidate({bool resetLastPosition = false}) {
    _offRouteSamples = 0;
    _offRouteCandidateStartedAt = null;
    _offRouteCandidateStart = null;
    _offRouteTravelMeters = 0;
    if (resetLastPosition) {
      _lastRouteSamplePosition = null;
      _lastRouteSampleAt = null;
    }
  }

  MapPoint? _activeRouteTarget(RideModel ride) {
    if (['accepted', 'driver_arriving', 'driver_arrived'].contains(ride.status)) {
      if (ride.pickupLat == null || ride.pickupLng == null) return null;
      return MapPoint(
        label: 'Buscar cliente',
        address: ride.pickupAddress ?? 'Local de partida',
        lat: ride.pickupLat!,
        lng: ride.pickupLng!,
      );
    }

    if (ride.status == 'in_progress') {
      if (ride.destinationLat == null || ride.destinationLng == null) return null;
      return MapPoint(
        label: 'Destino da corrida',
        address: ride.destinationAddress ?? 'Destino',
        lat: ride.destinationLat!,
        lng: ride.destinationLng!,
      );
    }
    return null;
  }

  static double? _routeBearingNearPosition(
    LatLng position,
    List<LatLng> points,
  ) {
    if (points.length < 2) return null;
    var nearestIndex = 0;
    var nearestDistance = double.infinity;
    for (var i = 0; i < points.length; i++) {
      final distance = _distanceMeters(position, points[i]);
      if (distance < nearestDistance) {
        nearestDistance = distance;
        nearestIndex = i;
      }
    }

    var targetIndex = nearestIndex + 1;
    while (targetIndex < points.length &&
        _distanceMeters(points[nearestIndex], points[targetIndex]) < 18) {
      targetIndex++;
    }

    if (targetIndex < points.length) {
      return _bearing(position, points[targetIndex]);
    }
    if (nearestIndex > 0) {
      return _bearing(points[nearestIndex - 1], points[nearestIndex]);
    }
    return _bearing(points.first, points[1]);
  }

  static bool _isLegacyFallbackCoordinate(double lat, double lng) {
    return (lat - LocationService.fallbackPickup.lat).abs() < .000001 &&
        (lng - LocationService.fallbackPickup.lng).abs() < .000001;
  }

  static double _distanceMeters(LatLng a, LatLng b) {
    const earthRadius = 6371000.0;
    final dLat = (b.latitude - a.latitude) * math.pi / 180;
    final dLng = (b.longitude - a.longitude) * math.pi / 180;
    final lat1 = a.latitude * math.pi / 180;
    final lat2 = b.latitude * math.pi / 180;
    final h = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1) * math.cos(lat2) * math.sin(dLng / 2) * math.sin(dLng / 2);
    return earthRadius * 2 * math.atan2(math.sqrt(h), math.sqrt(1 - h));
  }

  static double _bearing(LatLng a, LatLng b) {
    final lat1 = a.latitude * math.pi / 180;
    final lat2 = b.latitude * math.pi / 180;
    final dLng = (b.longitude - a.longitude) * math.pi / 180;
    final y = math.sin(dLng) * math.cos(lat2);
    final x = math.cos(lat1) * math.sin(lat2) -
        math.sin(lat1) * math.cos(lat2) * math.cos(dLng);
    return (math.atan2(y, x) * 180 / math.pi + 360) % 360;
  }

  void setApprovalForPreview(String status) {
    approvalStatus = status;
    notifyListeners();
  }

  @override
  void dispose() {
    _stopDebugNavigationMetrics();
    _stopLocationLoop();
    _stopOffersLoop();
    _stopOfferVisibilityCountdown(reset: true);
    _activeRouteDebounce?.cancel();
    _stopActiveRideSyncLoop();
    _offersChannel?.unsubscribe();
    _activeRideChannel?.unsubscribe();
    _operationConfigChannel?.unsubscribe();
    super.dispose();
  }
}
