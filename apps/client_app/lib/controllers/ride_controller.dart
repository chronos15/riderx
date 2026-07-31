import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:uber_client_app/core/maps/app_lat_lng.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/driver_location_model.dart';
import '../models/map_point_model.dart';
import '../models/online_driver_map_model.dart';
import '../models/ride_model.dart';
import '../models/ride_navigation_route_model.dart';
import '../models/ride_request_model.dart';
import '../services/location_service.dart';
import '../services/ride_service.dart';
import '../services/ride_tracking_activity_service.dart';
import '../services/supabase_service.dart';
import '../utils/live_route_tracker.dart';

class _ClientRouteBundle {
  final List<LatLng> points;
  final double distanceKm;
  final int durationMin;

  const _ClientRouteBundle({
    required this.points,
    required this.distanceKm,
    required this.durationMin,
  });
}

class RideController extends ChangeNotifier {
  final RideService _service = RideService();
  final LocationService _locationService = LocationService();
  RealtimeChannel? _requestChannel;
  RealtimeChannel? _rideChannel;
  RealtimeChannel? _locationChannel;
  RealtimeChannel? _driverPublicLocationChannel;
  RealtimeChannel? _navigationRouteChannel;
  RealtimeChannel? _onlineDriversChannel;
  RealtimeChannel? _fareChannel;
  Timer? _onlineDriversRefreshTimer;
  Timer? _liveRouteDebounce;
  Timer? _liveRouteRetryTimer;
  int _liveRouteGeneration = 0;
  DateTime? _lastLiveRouteRefreshAt;
  DateTime? _lastLiveRouteVisualCommitAt;
  LatLng? _lastLiveRouteProjectedPosition;
  List<LatLng> _liveRouteGeometry = const [];
  int _liveRouteCursor = 0;
  String? _liveRouteTargetKey;
  String? _trackingRideId;
  String? _trackingDriverId;
  String? _driverSelectedRouteSignature;
  String? _subscribedRequestId;
  int _liveOffRouteSamples = 0;
  DateTime? _liveOffRouteCandidateStartedAt;
  LatLng? _liveOffRouteCandidateStart;
  LatLng? _lastLiveRoutePosition;
  double _liveOffRouteTravelMeters = 0;
  double _liveRouteSecondsPerMeter = 0;
  int _fareLoadGeneration = 0;
  Timer? _searchTimer;
  Timer? _activeSyncTimer;
  Timer? _fareRefreshDebounce;

  bool loading = false;
  bool restoringActiveRide = false;
  String? error;
  int offersCount = 0;
  RideRequestModel? currentRequest;
  RideRequestModel? lastCreatedRequest;
  RideModel? currentRide;
  Map<String, dynamic>? driverData;
  Map<String, dynamic>? driverProfileData;
  Map<String, dynamic>? vehicleData;
  Map<String, dynamic>? driverCurrentRideData;
  Map<String, dynamic>? driverCurrentNavigationRouteData;
  String? restoredBoardingCode;
  List<Map<String, dynamic>> categoryOptions = const [];
  bool categoryOptionsLoading = false;
  String? categoryOptionsError;
  Map<String, dynamic> operationConfig = const {};
  bool routeServiceable = true;
  String? serviceabilityReasonCode;
  String? serviceabilityMessage;
  double? _farePickupLat;
  double? _farePickupLng;
  double? _fareDestinationLat;
  double? _fareDestinationLng;
  double? _fareDistanceKm;
  int? _fareDurationMin;
  List<OnlineDriverMapModel> nearbyOnlineDrivers = const [];
  bool nearbyDriversLoading = false;
  String? _nearbyVehicleType;
  double? _nearbyCenterLat;
  double? _nearbyCenterLng;
  double _nearbyRadiusKm = 0;

  LatLng? driverPosition;
  LatLng? _lastRawDriverPosition;
  DateTime? _lastRawDriverAt;
  DateTime? _lastRideLocationAt;
  double driverBearing = 0;
  double driverSpeedMps = 0;
  double? driverAccuracyMeters;
  DateTime? driverLocationAt;
  final ValueNotifier<DriverLocationModel?> driverTrackingTarget =
      ValueNotifier<DriverLocationModel?>(null);
  List<LatLng> liveRoutePoints = const [];
  bool liveRouteLoading = false;
  double? liveDistanceKm;
  int? liveDurationMin;

  DateTime? searchStartedAt;
  DateTime? searchExpiresAt;
  int searchElapsedSeconds = 0;
  int searchRemainingSeconds = 0;
  num searchRadiusKm = 0;
  int searchStepMinute = 0;
  int _lastAutomaticRetrySecond = -1;

  bool get hasActiveRide => currentRequest != null &&
      !['scheduled', 'completed', 'cancelled', 'expired'].contains(currentRequest!.status);

  bool get isSearchingDriver => currentRequest?.status == 'searching';

  bool get isDriverApproaching =>
      ['queued', 'accepted', 'driver_arriving', 'driver_arrived'].contains(currentRide?.status ?? currentRequest?.status);

  bool get isRideInProgress =>
      (currentRide?.status ?? currentRequest?.status) == 'in_progress';

  bool get shouldTrackDriver =>
      currentRide != null &&
      ['queued', 'accepted', 'driver_arriving', 'driver_arrived', 'in_progress'].contains(currentRide!.status);

  /// Geometria estável enviada ao Android. Só muda em rota nova/reroute;
  /// a posição Realtime segue por um canal leve separado.
  List<LatLng> get nativeTrackingRoutePoints => _liveRouteGeometry;

  LatLng? get queuedApproachWaypoint {
    if (currentRide?.status != 'queued') return null;
    final lat = num.tryParse(
      '${driverCurrentRideData?['destination_lat'] ?? ''}',
    )?.toDouble();
    final lng = num.tryParse(
      '${driverCurrentRideData?['destination_lng'] ?? ''}',
    )?.toDouble();
    return lat == null || lng == null ? null : LatLng(lat, lng);
  }

  int get searchTimeoutMinutes => _configInt('search_timeout_minutes', fallback: 1);
  int get searchTotalSeconds => math.max(1, searchTimeoutMinutes * 60);
  num get initialSearchRadiusKm => _configNum('search_radius_km', fallback: 1);
  num get searchRadiusStepKm => _configNum('search_radius_step_km', fallback: 1);
  num get maxSearchRadiusKm => _configNum('max_search_radius_km', fallback: initialSearchRadiusKm);
  double get nearbyPreviewRadiusKm => maxSearchRadiusKm.toDouble();

  double get searchProgress {
    final value = searchElapsedSeconds / searchTotalSeconds;
    if (value < 0) return 0;
    if (value > 1) return 1;
    return value;
  }

  String get searchTimerLabel {
    final seconds = searchRemainingSeconds < 0 ? 0 : searchRemainingSeconds;
    final minutes = seconds ~/ 60;
    final rest = seconds % 60;
    return '${minutes.toString().padLeft(2, '0')}:${rest.toString().padLeft(2, '0')}';
  }

  String get searchRadiusLabel => '${searchRadiusKm.toStringAsFixed(0)} km';

  String get statusLabel {
    switch (currentRide?.status ?? currentRequest?.status) {
      case 'scheduled':
        return 'Viagem agendada';
      case 'searching':
        return 'Buscando motorista';
      case 'awaiting_payment':
        return 'Aguardando pagamento';
      case 'queued':
        return 'Motorista finalizando outra viagem';
      case 'accepted':
      case 'driver_arriving':
        return 'Motorista a caminho';
      case 'driver_arrived':
        return 'Motorista chegou';
      case 'in_progress':
        return 'Corrida em andamento';
      case 'completed':
        return 'Corrida finalizada';
      case 'cancelled':
        return 'Corrida cancelada';
      case 'expired':
        return 'Busca expirada';
      default:
        return 'Pronto para viajar';
    }
  }

  Future<void> watchNearbyOnlineDrivers({
    required double centerLat,
    required double centerLng,
    required String vehicleType,
    double? radiusKm,
  }) async {
    if (currentRide != null && shouldTrackDriver) {
      stopNearbyOnlineDrivers();
      return;
    }

    final normalizedType = vehicleType == 'moto' ? 'moto' : 'car';
    final channelChanged = _nearbyVehicleType != normalizedType;
    _nearbyVehicleType = normalizedType;
    _nearbyCenterLat = centerLat;
    _nearbyCenterLng = centerLng;
    _nearbyRadiusKm = radiusKm ?? nearbyPreviewRadiusKm;

    if (channelChanged || _onlineDriversChannel == null) {
      await _onlineDriversChannel?.unsubscribe();
      _onlineDriversChannel = _service.subscribeOnlineDrivers(
        vehicleType: normalizedType,
        onChange: _upsertNearbyDriver,
        onRemove: _removeNearbyDriver,
      );
      _onlineDriversRefreshTimer?.cancel();
      _onlineDriversRefreshTimer = Timer.periodic(
        const Duration(seconds: 10),
        (_) => unawaited(refreshNearbyOnlineDrivers(silent: true)),
      );
    }

    await refreshNearbyOnlineDrivers(silent: nearbyOnlineDrivers.isNotEmpty);
  }

  Future<void> refreshNearbyOnlineDrivers({bool silent = false}) async {
    final centerLat = _nearbyCenterLat;
    final centerLng = _nearbyCenterLng;
    final type = _nearbyVehicleType;
    if (centerLat == null || centerLng == null || type == null) return;
    if (currentRide != null && shouldTrackDriver) {
      stopNearbyOnlineDrivers();
      return;
    }

    if (!silent) {
      nearbyDriversLoading = true;
      notifyListeners();
    }
    try {
      nearbyOnlineDrivers = await _service.nearbyOnlineDrivers(
        centerLat: centerLat,
        centerLng: centerLng,
        vehicleType: type,
        radiusKm: _nearbyRadiusKm,
      );
    } catch (_) {
      // O mapa continua funcional mesmo se a migration da frota ainda não foi aplicada.
    } finally {
      nearbyDriversLoading = false;
      notifyListeners();
    }
  }

  void stopNearbyOnlineDrivers({bool clear = true}) {
    _onlineDriversChannel?.unsubscribe();
    _onlineDriversChannel = null;
    _onlineDriversRefreshTimer?.cancel();
    _onlineDriversRefreshTimer = null;
    _nearbyVehicleType = null;
    _nearbyCenterLat = null;
    _nearbyCenterLng = null;
    nearbyDriversLoading = false;
    if (clear && nearbyOnlineDrivers.isNotEmpty) {
      nearbyOnlineDrivers = const [];
      notifyListeners();
    }
  }

  void _upsertNearbyDriver(OnlineDriverMapModel driver) {
    if (!_driverInsideNearbyArea(driver)) {
      _removeNearbyDriver(driver.driverId);
      return;
    }
    final list = [...nearbyOnlineDrivers];
    final index = list.indexWhere((item) => item.driverId == driver.driverId);
    if (index >= 0) {
      list[index] = driver;
    } else {
      list.add(driver);
    }
    nearbyOnlineDrivers = list;
    notifyListeners();
  }

  void _removeNearbyDriver(String driverId) {
    final next = nearbyOnlineDrivers
        .where((driver) => driver.driverId != driverId)
        .toList();
    if (next.length == nearbyOnlineDrivers.length) return;
    nearbyOnlineDrivers = next;
    notifyListeners();
  }

  bool _driverInsideNearbyArea(OnlineDriverMapModel driver) {
    final lat = _nearbyCenterLat;
    final lng = _nearbyCenterLng;
    if (lat == null || lng == null) return false;
    return _distanceMeters(
          LatLng(lat, lng),
          LatLng(driver.lat, driver.lng),
        ) <=
        _nearbyRadiusKm * 1000;
  }

  RideRequestModel _mergeRequestPreservingNewerRoute(
    RideRequestModel incoming,
  ) {
    final local = currentRequest;
    if (local == null || local.id != incoming.id) return incoming;

    final localChangedAt = local.lastRouteChangeAt;
    final incomingChangedAt = incoming.lastRouteChangeAt;
    final localRouteIsNewer = local.routeRevision > incoming.routeRevision ||
        (local.routeRevision == incoming.routeRevision &&
            localChangedAt != null &&
            (incomingChangedAt == null ||
                localChangedAt.isAfter(incomingChangedAt)));
    if (!localRouteIsNewer) return incoming;

    // Polling/Realtime podem devolver por alguns instantes a versão anterior
    // logo após uma alteração de rota. Preserva somente a rota mais nova e
    // mantém status, pagamento e demais campos vindos do servidor.
    return incoming.copyWithRouteMutation(
      pickupAddress: local.pickupAddress,
      pickupLat: local.pickupLat,
      pickupLng: local.pickupLng,
      destinationAddress: local.destinationAddress,
      destinationLat: local.destinationLat,
      destinationLng: local.destinationLng,
      estimatedDistanceKm: local.estimatedDistanceKm,
      estimatedDurationMin: local.estimatedDurationMin,
      estimatedPrice: local.estimatedPrice,
      routeRevision: local.routeRevision,
      lastRouteChangeAt: local.lastRouteChangeAt,
    );
  }

  Future<void> loadActiveRide({
    bool silent = false,
    bool discardUnpaidPrepaymentOnRestore = false,
  }) async {
    final previousRideId = currentRide?.id;
    final previousTrackingPhase = _trackingPhase(currentRide?.status);
    final previousRequestRouteRevision = currentRequest?.routeRevision ?? 0;
    final previousRideRouteRevision = currentRide?.routeRevision ?? 0;
    final previousPickupKey = _routePointKey(
      currentRide?.pickupLat ?? currentRequest?.pickupLat,
      currentRide?.pickupLng ?? currentRequest?.pickupLng,
    );
    final previousDestinationKey = _routePointKey(
      currentRide?.destinationLat ?? currentRequest?.destinationLat,
      currentRide?.destinationLng ?? currentRequest?.destinationLng,
    );
    final previousDriverRouteUpdatedAt =
        '${driverCurrentNavigationRouteData?['updated_at'] ?? ''}';

    if (!silent) {
      restoringActiveRide = true;
      error = null;
      notifyListeners();
    }

    try {
      if (operationConfig.isEmpty) {
        await loadOperationConfig(silent: true);
      }
      final response = await _service.getMyActiveRide();
      var requestData = response['ride_request'];
      final rideData = response['ride'];
      final driver = response['driver'];
      final driverProfile = response['driver_profile'];
      final vehicle = response['vehicle'];
      final driverCurrentRide = response['driver_current_ride'];
      driverCurrentRideData = driverCurrentRide is Map
          ? Map<String, dynamic>.from(driverCurrentRide)
          : null;
      final driverCurrentNavigationRoute =
          response['driver_current_navigation_route'];
      driverCurrentNavigationRouteData =
          driverCurrentNavigationRoute is Map
              ? Map<String, dynamic>.from(driverCurrentNavigationRoute)
              : null;
      final driverCurrentRouteChanged = previousDriverRouteUpdatedAt !=
          '${driverCurrentNavigationRouteData?['updated_at'] ?? ''}';

      if (discardUnpaidPrepaymentOnRestore &&
          requestData is Map &&
          requestData.isNotEmpty &&
          (rideData is! Map || rideData.isEmpty) &&
          '${requestData['status'] ?? ''}' == 'awaiting_payment' &&
          !['paid', 'approved'].contains(
            '${requestData['payment_status'] ?? ''}',
          )) {
        final requestId = '${requestData['id'] ?? ''}'.trim();
        if (requestId.isNotEmpty) {
          try {
            final result = await _service.abandonUnpaidPrepayment(
              requestId,
              method: '${requestData['payment_method'] ?? 'card'}',
            );
            if (result['abandoned'] == true || result['already_closed'] == true) {
              requestData = null;
            }
          } catch (_) {
            // Em caso de corrida aprovada durante a restauração, mantém o
            // estado para que o usuário não perca o pagamento confirmado.
          }
        }
      }

      if (requestData is Map && requestData.isNotEmpty) {
        currentRequest = _mergeRequestPreservingNewerRoute(
          RideRequestModel.fromMap(Map<String, dynamic>.from(requestData)),
        );
        offersCount = int.tryParse('${response['offers_count'] ?? 0}') ?? 0;
        _applySearchMeta(response);
        if (rideData is Map && rideData.isNotEmpty) {
          currentRide = RideModel.fromMap(Map<String, dynamic>.from(rideData));
          restoredBoardingCode = response['boarding_code']?.toString() ?? currentRide?.boardingCode;
          driverData = driver is Map ? Map<String, dynamic>.from(driver) : null;
          driverProfileData = driverProfile is Map ? Map<String, dynamic>.from(driverProfile) : null;
          vehicleData = vehicle is Map ? Map<String, dynamic>.from(vehicle) : null;
          stopNearbyOnlineDrivers();
        } else {
          currentRide = null;
        }
        _subscribeCurrentRide();
        _startActiveSyncLoop();
        final trackingChanged = previousRideId != currentRide?.id ||
            previousTrackingPhase != _trackingPhase(currentRide?.status);
        final serverRouteChanged =
            previousRequestRouteRevision != (currentRequest?.routeRevision ?? 0) ||
                previousRideRouteRevision != (currentRide?.routeRevision ?? 0) ||
                previousPickupKey != _routePointKey(
                  currentRide?.pickupLat ?? currentRequest?.pickupLat,
                  currentRide?.pickupLng ?? currentRequest?.pickupLng,
                ) ||
                previousDestinationKey != _routePointKey(
                  currentRide?.destinationLat ?? currentRequest?.destinationLat,
                  currentRide?.destinationLng ?? currentRequest?.destinationLng,
                );
        if (serverRouteChanged) _resetLiveRouteGeometry();
        unawaited(
          _syncRideTrackingActivity(force: trackingChanged || serverRouteChanged),
        );
        unawaited(
          _syncDriverTracking(
            forceRoute: trackingChanged ||
                serverRouteChanged ||
                driverCurrentRouteChanged ||
                liveRoutePoints.isEmpty,
          ),
        );
        if (currentRequest?.status == 'searching') {
          _startSearchCountdown();
          await retrySearchDrivers(silent: true);
        } else {
          _stopSearchCountdown();
        }
      } else {
        _requestChannel?.unsubscribe();
        _rideChannel?.unsubscribe();
        _requestChannel = null;
        _rideChannel = null;
        _subscribedRequestId = null;
        currentRequest = null;
        lastCreatedRequest = null;
        currentRide = null;
        driverData = null;
        driverProfileData = null;
        vehicleData = null;
        driverCurrentRideData = null;
        driverCurrentNavigationRouteData = null;
        restoredBoardingCode = null;
        offersCount = 0;
        _stopActiveSyncLoop();
        _stopSearchCountdown();
        _stopDriverTracking();
        unawaited(RideTrackingActivityService.instance.endAll());
      }
    } catch (e) {
      if (!silent) {
        error = e.toString().replaceAll('Exception:', '').trim();
      }
    } finally {
      if (!silent) {
        restoringActiveRide = false;
        notifyListeners();
      } else {
        notifyListeners();
      }
    }
  }

  Future<RideRequestModel?> requestRide({
    required String pickupAddress,
    required String destinationAddress,
    String paymentMethod = 'cash',
    String paymentTiming = 'postpaid',
    String paymentChannel = 'physical',
    String vehicleCategory = 'x_compact',
    double? pickupLat,
    double? pickupLng,
    double? destinationLat,
    double? destinationLng,
    double? estimatedDistanceKm,
    int? estimatedDurationMin,
    DateTime? scheduledFor,
    String? passengerName,
    String? passengerPhone,
  }) async {
    if (hasActiveRide && scheduledFor == null) {
      error = 'Você já possui uma corrida ativa. Continue ou cancele antes de solicitar outra.';
      notifyListeners();
      return null;
    }

    loading = true;
    error = null;
    lastCreatedRequest = null;
    notifyListeners();

    try {
      final response = await _service.requestRide(
        pickupAddress: pickupAddress,
        pickupLat: pickupLat ?? LocationService.fallbackPickup.lat,
        pickupLng: pickupLng ?? LocationService.fallbackPickup.lng,
        destinationAddress: destinationAddress,
        destinationLat: destinationLat ?? LocationService.fallbackDestination.lat,
        destinationLng: destinationLng ?? LocationService.fallbackDestination.lng,
        paymentMethod: paymentMethod,
        paymentTiming: paymentTiming,
        paymentChannel: paymentChannel,
        vehicleCategory: vehicleCategory,
        estimatedDistanceKm: estimatedDistanceKm,
        estimatedDurationMin: estimatedDurationMin,
        scheduledFor: scheduledFor,
        passengerName: passengerName,
        passengerPhone: passengerPhone,
      );

      final requestMap = Map<String, dynamic>.from(response['ride_request'] as Map);
      final created = RideRequestModel.fromMap(requestMap);
      lastCreatedRequest = created;
      offersCount = int.tryParse('${response['offers_count'] ?? 0}') ?? 0;
      _applySearchMeta(response);

      if (created.status == 'scheduled') {
        // Uma agenda futura não substitui a corrida atualmente acompanhada e
        // não abre assinaturas de tracking antes do horário programado.
        return created;
      }

      currentRequest = created;
      _subscribeCurrentRide();
      _startActiveSyncLoop();
      if (created.status == 'searching') {
        _startSearchCountdown(resetFromNow: true);
        await retrySearchDrivers(silent: true);
      } else {
        _stopSearchCountdown();
      }
      return created;
    } catch (e) {
      final message = e.toString().replaceAll('Exception:', '').trim();
      if (message.toLowerCase().contains('corrida ativa') && scheduledFor == null) {
        await loadActiveRide(silent: true);
        error = 'Restauramos sua corrida ativa. Cancele ou acompanhe a viagem antes de criar outra.';
      } else {
        error = message;
      }
      return null;
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<void> loadCategoryOptions({
    required double pickupLat,
    required double pickupLng,
    required double destinationLat,
    required double destinationLng,
    required double distanceKm,
    required int durationMin,
    bool silent = false,
  }) async {
    _farePickupLat = pickupLat;
    _farePickupLng = pickupLng;
    _fareDestinationLat = destinationLat;
    _fareDestinationLng = destinationLng;
    _fareDistanceKm = distanceKm;
    _fareDurationMin = durationMin;
    _ensureFareSubscription();
    final generation = ++_fareLoadGeneration;

    if (!silent) {
      categoryOptionsLoading = true;
      categoryOptionsError = null;
      notifyListeners();
    }

    try {
      final result = await _service.rideOptions(
        pickupLat: pickupLat,
        pickupLng: pickupLng,
        destinationLat: destinationLat,
        destinationLng: destinationLng,
        distanceKm: distanceKm,
        durationMin: durationMin,
      );
      if (generation != _fareLoadGeneration) return;
      _applyOperationConfig(result['operation_config'] is Map
          ? Map<String, dynamic>.from(result['operation_config'] as Map)
          : result['serviceability'] is Map && (result['serviceability'] as Map)['operation_config'] is Map
              ? Map<String, dynamic>.from((result['serviceability'] as Map)['operation_config'] as Map)
              : const {});
      routeServiceable = result['serviceable'] != false;
      serviceabilityReasonCode = result['reason_code']?.toString();
      serviceabilityMessage = result['message']?.toString();
      final rawOptions = result['options'];
      final options = rawOptions is List
          ? rawOptions.map((item) => Map<String, dynamic>.from(item as Map)).where((item) => '${item['code'] ?? ''}'.isNotEmpty).toList()
          : <Map<String, dynamic>>[];
      categoryOptions = options;
      categoryOptionsError = routeServiceable
          ? (options.isEmpty ? 'Nenhuma categoria está disponível para esta rota.' : null)
          : (serviceabilityMessage ?? 'Esta rota está fora da área de atendimento.');
    } catch (e) {
      if (generation != _fareLoadGeneration) return;
      categoryOptionsError = e.toString().replaceAll('Exception:', '').trim();
      if (categoryOptions.isEmpty) {
        categoryOptions = const [];
      }
    } finally {
      if (generation == _fareLoadGeneration) {
        categoryOptionsLoading = false;
        notifyListeners();
      }
    }
  }

  void clearCategoryOptions() {
    _fareLoadGeneration++;
    _fareRefreshDebounce?.cancel();
    _farePickupLat = null;
    _farePickupLng = null;
    _fareDestinationLat = null;
    _fareDestinationLng = null;
    _fareDistanceKm = null;
    _fareDurationMin = null;
    categoryOptions = const [];
    categoryOptionsLoading = false;
    categoryOptionsError = null;
    routeServiceable = true;
    serviceabilityReasonCode = null;
    serviceabilityMessage = null;
    notifyListeners();
  }

  Future<void> loadOperationConfig({
    double? lat,
    double? lng,
    bool silent = false,
  }) async {
    try {
      final config = await _service.operationConfig(lat: lat, lng: lng);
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
    operationConfig = Map<String, dynamic>.unmodifiable(config);
    if (currentRequest?.status != 'searching') {
      searchRadiusKm = initialSearchRadiusKm;
      searchRemainingSeconds = searchTotalSeconds;
    }
  }

  int _configInt(String key, {required int fallback}) =>
      int.tryParse('${operationConfig[key] ?? ''}') ?? fallback;

  num _configNum(String key, {required num fallback}) =>
      num.tryParse('${operationConfig[key] ?? ''}') ?? fallback;

  void _ensureFareSubscription() {
    _fareChannel ??= _service.subscribeFareChanges(
      onChange: _scheduleFareOptionsReload,
    );
  }

  void _scheduleFareOptionsReload() {
    _fareRefreshDebounce?.cancel();
    _fareRefreshDebounce = Timer(const Duration(milliseconds: 350), () {
      final pickupLat = _farePickupLat;
      final pickupLng = _farePickupLng;
      final destinationLat = _fareDestinationLat;
      final destinationLng = _fareDestinationLng;
      final distanceKm = _fareDistanceKm;
      final durationMin = _fareDurationMin;
      if (pickupLat == null ||
          pickupLng == null ||
          destinationLat == null ||
          destinationLng == null ||
          distanceKm == null ||
          durationMin == null) {
        return;
      }
      unawaited(loadCategoryOptions(
        pickupLat: pickupLat,
        pickupLng: pickupLng,
        destinationLat: destinationLat,
        destinationLng: destinationLng,
        distanceKm: distanceKm,
        durationMin: durationMin,
        silent: true,
      ));
    });
  }

  Future<void> retrySearchDrivers({bool silent = false}) async {
    if (currentRequest == null || currentRequest!.status != 'searching') return;

    if (!silent) {
      loading = true;
      error = null;
      notifyListeners();
    }

    try {
      final response = await _service.retrySearchDriversForActiveRide();
      _applySearchMeta(response);
      final requestData = response['ride_request'];
      final rideData = response['ride'];
      final driver = response['driver'];
      final driverProfile = response['driver_profile'];
      final vehicle = response['vehicle'];
      if (requestData is Map && requestData.isNotEmpty) {
        currentRequest = _mergeRequestPreservingNewerRoute(
          RideRequestModel.fromMap(Map<String, dynamic>.from(requestData)),
        );
        offersCount = int.tryParse('${response['offers_count'] ?? 0}') ?? offersCount;
        if (rideData is Map && rideData.isNotEmpty) {
          currentRide = RideModel.fromMap(Map<String, dynamic>.from(rideData));
          restoredBoardingCode = response['boarding_code']?.toString() ?? currentRide?.boardingCode;
          driverData = driver is Map ? Map<String, dynamic>.from(driver) : null;
          driverProfileData = driverProfile is Map ? Map<String, dynamic>.from(driverProfile) : null;
          vehicleData = vehicle is Map ? Map<String, dynamic>.from(vehicle) : null;
        }
        _subscribeCurrentRide();
        unawaited(_syncDriverTracking(forceRoute: true));
        if (currentRequest?.status == 'searching') {
          _startSearchCountdown();
        } else {
          _stopSearchCountdown();
        }
      }
    } catch (e) {
      if (!silent) {
        error = e.toString().replaceAll('Exception:', '').trim();
      }
    } finally {
      if (!silent) loading = false;
      notifyListeners();
    }
  }

  Future<void> expireActiveSearch() async {
    if (currentRequest == null || currentRequest!.status != 'searching') return;
    try {
      final response = await _service.expireMyActiveRide();
      final requestData = response['ride_request'];
      if (requestData is Map && requestData.isNotEmpty) {
        currentRequest = RideRequestModel.fromMap(Map<String, dynamic>.from(requestData));
      }
      error = 'Não encontramos motoristas disponíveis dentro do tempo de busca. Tente novamente em instantes.';
    } catch (e) {
      error = e.toString().replaceAll('Exception:', '').trim();
    } finally {
      _stopSearchCountdown();
      notifyListeners();
    }
  }

  Future<Map<String, dynamic>> cancellationOptions() async {
    if (currentRequest == null && currentRide == null) return const {};
    return _service.cancellationOptions(
      rideRequestId: currentRequest?.id,
      rideId: currentRide?.id,
    );
  }

  Future<bool> cancelCurrentRide({
    String reasonCode = 'other',
    String? reasonText = 'Cancelamento solicitado pelo cliente.',
  }) async {
    if (currentRequest == null && currentRide == null) return false;

    loading = true;
    error = null;
    notifyListeners();

    try {
      final response = await _service.cancelRideSecure(
        rideRequestId: currentRequest?.id,
        rideId: currentRide?.id,
        reasonCode: reasonCode,
        reasonText: reasonText,
      );
      _stopSearchCountdown();
      stopNearbyOnlineDrivers();
      final requestData = response['ride_request'];
      final rideData = response['ride'];
      if (requestData is Map && requestData.isNotEmpty) {
        currentRequest = RideRequestModel.fromMap(Map<String, dynamic>.from(requestData));
      }
      if (rideData is Map && rideData.isNotEmpty && rideData['id'] != null) {
        currentRide = RideModel.fromMap(Map<String, dynamic>.from(rideData));
      }
      _stopDriverTracking();
      if (currentRide?.id.isNotEmpty == true) {
        unawaited(RideTrackingActivityService.instance.end(currentRide!.id));
      }
      _stopActiveSyncLoop();
      return true;
    } catch (e) {
      error = e.toString().replaceAll('Exception:', '').trim();
      return false;
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  void resetFlow() {
    final rideId = currentRide?.id;
    stopNearbyOnlineDrivers();
    _requestChannel?.unsubscribe();
    _rideChannel?.unsubscribe();
    _locationChannel?.unsubscribe();
    _driverPublicLocationChannel?.unsubscribe();
    _navigationRouteChannel?.unsubscribe();
    _onlineDriversChannel?.unsubscribe();
    _onlineDriversRefreshTimer?.cancel();
    _requestChannel = null;
    _rideChannel = null;
    _locationChannel = null;
    _driverPublicLocationChannel = null;
    _navigationRouteChannel = null;
    _subscribedRequestId = null;
    _trackingRideId = null;
    _trackingDriverId = null;
    _liveRouteTargetKey = null;
    _stopSearchCountdown();
    _clearDriverTrackingState();
    currentRequest = null;
    lastCreatedRequest = null;
    currentRide = null;
    driverData = null;
    driverProfileData = null;
    vehicleData = null;
    restoredBoardingCode = null;
    _stopActiveSyncLoop();
    offersCount = 0;
    error = null;
    if (rideId != null && rideId.isNotEmpty) {
      unawaited(RideTrackingActivityService.instance.end(rideId));
    }
    notifyListeners();
  }

  Future<bool> dismissCompletedPayment() async {
    final rideId = currentRide?.id;
    if (rideId == null || rideId.isEmpty || currentRide?.status != 'completed') {
      error = 'Não foi possível identificar a corrida finalizada.';
      notifyListeners();
      return false;
    }

    loading = true;
    error = null;
    notifyListeners();
    try {
      await _service.dismissCompletedPayment(rideId);
      resetFlow();
      return true;
    } catch (exception) {
      error = exception.toString().replaceAll('Exception:', '').trim();
      return false;
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  void _applySearchMeta(Map<String, dynamic> response) {
    DateTime? parseDate(dynamic value) {
      if (value == null) return null;
      return DateTime.tryParse(value.toString())?.toLocal();
    }

    final responseConfig = response['operation_config'];
    if (responseConfig is Map) {
      _applyOperationConfig(Map<String, dynamic>.from(responseConfig));
    } else if (currentRequest?.operationSnapshot is Map) {
      _applyOperationConfig(Map<String, dynamic>.from(currentRequest!.operationSnapshot!));
    }

    searchStartedAt = parseDate(response['search_started_at']) ?? searchStartedAt ?? currentRequest?.createdAt?.toLocal();
    searchExpiresAt = parseDate(response['search_expires_at']) ?? searchExpiresAt;

    final radius = num.tryParse('${response['search_radius_km'] ?? response['radius_km'] ?? ''}');
    if (radius != null) searchRadiusKm = radius;

    final elapsed = int.tryParse('${response['search_elapsed_seconds'] ?? ''}');
    final remaining = int.tryParse('${response['search_remaining_seconds'] ?? ''}');

    if (elapsed != null) searchElapsedSeconds = elapsed;
    if (remaining != null) searchRemainingSeconds = remaining;

    if (searchStartedAt != null && elapsed == null) {
      final diff = DateTime.now().difference(searchStartedAt!).inSeconds;
      searchElapsedSeconds = diff < 0 ? 0 : diff;
    }
    if (searchExpiresAt != null && remaining == null) {
      final diff = searchExpiresAt!.difference(DateTime.now()).inSeconds;
      searchRemainingSeconds = diff < 0 ? 0 : diff;
    }

    searchStepMinute = searchElapsedSeconds ~/ 60;
    final localRadius = initialSearchRadiusKm + (searchStepMinute * searchRadiusStepKm);
    searchRadiusKm = math.min(localRadius, maxSearchRadiusKm);
  }

  void _startSearchCountdown({bool resetFromNow = false}) {
    if (currentRequest?.status != 'searching') return;

    if (resetFromNow || searchStartedAt == null) {
      searchStartedAt = currentRequest?.createdAt?.toLocal() ?? DateTime.now();
    }
    searchExpiresAt ??= searchStartedAt!.add(Duration(minutes: searchTimeoutMinutes));
    _syncSearchTime();

    _searchTimer?.cancel();
    _searchTimer = Timer.periodic(const Duration(seconds: 1), (_) => _tickSearch());
  }

  void _tickSearch() {
    if (currentRequest?.status != 'searching') {
      _stopSearchCountdown();
      return;
    }

    final beforeMinute = searchStepMinute;
    _syncSearchTime();
    notifyListeners();

    if (searchRemainingSeconds <= 0) {
      expireActiveSearch();
      return;
    }

    final shouldRetryByMinute = searchStepMinute > beforeMinute;
    final shouldRetryByPolling = searchElapsedSeconds > 0 && searchElapsedSeconds % 10 == 0 && _lastAutomaticRetrySecond != searchElapsedSeconds;

    if (!loading && (shouldRetryByMinute || shouldRetryByPolling)) {
      _lastAutomaticRetrySecond = searchElapsedSeconds;
      retrySearchDrivers(silent: true);
    }
  }

  void _syncSearchTime() {
    final start = searchStartedAt ?? currentRequest?.createdAt?.toLocal() ?? DateTime.now();
    final expires = searchExpiresAt ?? start.add(Duration(minutes: searchTimeoutMinutes));
    searchStartedAt = start;
    searchExpiresAt = expires;

    final elapsed = DateTime.now().difference(start).inSeconds;
    final remaining = expires.difference(DateTime.now()).inSeconds;
    searchElapsedSeconds = elapsed < 0 ? 0 : elapsed;
    searchRemainingSeconds = remaining < 0 ? 0 : remaining;
    searchStepMinute = searchElapsedSeconds ~/ 60;
    final radius = initialSearchRadiusKm + (searchStepMinute * searchRadiusStepKm);
    searchRadiusKm = math.min(radius, maxSearchRadiusKm);
  }

  void _stopSearchCountdown() {
    _searchTimer?.cancel();
    _searchTimer = null;
    searchElapsedSeconds = 0;
    searchRemainingSeconds = searchTotalSeconds;
    searchRadiusKm = initialSearchRadiusKm;
    searchStepMinute = 0;
    _lastAutomaticRetrySecond = -1;
    searchStartedAt = null;
    searchExpiresAt = null;
  }

  void _subscribeCurrentRide() {
    final id = currentRequest?.id;
    if (id == null || id.isEmpty) return;
    if (_subscribedRequestId == id &&
        _requestChannel != null &&
        _rideChannel != null) {
      return;
    }

    _requestChannel?.unsubscribe();
    _rideChannel?.unsubscribe();
    _subscribedRequestId = id;

    _requestChannel = _service.subscribeRideRequest(
      rideRequestId: id,
      onChange: (rideRequest) {
        final previousStatus = currentRequest?.status;
        final previousRouteRevision = currentRequest?.routeRevision ?? 0;
        final previousPickupKey = _routePointKey(
          currentRequest?.pickupLat,
          currentRequest?.pickupLng,
        );
        final previousDestinationKey = _routePointKey(
          currentRequest?.destinationLat,
          currentRequest?.destinationLng,
        );
        final previousRouteChangedAt = currentRequest?.lastRouteChangeAt;
        final effectiveRequest =
            _mergeRequestPreservingNewerRoute(rideRequest);
        currentRequest = effectiveRequest;
        final routeChanged =
            effectiveRequest.routeRevision != previousRouteRevision ||
                previousPickupKey != _routePointKey(
                  effectiveRequest.pickupLat,
                  effectiveRequest.pickupLng,
                ) ||
                previousDestinationKey != _routePointKey(
                  effectiveRequest.destinationLat,
                  effectiveRequest.destinationLng,
                ) ||
                previousRouteChangedAt != effectiveRequest.lastRouteChangeAt;
        if (routeChanged) _resetLiveRouteGeometry();
        if (effectiveRequest.status == 'searching') {
          _startSearchCountdown();
          if (previousStatus == 'awaiting_payment') {
            unawaited(retrySearchDrivers(silent: true));
          }
        } else {
          _stopSearchCountdown();
        }
        unawaited(
          _syncDriverTracking(
            forceRoute: routeChanged || liveRoutePoints.isEmpty,
          ),
        );
        notifyListeners();
      },
    );

    _rideChannel = _service.subscribeRideByRequest(
      rideRequestId: id,
      onChange: (ride) {
        final previousStatus = currentRide?.status;
        final previousRouteRevision = currentRide?.routeRevision ?? 0;
        final previousPickupKey = _routePointKey(
          currentRide?.pickupLat,
          currentRide?.pickupLng,
        );
        final previousDestinationKey = _routePointKey(
          currentRide?.destinationLat,
          currentRide?.destinationLng,
        );
        final previousRouteChangedAt = currentRide?.lastRouteChangeAt;
        final previousPhase = _trackingPhase(previousStatus);
        currentRide = ride;
        final phaseChanged = previousPhase != _trackingPhase(ride.status);
        final routeChanged = ride.routeRevision != previousRouteRevision ||
            previousPickupKey != _routePointKey(ride.pickupLat, ride.pickupLng) ||
            previousDestinationKey !=
                _routePointKey(ride.destinationLat, ride.destinationLng) ||
            previousRouteChangedAt != ride.lastRouteChangeAt;
        if (routeChanged) _resetLiveRouteGeometry();
        if (['queued', 'accepted', 'driver_arriving', 'driver_arrived', 'in_progress'].contains(ride.status)) {
          stopNearbyOnlineDrivers();
        }
        if (['queued', 'accepted', 'driver_arriving', 'driver_arrived', 'in_progress', 'completed', 'cancelled'].contains(ride.status)) {
          _stopSearchCountdown();
        }
        if (['completed', 'cancelled'].contains(ride.status)) {
          _stopActiveSyncLoop();
        }
        unawaited(_syncRideTrackingActivity(force: phaseChanged));
        unawaited(
          _syncDriverTracking(
            forceRoute:
                phaseChanged || routeChanged || liveRoutePoints.isEmpty,
          ),
        );
        notifyListeners();
      },
    );
  }

  Future<void> _syncDriverTracking({bool forceRoute = false}) async {
    final ride = currentRide;
    if (ride == null || !shouldTrackDriver) {
      _stopDriverTracking();
      return;
    }

    final phase = _trackingPhase(ride.status);
    final target = _trackingTarget(ride);
    final targetKey = '${ride.id}:${phase ?? 'none'}:${ride.routeRevision}:'
        '${target == null ? 'none' : '${target.lat.toStringAsFixed(6)},${target.lng.toStringAsFixed(6)}'}';
    final routeTargetChanged = _liveRouteTargetKey != targetKey;
    if (routeTargetChanged) {
      _liveRouteTargetKey = targetKey;
      _resetLiveRouteGeometry();
      forceRoute = true;
    }

    final trackingChanged =
        _trackingRideId != ride.id || _trackingDriverId != ride.driverId;
    if (trackingChanged) {
      await _locationChannel?.unsubscribe();
      await _driverPublicLocationChannel?.unsubscribe();
      _trackingRideId = ride.id;
      _trackingDriverId = ride.driverId;

      _locationChannel = _service.subscribeRideLocations(
        rideId: ride.id,
        onChange: (location) {
          unawaited(_handleDriverLocation(location));
        },
      );
      _driverPublicLocationChannel =
          _service.subscribeDriverPublicLocation(
        driverId: ride.driverId,
        onChange: (location) {
          unawaited(
            _handleDriverLocation(
              location,
              publicFallback: true,
            ),
          );
        },
      );
      await _navigationRouteChannel?.unsubscribe();
      _navigationRouteChannel = _service.subscribeRideNavigationRoute(
        rideId: ride.id,
        onChange: _applyDriverSelectedNavigationRoute,
      );
    }

    try {
      final sharedRoute = await _service.latestRideNavigationRoute(ride.id);
      if (sharedRoute != null) {
        _applyDriverSelectedNavigationRoute(sharedRoute);
      }

      final latest = await Future.wait<DriverLocationModel?>([
        _service.latestRideLocation(ride.id),
        _service.latestDriverPublicLocation(ride.driverId),
      ]);
      final latestRide = latest[0];
      final latestPublic = latest[1];
      final rideAt = latestRide?.effectiveAt;
      final publicAt = latestPublic?.effectiveAt;
      final usePublic = latestPublic != null &&
          (latestRide == null ||
              (publicAt != null &&
                  (rideAt == null ||
                      publicAt.isAfter(
                        rideAt.add(const Duration(seconds: 3)),
                      ))));

      final selected = usePublic ? latestPublic : latestRide;
      if (selected != null) {
        await _handleDriverLocation(
          selected,
          publicFallback: usePublic,
          forceRoute:
              forceRoute || routeTargetChanged || liveRoutePoints.isEmpty,
        );
      }
    } catch (_) {
      // As duas streams Realtime continuam sendo a fonte principal.
    }

    if ((forceRoute || routeTargetChanged || liveRoutePoints.isEmpty) &&
        driverPosition != null) {
      _scheduleLiveRouteRefresh(force: true);
    }
  }

  Future<void> _handleDriverLocation(
    DriverLocationModel location, {
    bool forceRoute = false,
    bool publicFallback = false,
  }) async {
    final next = LatLng(location.lat, location.lng);
    final previousRaw = _lastRawDriverPosition;
    final effectiveAt = location.effectiveAt ?? DateTime.now();

    if (publicFallback &&
        _lastRideLocationAt != null &&
        !effectiveAt.isAfter(
          _lastRideLocationAt!.add(const Duration(seconds: 3)),
        )) {
      return;
    }

    if (_lastRawDriverAt != null && !effectiveAt.isAfter(_lastRawDriverAt!)) {
      // Realtime pode entregar o mesmo registro pelas streams pública e da
      // corrida. Consumir timestamps iguais reabria a animação nativa e gerava
      // pequenos pulos mesmo sem uma nova posição confirmada.
      return;
    }
    if ((location.accuracyMeters ?? 0) > 90 && previousRaw != null) return;

    final movedMeters = previousRaw == null
        ? double.infinity
        : _distanceMeters(previousRaw, next);
    if (previousRaw != null && _lastRawDriverAt != null) {
      final elapsed = effectiveAt.difference(_lastRawDriverAt!).inMilliseconds;
      if (elapsed > 0 && movedMeters / (elapsed / 1000) > 75) return;
    }

    final hadDriverPosition = driverPosition != null;
    final previousDistanceBucket = _distanceDisplayBucket(liveDistanceKm);
    final previousDuration = liveDurationMin;

    driverSpeedMps = math.max(0.0, location.speedMps ?? 0).toDouble();
    driverAccuracyMeters = location.accuracyMeters;
    final reportedBearing = location.bearing;
    final hasReliableHeading = reportedBearing != null &&
        reportedBearing.isFinite &&
        (driverSpeedMps >= .8 || movedMeters >= 2.5);

    if (hasReliableHeading) {
      driverBearing = LiveRouteTracker.interpolateBearing(
        driverBearing,
        reportedBearing,
        previousRaw == null ? 1 : .34,
      );
    } else if (previousRaw != null && movedMeters >= 2.2) {
      driverBearing = LiveRouteTracker.interpolateBearing(
        driverBearing,
        _bearing(previousRaw, next),
        .30,
      );
    }

    _lastRawDriverPosition = next;
    _lastRawDriverAt = effectiveAt;
    if (!publicFallback) {
      _lastRideLocationAt = effectiveAt;
    }
    driverPosition = next;
    driverLocationAt = effectiveAt;

    _advanceLiveRoute(location);

    final visualTarget = driverPosition ?? next;
    driverTrackingTarget.value = DriverLocationModel(
      lat: visualTarget.latitude,
      lng: visualTarget.longitude,
      bearing: driverBearing,
      speedMps: driverSpeedMps,
      accuracyMeters: driverAccuracyMeters,
      recordedAt: effectiveAt,
    );

    final metricsChanged =
        previousDistanceBucket != _distanceDisplayBucket(liveDistanceKm) ||
            previousDuration != liveDurationMin;
    if (!hadDriverPosition || forceRoute || metricsChanged) {
      notifyListeners();
      if (metricsChanged) unawaited(_syncRideTrackingActivity());
    }

    if (forceRoute || _liveRouteGeometry.length < 2) {
      _scheduleLiveRouteRefresh(force: true);
    }
  }

  void _applyDriverSelectedNavigationRoute(
    RideNavigationRouteModel route,
  ) {
    final ride = currentRide;
    if (ride == null || ride.id != route.rideId || !shouldTrackDriver) return;

    final expectedHeadingToPickup =
        ['accepted', 'driver_arriving', 'driver_arrived'].contains(ride.status);
    if (route.headingToPickup != expectedHeadingToPickup) return;

    final lastRouteChangeAt = ride.lastRouteChangeAt ??
        currentRequest?.lastRouteChangeAt;
    if (lastRouteChangeAt != null &&
        (route.updatedAt == null ||
            route.updatedAt!.isBefore(lastRouteChangeAt))) {
      return;
    }

    final points = route.decodePoints();
    if (points.length < 2 || !_routeEndsAtCurrentTarget(points)) return;
    final signature = '${route.routeId ?? ''}:${route.encodedPolyline.hashCode}';
    if (signature == _driverSelectedRouteSignature) return;

    _driverSelectedRouteSignature = signature;
    _liveRouteGeneration++;
    _liveRouteDebounce?.cancel();
    _liveRouteRetryTimer?.cancel();
    _liveRouteDebounce = null;
    _liveRouteRetryTimer = null;
    _liveRouteGeometry = List<LatLng>.unmodifiable(points);
    _liveRouteCursor = 0;
    liveRoutePoints = List<LatLng>.unmodifiable(points);
    liveDistanceKm = route.distanceMeters == null
        ? null
        : route.distanceMeters! / 1000;
    liveDurationMin = route.durationSeconds == null
        ? null
        : math.max(1, (route.durationSeconds! / 60).ceil());
    _lastLiveRouteRefreshAt = DateTime.now();
    _lastLiveRouteVisualCommitAt = null;
    _lastLiveRouteProjectedPosition = null;
    _resetLiveOffRouteCandidate(resetLastPosition: true);

    final routeMeters = route.distanceMeters ??
        LiveRouteTracker.polylineLengthMeters(_liveRouteGeometry);
    if (routeMeters > 0 && route.durationSeconds != null) {
      _liveRouteSecondsPerMeter = route.durationSeconds! / routeMeters;
    }

    final current = driverPosition;
    if (current != null) {
      final snapshot = LiveRouteTracker.advance(
        position: current,
        route: _liveRouteGeometry,
        startSegmentIndex: 0,
        maxForwardSearchMeters: 1800,
        snapThresholdMeters: 58,
        movementBearing: driverBearing,
        bearingPenaltyMeters: 30,
      );
      if (snapshot != null && snapshot.distanceToRouteMeters <= 58) {
        driverPosition = snapshot.projectedPosition;
        _liveRouteCursor = snapshot.segmentIndex;
        liveRoutePoints =
            List<LatLng>.unmodifiable(snapshot.remainingPoints);
        liveDistanceKm = snapshot.remainingDistanceMeters / 1000;
        driverBearing = LiveRouteTracker.interpolateBearing(
          driverBearing,
          snapshot.bearing,
          .34,
        );
        _lastLiveRouteProjectedPosition = snapshot.projectedPosition;
        _lastLiveRouteVisualCommitAt = DateTime.now();
      }
    }

    liveRouteLoading = false;
    unawaited(_syncRideTrackingActivity(force: true));
    notifyListeners();
  }

  bool _routeEndsAtCurrentTarget(List<LatLng> points) {
    final ride = currentRide;
    if (ride == null || points.isEmpty) return false;
    final target = _trackingTarget(ride);
    if (target == null) return false;
    final endpoint = points.last;
    final tolerance = ride.status == 'queued' ? 240.0 : 140.0;
    return _distanceMeters(
          endpoint,
          LatLng(target.lat, target.lng),
        ) <=
        tolerance;
  }

  Future<void> applyRouteMutationChange(
    Map<String, dynamic> change,
  ) async {
    if (change.isEmpty) {
      await refreshRouteAfterMutation();
      return;
    }

    double? number(String key) {
      final value = change[key];
      if (value is num) return value.toDouble();
      return double.tryParse('${value ?? ''}');
    }

    final pickupLat = number('new_pickup_lat');
    final pickupLng = number('new_pickup_lng');
    final destinationLat = number('new_destination_lat');
    final destinationLng = number('new_destination_lng');
    final distanceKm = number('new_distance_km');
    final durationMin = int.tryParse('${change['new_duration_min'] ?? ''}');
    final newPrice = number('new_price');
    final changedAt = DateTime.tryParse(
      '${change['applied_at'] ?? change['updated_at'] ?? DateTime.now().toUtc().toIso8601String()}',
    )?.toLocal();
    final nextRevision = math.max(
      currentRequest?.routeRevision ?? 0,
      currentRide?.routeRevision ?? 0,
    ) + 1;

    currentRequest = currentRequest?.copyWithRouteMutation(
      pickupAddress: change['new_pickup_address']?.toString(),
      pickupLat: pickupLat,
      pickupLng: pickupLng,
      destinationAddress: change['new_destination_address']?.toString(),
      destinationLat: destinationLat,
      destinationLng: destinationLng,
      estimatedDistanceKm: distanceKm,
      estimatedDurationMin: durationMin,
      estimatedPrice: newPrice,
      routeRevision: nextRevision,
      lastRouteChangeAt: changedAt,
    );
    currentRide = currentRide?.copyWithRouteMutation(
      pickupAddress: change['new_pickup_address']?.toString(),
      pickupLat: pickupLat,
      pickupLng: pickupLng,
      destinationAddress: change['new_destination_address']?.toString(),
      destinationLat: destinationLat,
      destinationLng: destinationLng,
      distanceKm: distanceKm,
      durationMin: durationMin,
      finalPrice: newPrice,
      routeRevision: nextRevision,
      lastRouteChangeAt: changedAt,
    );

    final geometry = change['route_geometry'];
    final geometryPoints = <LatLng>[];
    if (geometry is List) {
      for (final coordinate in geometry) {
        if (coordinate is! List || coordinate.length < 2) continue;
        final lng = coordinate[0] is num
            ? (coordinate[0] as num).toDouble()
            : double.tryParse('${coordinate[0]}');
        final lat = coordinate[1] is num
            ? (coordinate[1] as num).toDouble()
            : double.tryParse('${coordinate[1]}');
        if (lat == null || lng == null || !lat.isFinite || !lng.isFinite) {
          continue;
        }
        geometryPoints.add(LatLng(lat, lng));
      }
    }

    await refreshRouteAfterMutation(routeGeometry: geometryPoints);
  }

  Future<void> refreshRouteAfterMutation({
    List<LatLng> routeGeometry = const <LatLng>[],
  }) async {
    final ride = currentRide;
    if (ride == null || !shouldTrackDriver) return;
    final target = _trackingTarget(ride);
    final phase = _trackingPhase(ride.status);
    if (target == null) return;

    _liveRouteTargetKey = '${ride.id}:${phase ?? 'none'}:${ride.routeRevision}:'
        '${target.lat.toStringAsFixed(6)},${target.lng.toStringAsFixed(6)}';
    _resetLiveRouteGeometry();

    // A Edge Function devolve a geometria Mapbox já calculada. Durante a
    // corrida, recorta essa geometria a partir da posição visual do motorista
    // e a publica imediatamente. Isso evita depender de uma leitura RPC
    // eventualmente atrasada ou do próximo reroute enviado pelo app motorista.
    if (routeGeometry.length >= 2 && driverPosition != null) {
      final snapshot = LiveRouteTracker.advance(
        position: driverPosition!,
        route: routeGeometry,
        startSegmentIndex: 0,
        maxForwardSearchMeters: 5000,
        snapThresholdMeters: 180,
        movementBearing: driverBearing,
        bearingPenaltyMeters: 18,
      );
      final immediate = snapshot != null &&
              snapshot.distanceToRouteMeters <= 180
          ? snapshot.remainingPoints
          : const <LatLng>[];
      if (immediate.length >= 2 && _routeEndsAtCurrentTarget(immediate)) {
        _liveRouteGeometry = immediate;
        liveRoutePoints = immediate;
        _liveRouteCursor = 0;
        liveDistanceKm = _polylineDistanceMeters(immediate) / 1000;
        liveDurationMin = math.max(
          1,
          ((liveDistanceKm ?? 0) / 35 * 60).ceil(),
        );
        _lastLiveRouteRefreshAt = DateTime.now();
        _lastLiveRouteVisualCommitAt = DateTime.now();
      }
    }
    notifyListeners();

    // Primeiro tenta a rota compartilhada pelo motorista, mas somente se o
    // endpoint coincidir com o destino recém-aplicado. Caso contrário, a rota
    // do cliente é calculada imediatamente, sem aguardar um novo reroute.
    try {
      final shared = await _service.latestRideNavigationRoute(ride.id);
      if (shared != null) _applyDriverSelectedNavigationRoute(shared);
    } catch (_) {}
    if (_driverSelectedRouteSignature == null && driverPosition != null) {
      await _refreshLiveRoute();
    }
  }

  void _scheduleLiveRouteRefresh({bool force = false}) {
    if (!shouldTrackDriver || driverPosition == null) return;
    if (_driverSelectedRouteSignature != null) return;
    if (liveRouteLoading) {
      if (force) _scheduleLiveRouteRetry(const Duration(milliseconds: 500));
      return;
    }
    if (!force &&
        _lastLiveRouteRefreshAt != null &&
        DateTime.now().difference(_lastLiveRouteRefreshAt!) <
            const Duration(seconds: 10)) {
      return;
    }

    _liveRouteDebounce?.cancel();
    _liveRouteDebounce = Timer(
      Duration(milliseconds: force ? 80 : 850),
      () => unawaited(_refreshLiveRoute()),
    );
  }

  void _scheduleLiveRouteRetry([
    Duration delay = const Duration(seconds: 2),
  ]) {
    if (_liveRouteRetryTimer?.isActive == true) return;
    _liveRouteRetryTimer = Timer(delay, () {
      if (shouldTrackDriver && driverPosition != null) {
        _scheduleLiveRouteRefresh(force: true);
      }
    });
  }

  Future<_ClientRouteBundle> _buildSingleDriverRoute({
    required LatLng driver,
    required MapPoint target,
  }) async {
    final route = await _locationService.buildSmartRoute(
      pickup: MapPoint(
        label: 'Motorista',
        address: 'Localização atual do motorista',
        lat: driver.latitude,
        lng: driver.longitude,
      ),
      destination: target,
      originBearing: driverBearing,
      allowLocalFallback: false,
    );
    return _ClientRouteBundle(
      points: route.points.map((point) => point.toLatLng()).toList(),
      distanceKm: route.distanceKm,
      durationMin: route.durationMin,
    );
  }

  Future<_ClientRouteBundle> _buildQueuedDriverRoute({
    required LatLng driver,
    required MapPoint finalTarget,
  }) async {
    final current = driverCurrentRideData;
    final currentStatus = '${current?['status'] ?? ''}';
    final pickupLat = num.tryParse('${current?['pickup_lat'] ?? ''}')?.toDouble();
    final pickupLng = num.tryParse('${current?['pickup_lng'] ?? ''}')?.toDouble();
    final endLat = num.tryParse('${current?['destination_lat'] ?? ''}')?.toDouble();
    final endLng = num.tryParse('${current?['destination_lng'] ?? ''}')?.toDouble();
    if (endLat == null || endLng == null) {
      return _buildSingleDriverRoute(driver: driver, target: finalTarget);
    }

    final currentPickup = pickupLat == null || pickupLng == null
        ? null
        : MapPoint(
            label: 'Embarque atual',
            address: 'Embarque da viagem em andamento',
            lat: pickupLat,
            lng: pickupLng,
          );
    final currentDestination = MapPoint(
      label: 'Fim da viagem atual',
      address: 'Ponto intermediário antes do seu embarque',
      lat: endLat,
      lng: endLng,
    );

    final combined = <LatLng>[];
    double distanceKm = 0;
    int durationMin = 0;
    MapPoint origin = MapPoint(
      label: 'Motorista',
      address: 'Localização atual do motorista',
      lat: driver.latitude,
      lng: driver.longitude,
    );
    final remainingStops = <MapPoint>[];

    RideNavigationRouteModel? selectedCurrentRoute;
    final selectedMap = driverCurrentNavigationRouteData;
    if (selectedMap != null) {
      try {
        selectedCurrentRoute = RideNavigationRouteModel.fromMap(selectedMap);
      } catch (_) {
        selectedCurrentRoute = null;
      }
    }
    final exactRoute = selectedCurrentRoute;
    final selectedPoints = exactRoute?.decodePoints() ?? const <LatLng>[];
    final selectedMatchesPhase = exactRoute != null &&
        (exactRoute.headingToPickup
            ? ['accepted', 'driver_arriving', 'driver_arrived']
                .contains(currentStatus)
            : currentStatus == 'in_progress');

    if (exactRoute != null &&
        selectedPoints.length >= 2 &&
        selectedMatchesPhase) {
      var remainingSelectedPoints = selectedPoints;
      var remainingSelectedMeters = exactRoute.distanceMeters ??
          _polylineDistanceMeters(selectedPoints);
      var remainingSelectedSeconds = exactRoute.durationSeconds;
      final selectedSnapshot = LiveRouteTracker.advance(
        position: driver,
        route: selectedPoints,
        startSegmentIndex: 0,
        maxForwardSearchMeters: 2500,
        snapThresholdMeters: 90,
        movementBearing: driverBearing,
        bearingPenaltyMeters: 25,
      );
      if (selectedSnapshot != null &&
          selectedSnapshot.distanceToRouteMeters <= 90) {
        remainingSelectedPoints = selectedSnapshot.remainingPoints;
        final originalMeters = math.max(
          1.0,
          exactRoute.distanceMeters ?? _polylineDistanceMeters(selectedPoints),
        ).toDouble();
        remainingSelectedMeters = selectedSnapshot.remainingDistanceMeters;
        if (remainingSelectedSeconds != null) {
          remainingSelectedSeconds = remainingSelectedSeconds *
              (remainingSelectedMeters / originalMeters).clamp(0.0, 1.0);
        }
      }

      combined.addAll(remainingSelectedPoints);
      distanceKm += remainingSelectedMeters / 1000;
      durationMin += remainingSelectedSeconds == null
          ? math.max(1, (remainingSelectedMeters / 1000 / 35 * 60).ceil())
          : math.max(1, (remainingSelectedSeconds / 60).ceil());

      if (exactRoute.headingToPickup && currentPickup != null) {
        origin = currentPickup;
        remainingStops.add(currentDestination);
      } else {
        origin = currentDestination;
      }
      remainingStops.add(finalTarget);
    } else {
      if (['accepted', 'driver_arriving', 'driver_arrived']
              .contains(currentStatus) &&
          currentPickup != null) {
        remainingStops.add(currentPickup);
      }
      remainingStops
        ..add(currentDestination)
        ..add(finalTarget);
    }

    for (var index = 0; index < remainingStops.length; index++) {
      final route = await _locationService.buildSmartRoute(
        pickup: origin,
        destination: remainingStops[index],
        originBearing: combined.isEmpty && index == 0 ? driverBearing : null,
        allowLocalFallback: false,
      );
      final leg = route.points.map((point) => point.toLatLng()).toList();
      if (leg.length < 2) throw StateError('Trecho viário incompleto.');
      if (combined.isEmpty) {
        combined.addAll(leg);
      } else {
        combined.addAll(leg.skip(1));
      }
      distanceKm += route.distanceKm;
      durationMin += route.durationMin;
      origin = remainingStops[index];
    }

    return _ClientRouteBundle(
      points: combined,
      distanceKm: distanceKm,
      durationMin: durationMin,
    );
  }

  double _polylineDistanceMeters(List<LatLng> points) {
    var total = 0.0;
    for (var index = 1; index < points.length; index++) {
      total += LiveRouteTracker.distanceMeters(points[index - 1], points[index]);
    }
    return total;
  }

  Future<void> _refreshLiveRoute() async {
    if (_driverSelectedRouteSignature != null) return;
    final ride = currentRide;
    final driver = driverPosition;
    if (ride == null ||
        driver == null ||
        !shouldTrackDriver ||
        liveRouteLoading) {
      return;
    }

    final target = _trackingTarget(ride);
    final phase = _trackingPhase(ride.status);
    final targetKey = '${ride.id}:${phase ?? 'none'}:${ride.routeRevision}:'
        '${target == null ? 'none' : '${target.lat.toStringAsFixed(6)},${target.lng.toStringAsFixed(6)}'}';
    if (target == null || targetKey != _liveRouteTargetKey) return;

    final generation = ++_liveRouteGeneration;
    liveRouteLoading = true;
    notifyListeners();

    try {
      final routeResult = ride.status == 'queued'
          ? await _buildQueuedDriverRoute(
              driver: driver,
              finalTarget: target,
            )
          : await _buildSingleDriverRoute(
              driver: driver,
              target: target,
            );

      if (generation != _liveRouteGeneration ||
          currentRide?.id != ride.id ||
          _liveRouteTargetKey != targetKey) {
        return;
      }

      final points = routeResult.points;
      if (points.length < 2) {
        throw StateError('A rota retornada não possui geometria suficiente.');
      }

      _liveRouteGeometry = List<LatLng>.unmodifiable(points);
      _liveRouteCursor = 0;
      liveRoutePoints = List<LatLng>.unmodifiable(points);
      liveDistanceKm = routeResult.distanceKm;
      liveDurationMin = routeResult.durationMin;
      _lastLiveRouteRefreshAt = DateTime.now();
      _lastLiveRouteVisualCommitAt = null;
      _lastLiveRouteProjectedPosition = null;
      _liveRouteRetryTimer?.cancel();
      _liveRouteRetryTimer = null;
      _resetLiveOffRouteCandidate(resetLastPosition: true);

      final routeMeters =
          math.max(1.0, routeResult.distanceKm * 1000).toDouble();
      _liveRouteSecondsPerMeter =
          math.max(1, routeResult.durationMin * 60).toDouble() / routeMeters;

      final initialSnapshot = LiveRouteTracker.advance(
        position: driver,
        route: _liveRouteGeometry,
        startSegmentIndex: 0,
        maxForwardSearchMeters: 1100,
        snapThresholdMeters: 46,
        movementBearing: driverBearing,
        bearingPenaltyMeters: 34,
      );
      if (initialSnapshot != null &&
          initialSnapshot.distanceToRouteMeters <= 46) {
        driverPosition = initialSnapshot.projectedPosition;
        driverBearing = LiveRouteTracker.interpolateBearing(
          driverBearing,
          initialSnapshot.bearing,
          .34,
        );
        _liveRouteCursor = initialSnapshot.segmentIndex;
        liveRoutePoints =
            List<LatLng>.unmodifiable(initialSnapshot.remainingPoints);
        liveDistanceKm = initialSnapshot.remainingDistanceMeters / 1000;
        _lastLiveRouteProjectedPosition =
            initialSnapshot.projectedPosition;
        _lastLiveRouteVisualCommitAt = DateTime.now();
      }

      unawaited(_syncRideTrackingActivity());
    } catch (_) {
      if (generation != _liveRouteGeneration) return;
      // Não desenha uma reta artificial entre motorista e destino. Mantém a
      // última geometria válida e tenta novamente sem piscar o mapa.
      _scheduleLiveRouteRetry();
    } finally {
      if (generation == _liveRouteGeneration) {
        liveRouteLoading = false;
        notifyListeners();
      }
    }
  }

  void _advanceLiveRoute(DriverLocationModel location) {
    final rawDriver = driverPosition;
    if (rawDriver == null || _liveRouteGeometry.length < 2) return;

    final previousRoutePosition = _lastLiveRoutePosition;
    final movedSinceLast = previousRoutePosition == null
        ? 0.0
        : LiveRouteTracker.distanceMeters(
            previousRoutePosition,
            rawDriver,
          );
    _lastLiveRoutePosition = rawDriver;

    final movingEnough =
        driverSpeedMps >= .75 || movedSinceLast >= 1.5;
    final accuracy = location.accuracyMeters ?? 20;
    final snapThreshold =
        math.max(22.0, math.min(46.0, accuracy * 1.5)).toDouble();

    final snapshot = LiveRouteTracker.advance(
      position: rawDriver,
      route: _liveRouteGeometry,
      startSegmentIndex: math.max(0, _liveRouteCursor - 2).toInt(),
      maxForwardSearchMeters: 1100,
      snapThresholdMeters: snapThreshold,
      movementBearing: movingEnough ? driverBearing : null,
      bearingPenaltyMeters: 34,
    );
    if (snapshot == null) return;

    final onRoute = snapshot.distanceToRouteMeters <= snapThreshold;
    if (onRoute) {
      driverPosition = snapshot.projectedPosition;
      if (movingEnough) {
        _liveRouteCursor = math
            .max(_liveRouteCursor, snapshot.segmentIndex)
            .toInt();
        driverBearing = LiveRouteTracker.interpolateBearing(
          driverBearing,
          snapshot.bearing,
          .24,
        );

        final now = DateTime.now();
        final movedVisual = _lastLiveRouteProjectedPosition == null
            ? double.infinity
            : LiveRouteTracker.distanceMeters(
                _lastLiveRouteProjectedPosition!,
                snapshot.projectedPosition,
              );
        final elapsed = _lastLiveRouteVisualCommitAt == null
            ? 9999
            : now
                .difference(_lastLiveRouteVisualCommitAt!)
                .inMilliseconds;

        if (movedVisual >= 1.4 || elapsed >= 260) {
          liveRoutePoints =
              List<LatLng>.unmodifiable(snapshot.remainingPoints);
          liveDistanceKm = snapshot.remainingDistanceMeters / 1000;
          if (_liveRouteSecondsPerMeter > 0) {
            liveDurationMin = math.max(
              1,
              (snapshot.remainingDistanceMeters *
                      _liveRouteSecondsPerMeter /
                      60)
                  .ceil(),
            );
          }
          _lastLiveRouteProjectedPosition = snapshot.projectedPosition;
          _lastLiveRouteVisualCommitAt = now;
        }
      }
    }

    final offRouteLimit =
        math.max(34.0, math.min(66.0, accuracy * 2.2)).toDouble();
    final reliableGps = accuracy <= 38;
    final isOutsideRoute =
        snapshot.distanceToRouteMeters > offRouteLimit && reliableGps;

    if (!isOutsideRoute) {
      _resetLiveOffRouteCandidate();
      return;
    }
    if (!movingEnough) return;

    final now = DateTime.now();
    _liveOffRouteCandidateStartedAt ??= now;
    _liveOffRouteCandidateStart ??= rawDriver;
    _liveOffRouteTravelMeters += movedSinceLast;
    _liveOffRouteSamples++;

    final candidateElapsed =
        now.difference(_liveOffRouteCandidateStartedAt!).inMilliseconds;
    final displacement = LiveRouteTracker.distanceMeters(
      _liveOffRouteCandidateStart!,
      rawDriver,
    );

    final confirmedDeviation = _liveOffRouteSamples >= 5 &&
        candidateElapsed >= 5500 &&
        _liveOffRouteTravelMeters >= 10 &&
        displacement >= 8;

    if (confirmedDeviation) {
      _resetLiveOffRouteCandidate(resetLastPosition: true);
      _scheduleLiveRouteRefresh();
    }
  }

  void _resetLiveOffRouteCandidate({bool resetLastPosition = false}) {
    _liveOffRouteSamples = 0;
    _liveOffRouteCandidateStartedAt = null;
    _liveOffRouteCandidateStart = null;
    _liveOffRouteTravelMeters = 0;

    if (resetLastPosition) {
      _lastLiveRoutePosition = null;
    }
  }

  String? _trackingPhase(String? status) {
    if (status == 'queued') return 'queued-approach';
    if (['accepted', 'driver_arriving', 'driver_arrived'].contains(status)) {
      return 'pickup';
    }
    if (status == 'in_progress') return 'destination';
    return null;
  }

  void _resetLiveRouteGeometry() {
    _liveRouteGeneration++;
    _driverSelectedRouteSignature = null;
    _liveRouteDebounce?.cancel();
    _liveRouteRetryTimer?.cancel();
    _liveRouteDebounce = null;
    _liveRouteRetryTimer = null;
    _liveRouteGeometry = const [];
    _liveRouteCursor = 0;
    liveRouteLoading = false;
    liveRoutePoints = const [];
    liveDistanceKm = null;
    liveDurationMin = null;
    _lastLiveRouteRefreshAt = null;
    _lastLiveRouteVisualCommitAt = null;
    _lastLiveRouteProjectedPosition = null;
    _liveRouteSecondsPerMeter = 0;
    _resetLiveOffRouteCandidate(resetLastPosition: true);
  }

  MapPoint? _trackingTarget(RideModel ride) {
    if (ride.status == 'queued') {
      if (ride.pickupLat == null || ride.pickupLng == null) return null;
      return MapPoint(
        label: 'Seu embarque',
        address: ride.pickupAddress ?? 'Origem',
        lat: ride.pickupLat!,
        lng: ride.pickupLng!,
      );
    }
    if (['accepted', 'driver_arriving', 'driver_arrived'].contains(ride.status)) {
      if (ride.pickupLat == null || ride.pickupLng == null) return null;
      return MapPoint(
        label: 'Local de partida',
        address: ride.pickupAddress ?? 'Origem',
        lat: ride.pickupLat!,
        lng: ride.pickupLng!,
      );
    }

    if (ride.status == 'in_progress') {
      if (ride.destinationLat == null || ride.destinationLng == null) return null;
      return MapPoint(
        label: 'Destino',
        address: ride.destinationAddress ?? 'Destino',
        lat: ride.destinationLat!,
        lng: ride.destinationLng!,
      );
    }
    return null;
  }

  Future<void> _syncRideTrackingActivity({bool force = false}) async {
    final ride = currentRide;
    if (ride == null) return;

    final profile = driverProfileData ?? const <String, dynamic>{};
    final vehicle = vehicleData ?? const <String, dynamic>{};
    final vehicleLabel = [vehicle['color'], vehicle['brand'], vehicle['model']]
        .where((value) => value != null && value.toString().trim().isNotEmpty)
        .map((value) => value.toString().trim())
        .join(' ');

    await RideTrackingActivityService.instance.sync(
      rideId: ride.id,
      status: ride.status,
      driverName: profile['name']?.toString() ?? '',
      plate: vehicle['plate']?.toString() ?? '',
      vehicleLabel: vehicleLabel,
      etaMinutes: liveDurationMin,
      remainingDistanceKm: liveDistanceKm,
      driverAvatarUrl: profile['avatar_url']?.toString(),
      vehiclePhotoUrl: vehicle['photo_url']?.toString(),
      force: force,
    );
  }

  void _stopDriverTracking() {
    _locationChannel?.unsubscribe();
    _driverPublicLocationChannel?.unsubscribe();
    _navigationRouteChannel?.unsubscribe();
    _locationChannel = null;
    _driverPublicLocationChannel = null;
    _navigationRouteChannel = null;
    _trackingRideId = null;
    _trackingDriverId = null;
    _liveRouteTargetKey = null;
    _clearDriverTrackingState();
  }

  void _clearDriverTrackingState() {
    _resetLiveRouteGeometry();
    driverPosition = null;
    _lastRawDriverPosition = null;
    _lastRawDriverAt = null;
    _lastRideLocationAt = null;
    driverBearing = 0;
    driverSpeedMps = 0;
    driverAccuracyMeters = null;
    driverLocationAt = null;
    driverTrackingTarget.value = null;
    liveRouteLoading = false;
  }

  static String _routePointKey(double? lat, double? lng) {
    if (lat == null || lng == null || !lat.isFinite || !lng.isFinite) {
      return 'none';
    }
    return '${lat.toStringAsFixed(6)},${lng.toStringAsFixed(6)}';
  }

  static int? _distanceDisplayBucket(double? distanceKm) {
    if (distanceKm == null || !distanceKm.isFinite) return null;
    return (math.max(0.0, distanceKm) * 10).floor();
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

  String? get boardingCode => currentRide?.boardingCode ?? restoredBoardingCode;

  void _startActiveSyncLoop() {
    _activeSyncTimer?.cancel();
    _activeSyncTimer = Timer.periodic(const Duration(seconds: 12), (_) async {
      if (!hasActiveRide || loading || restoringActiveRide) return;
      try {
        await loadActiveRide(silent: true);
      } catch (_) {
        // Realtime é a fonte principal; o polling recupera conexões interrompidas.
      }
    });
  }

  void _stopActiveSyncLoop() {
    _activeSyncTimer?.cancel();
    _activeSyncTimer = null;
  }

  @override
  void dispose() {
    _stopSearchCountdown();
    _requestChannel?.unsubscribe();
    _rideChannel?.unsubscribe();
    _locationChannel?.unsubscribe();
    _driverPublicLocationChannel?.unsubscribe();
    _navigationRouteChannel?.unsubscribe();
    _onlineDriversChannel?.unsubscribe();
    _fareChannel?.unsubscribe();
    _onlineDriversRefreshTimer?.cancel();
    _fareRefreshDebounce?.cancel();
    _liveRouteDebounce?.cancel();
    _liveRouteRetryTimer?.cancel();
    _stopActiveSyncLoop();
    SupabaseService.client.removeAllChannels();
    driverTrackingTarget.dispose();
    super.dispose();
  }
}
