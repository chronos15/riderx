import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:live_activities/live_activities.dart';

/// Mantém o acompanhamento da chegada visível fora do app.
///
/// Android: RemoteViews persistente e expansível.
/// iOS 16.1+: Live Activity na tela bloqueada e Dynamic Island.
class RideTrackingActivityService {
  RideTrackingActivityService._();

  static final instance = RideTrackingActivityService._();
  static const _appGroupId = 'group.io.ridex.uberClientApp';
  static const _activityTag = 'rider_x_pickup';

  final LiveActivities _activities = LiveActivities();
  final Map<String, double> _initialDistanceKm = {};
  final Map<String, int> _initialEtaMinutes = {};
  bool _initialized = false;
  bool _available = false;
  DateTime? _lastUpdateAt;
  String? _lastSignature;

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    try {
      await _activities.init(
        appGroupId: _appGroupId,
        urlScheme: 'riderx',
        requestAndroidNotificationPermission: false,
      );
      _available = await _activities.areActivitiesSupported();
    } catch (error) {
      _available = false;
      debugPrint('Acompanhamento Rider X indisponível: $error');
    }
  }

  Future<void> sync({
    required String rideId,
    required String status,
    required String driverName,
    required String plate,
    required String vehicleLabel,
    int? etaMinutes,
    double? remainingDistanceKm,
    String? driverAvatarUrl,
    String? vehiclePhotoUrl,
    bool force = false,
  }) async {
    if (!_initialized) await initialize();
    if (!_available || rideId.isEmpty) return;
    try {
      if (!await _activities.areActivitiesEnabled()) return;
    } catch (_) {
      return;
    }

    if (['in_progress', 'completed', 'cancelled', 'expired'].contains(status)) {
      await end(rideId);
      return;
    }
    if (!['queued', 'accepted', 'driver_arriving', 'driver_arrived'].contains(status)) return;

    final arrived = status == 'driver_arrived';
    final safeEta = arrived ? 0 : math.max(1, etaMinutes ?? 1).toInt();
    final safeDistance = math.max(0, remainingDistanceKm ?? 0).toDouble();
    final initialDistance = _initialDistanceKm.update(
      rideId,
      (value) => safeDistance > value ? safeDistance : value,
      ifAbsent: () => math.max(safeDistance, .1).toDouble(),
    );
    final initialEta = _initialEtaMinutes.update(
      rideId,
      (value) => safeEta > value ? safeEta : value,
      ifAbsent: () => math.max(safeEta, 1).toInt(),
    );

    final distanceProgress = safeDistance > 0
        ? 1 - (safeDistance / initialDistance)
        : 1 - (safeEta / initialEta);
    final progress = arrived
        ? 100
        : (distanceProgress.clamp(0.03, .96) * 100).round();
    final etaEnd = DateTime.now().add(Duration(minutes: safeEta));
    final normalizedPlate = plate.trim().toUpperCase();
    final normalizedVehicle = vehicleLabel.trim();
    final signature = [rideId, status, safeEta, safeDistance.toStringAsFixed(1), progress].join(':');
    final tooSoon = _lastUpdateAt != null &&
        DateTime.now().difference(_lastUpdateAt!) < const Duration(seconds: 8);
    if (!force && (tooSoon || signature == _lastSignature)) return;

    final data = <String, dynamic>{
      'brand': 'Rider X',
      'rideId': rideId,
      'status': status,
      'headline': arrived
          ? 'Seu motorista chegou'
          : status == 'queued'
              ? 'Motorista disponível em $safeEta min'
              : 'Chegada em $safeEta min',
      'driverName': driverName.trim().isEmpty ? 'Motorista Rider X' : driverName.trim(),
      'plate': normalizedPlate,
      'vehicle': normalizedVehicle,
      'vehicleLine': [normalizedPlate, normalizedVehicle]
          .where((value) => value.isNotEmpty)
          .join('  •  '),
      'etaMinutes': safeEta,
      'etaEndEpochMs': etaEnd.millisecondsSinceEpoch,
      'distanceKm': safeDistance.toStringAsFixed(1),
      'progress': progress,
      'driverAvatarUrl': driverAvatarUrl?.trim() ?? '',
      'vehiclePhotoUrl': vehiclePhotoUrl?.trim() ?? '',
      'deepLink': 'riderx://ride/$rideId',
    };

    try {
      await _activities.createOrUpdateActivity(
        rideId,
        data,
        activityTag: _activityTag,
        removeWhenAppIsKilled: false,
        iOSEnableRemoteUpdates: false,
        staleIn: Duration(minutes: math.max(safeEta + 10, 15).toInt()),
      );
      _lastUpdateAt = DateTime.now();
      _lastSignature = signature;
    } catch (error) {
      debugPrint('Falha ao atualizar acompanhamento Rider X: $error');
    }
  }

  Future<void> end(String rideId) async {
    if (!_initialized) await initialize();
    if (!_available || rideId.isEmpty) return;
    try {
      await _activities.endActivity(rideId, activityTag: _activityTag);
    } catch (error) {
      debugPrint('Falha ao encerrar acompanhamento Rider X: $error');
    } finally {
      _initialDistanceKm.remove(rideId);
      _initialEtaMinutes.remove(rideId);
      _lastSignature = null;
    }
  }

  Future<void> endAll() async {
    if (!_initialized) await initialize();
    if (!_available) return;
    try {
      await _activities.endAllActivities();
    } catch (error) {
      debugPrint('Falha ao limpar acompanhamentos Rider X: $error');
    }
    _initialDistanceKm.clear();
    _initialEtaMinutes.clear();
    _lastSignature = null;
  }
}
