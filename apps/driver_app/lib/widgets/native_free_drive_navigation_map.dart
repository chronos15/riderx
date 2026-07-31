import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/maps/app_lat_lng.dart';
import '../models/map_point_model.dart';
import 'map_models.dart';

/// Superfície Android nativa baseada no mesmo pipeline do Free Drive.
///
/// Somente o mapa é nativo. Banner, botões, NAV/TOP, 2D/3D e bottom sheet
/// permanecem na árvore Flutter da tela principal do motorista.
class NativeFreeDriveNavigationMap extends StatefulWidget {
  static const viewType = 'riderx/embedded_free_drive_navigation';

  final LatLng? currentPosition;
  final LatLng? destination;
  final List<LatLng> routePoints;
  final List<MapRouteOption> alternativeRoutes;
  final String? selectedRouteId;
  final bool showRoute;
  final bool navigationMode;
  final bool followVehicle;
  final double navigationZoom;
  final bool is3D;
  final bool liveNavigation;
  final double bottomPadding;
  final LatLng? vehiclePosition;
  final double? vehicleBearing;
  final ValueChanged<LatLng>? onMapTap;
  final VoidCallback? onUserCameraInteraction;
  final ValueChanged<String>? onRouteSelected;
  final ValueChanged<NativeNavigationRouteUpdate>? onNativeRouteUpdated;
  final ValueChanged<NativeNavigationTelemetry>? onNativeNavigationTelemetry;
  final ValueChanged<bool>? onNativeGuidanceStateChanged;
  final String? rideId;
  final bool headingToPickup;
  final String? supabaseUrl;
  final String? supabaseAnonKey;
  final String? supabaseAccessToken;

  const NativeFreeDriveNavigationMap({
    super.key,
    this.currentPosition,
    this.destination,
    this.routePoints = const [],
    this.alternativeRoutes = const [],
    this.selectedRouteId,
    this.showRoute = false,
    this.navigationMode = true,
    this.followVehicle = true,
    this.navigationZoom = 18.65,
    this.is3D = true,
    this.liveNavigation = false,
    this.bottomPadding = 185,
    this.vehiclePosition,
    this.vehicleBearing,
    this.onMapTap,
    this.onUserCameraInteraction,
    this.onRouteSelected,
    this.onNativeRouteUpdated,
    this.onNativeNavigationTelemetry,
    this.onNativeGuidanceStateChanged,
    this.rideId,
    this.headingToPickup = false,
    this.supabaseUrl,
    this.supabaseAnonKey,
    this.supabaseAccessToken,
  });

  static bool get isSupported => !kIsWeb && Platform.isAndroid;

  @override
  State<NativeFreeDriveNavigationMap> createState() =>
      _NativeFreeDriveNavigationMapState();
}

class _NativeFreeDriveNavigationMapState
    extends State<NativeFreeDriveNavigationMap> {
  MethodChannel? _channel;
  Timer? _loadingWatchdog;
  String? _sentSignature;
  String? _cachedPayloadSignature;
  Map<String, Object?>? _cachedPayload;
  bool _mapReady = false;
  String? _mapError;

  @override
  void dispose() {
    widget.onNativeGuidanceStateChanged?.call(false);
    _loadingWatchdog?.cancel();
    _channel?.setMethodCallHandler(null);
    super.dispose();
  }

  void _armLoadingWatchdog() {
    _loadingWatchdog?.cancel();
    _loadingWatchdog = Timer(const Duration(seconds: 20), () async {
      if (!mounted || _mapReady || _mapError != null) return;

      final channel = _channel;
      if (channel != null) {
        await _readNativeState(channel);
      }
      if (!mounted || _mapReady || _mapError != null) return;

      setState(() {
        _mapError =
            'A navegação nativa não concluiu a inicialização. Feche e abra '
            'novamente a tela da corrida.';
      });
    });
  }

  @override
  void didUpdateWidget(covariant NativeFreeDriveNavigationMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sendUpdateIfNeeded();
  }

  @override
  Widget build(BuildContext context) {
    final creationParams = _payloadForCurrentState(context);
    final dark = Theme.of(context).brightness == Brightness.dark;

    return Stack(
      fit: StackFit.expand,
      children: [
        AndroidView(
          viewType: NativeFreeDriveNavigationMap.viewType,
          creationParams: creationParams,
          creationParamsCodec: const StandardMessageCodec(),
          onPlatformViewCreated: (viewId) {
            final channel = MethodChannel(
              'riderx/embedded_free_drive_map_$viewId',
            );
            _channel = channel;
            _sentSignature = _signature(context);
            channel.setMethodCallHandler(_handleNativeEvent);
            _armLoadingWatchdog();
            unawaited(_readNativeState(channel));
          },
          gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
            Factory<EagerGestureRecognizer>(EagerGestureRecognizer.new),
          },
        ),
        if (!_mapReady)
          Positioned.fill(
            child: IgnorePointer(
              child: ColoredBox(
                color: dark ? const Color(0xFF12161C) : const Color(0xFFEFF3F8),
                child: Center(
                  child: _mapError == null
                      ? const Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 30,
                              height: 30,
                              child: CircularProgressIndicator(strokeWidth: 2.4),
                            ),
                            SizedBox(height: 12),
                            Text('Carregando navegação...'),
                          ],
                        )
                      : Padding(
                          padding: const EdgeInsets.all(28),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.map_outlined, size: 32),
                              const SizedBox(height: 10),
                              Text(
                                _mapError!,
                                textAlign: TextAlign.center,
                              ),
                            ],
                          ),
                        ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _readNativeState(MethodChannel channel) async {
    try {
      final state = await channel.invokeMapMethod<String, dynamic>('getState');
      if (!mounted || channel != _channel || state == null) return;
      setState(() {
        _mapReady = state['ready'] == true;
        _mapError = state['error']?.toString();
      });
    } catch (_) {
      // O evento mapReady será enviado assim que o estilo terminar de carregar.
    }
  }

  Future<void> _handleNativeEvent(MethodCall call) async {
    switch (call.method) {
      case 'mapLoading':
        _armLoadingWatchdog();
        if (mounted) {
          setState(() {
            _mapReady = false;
            _mapError = null;
          });
        }
        return;
      case 'mapReady':
        _loadingWatchdog?.cancel();
        if (mounted) {
          setState(() {
            _mapReady = true;
            _mapError = null;
          });
        }
        return;
      case 'mapError':
        _loadingWatchdog?.cancel();
        if (mounted) {
          setState(() {
            _mapReady = false;
            _mapError = call.arguments?.toString() ??
                'Não foi possível carregar o mapa Mapbox.';
          });
        }
        return;
      case 'nativeGuidanceState':
        final active = call.arguments == true ||
            (call.arguments is Map && (call.arguments as Map)['active'] == true);
        widget.onNativeGuidanceStateChanged?.call(active);
        return;
      case 'nativeNavigationTelemetry':
        final raw = call.arguments;
        if (raw is Map) {
          double number(String key, [double fallback = 0]) {
            final value = raw[key];
            return value is num && value.isFinite ? value.toDouble() : fallback;
          }

          final latitude = number('latitude', double.nan);
          final longitude = number('longitude', double.nan);
          final timestampValue = raw['timestamp'];
          final timestampMillis = timestampValue is num
              ? timestampValue.toInt()
              : int.tryParse(timestampValue?.toString() ?? '');
          if (latitude.isFinite &&
              longitude.isFinite &&
              latitude >= -90 &&
              latitude <= 90 &&
              longitude >= -180 &&
              longitude <= 180 &&
              timestampMillis != null &&
              timestampMillis > 0) {
            widget.onNativeNavigationTelemetry?.call(
              NativeNavigationTelemetry(
                latitude: latitude,
                longitude: longitude,
                bearing: number('bearing'),
                speedMps: number('speed'),
                accuracyMeters: number('accuracy'),
                altitudeMeters: number('altitude'),
                remainingDistanceMeters:
                    number('remainingDistanceMeters'),
                remainingDurationSeconds:
                    number('remainingDurationSeconds'),
                routeProgress:
                    number('routeProgress').clamp(0.0, 1.0).toDouble(),
                offRoute: raw['offRoute'] == true,
                isEnhancedLocation: raw['isEnhancedLocation'] != false,
                routeProgressStale: raw['routeProgressStale'] == true,
                routeGeometryIndex:
                    (raw['routeGeometryIndex'] as num?)?.toInt() ?? 0,
                currentStepIndex:
                    (raw['currentStepIndex'] as num?)?.toInt() ?? 0,
                distanceToNextManeuverMeters:
                    number('distanceToNextManeuverMeters'),
                routeProgressState:
                    raw['routeProgressState']?.toString() ?? 'initialized',
                arrived: raw['arrived'] == true,
                recordedAt: DateTime.fromMillisecondsSinceEpoch(
                  timestampMillis,
                  isUtc: true,
                ).toLocal(),
              ),
            );
          }
        }
        return;
      case 'nativeRouteUpdated':
        final raw = call.arguments;
        if (raw is Map) {
          final routeId = raw['routeId']?.toString() ?? '';
          final rawPoints = raw['points'];
          final points = <LatLng>[];
          if (rawPoints is List) {
            for (final item in rawPoints) {
              if (item is! Map) continue;
              final lat = (item['lat'] as num?)?.toDouble();
              final lng = (item['lng'] as num?)?.toDouble();
              if (lat != null && lng != null) points.add(LatLng(lat, lng));
            }
          }
          final navigationSteps = <NavigationStepModel>[];
          final rawSteps = raw['navigationSteps'];
          if (rawSteps is List) {
            for (final item in rawSteps) {
              if (item is! Map) continue;
              final rawLocation = item['location'];
              if (rawLocation is! Map) continue;
              final lat = (rawLocation['lat'] as num?)?.toDouble();
              final lng = (rawLocation['lng'] as num?)?.toDouble();
              if (lat == null || lng == null) continue;
              navigationSteps.add(
                NavigationStepModel(
                  name: item['name']?.toString() ?? '',
                  reference: item['reference']?.toString() ?? '',
                  destinations: item['destinations']?.toString() ?? '',
                  maneuverType:
                      item['maneuverType']?.toString() ?? 'continue',
                  maneuverModifier:
                      item['maneuverModifier']?.toString() ?? 'straight',
                  instruction: item['instruction']?.toString() ?? '',
                  distanceMeters:
                      (item['distanceMeters'] as num?)?.toDouble() ?? 0,
                  durationSeconds:
                      (item['durationSeconds'] as num?)?.toDouble() ?? 0,
                  bearingBefore:
                      (item['bearingBefore'] as num?)?.toDouble() ?? 0,
                  bearingAfter:
                      (item['bearingAfter'] as num?)?.toDouble() ?? 0,
                  location: MapPoint(
                    label: item['name']?.toString() ?? '',
                    address: item['instruction']?.toString() ?? '',
                    lat: lat,
                    lng: lng,
                  ),
                ),
              );
            }
          }
          if (routeId.isNotEmpty && points.length >= 2) {
            widget.onNativeRouteUpdated?.call(
              NativeNavigationRouteUpdate(
                routeId: routeId,
                points: List<LatLng>.unmodifiable(points),
                distanceKm:
                    ((raw['distanceMeters'] as num?)?.toDouble() ?? 0) / 1000,
                durationMin:
                    (((raw['durationSeconds'] as num?)?.toDouble() ?? 0) / 60)
                        .ceil()
                        .clamp(1, 100000)
                        .toInt(),
                rerouted: raw['rerouted'] == true,
                navigationSteps:
                    List<NavigationStepModel>.unmodifiable(navigationSteps),
              ),
            );
          }
        }
        return;
      case 'routeSelected':
        final id = call.arguments?.toString();
        if (id != null && id.isNotEmpty) widget.onRouteSelected?.call(id);
        return;
      case 'mapTap':
        final map = call.arguments;
        if (map is Map) {
          final lat = (map['lat'] as num?)?.toDouble();
          final lng = (map['lng'] as num?)?.toDouble();
          if (lat != null && lng != null) {
            widget.onMapTap?.call(LatLng(lat, lng));
          }
        }
        return;
      case 'cameraDetached':
        widget.onUserCameraInteraction?.call();
        return;
    }
  }

  void _sendUpdateIfNeeded() {
    final channel = _channel;
    if (channel == null || !mounted) return;
    final signature = _signature(context);
    if (signature == _sentSignature) return;
    _sentSignature = signature;
    final payload = _payload(context);
    _cachedPayloadSignature = signature;
    _cachedPayload = payload;
    unawaited(channel.invokeMethod<void>('update', payload));
  }

  Map<String, Object?> _payloadForCurrentState(BuildContext context) {
    final signature = _signature(context);
    if (_cachedPayload == null || _cachedPayloadSignature != signature) {
      _cachedPayloadSignature = signature;
      _cachedPayload = _payload(context);
    }
    return _cachedPayload!;
  }

  Map<String, Object?> _payload(BuildContext context) => <String, Object?>{
        'darkTheme': Theme.of(context).brightness == Brightness.dark,
        'currentPosition': _point(widget.currentPosition),
        'vehiclePosition': _point(widget.vehiclePosition),
        'destination': _point(widget.destination),
        'bearing': widget.vehicleBearing ?? 0,
        'routePoints': widget.routePoints.map(_pointRequired).toList(growable: false),
        'alternativeRoutes': widget.alternativeRoutes
            .map(
              (route) => <String, Object?>{
                'id': route.id,
                'points': route.points.map(_pointRequired).toList(growable: false),
              },
            )
            .toList(growable: false),
        'selectedRouteId': widget.selectedRouteId,
        'showRoute': widget.showRoute,
        'navigationMode': widget.navigationMode,
        'followVehicle': widget.followVehicle,
        'navigationZoom': widget.navigationZoom,
        'is3D': widget.is3D,
        'liveNavigation': widget.liveNavigation,
        'bottomPadding': widget.bottomPadding,
        'rideId': widget.rideId,
        'headingToPickup': widget.headingToPickup,
        'supabaseUrl': widget.supabaseUrl,
        'supabaseAnonKey': widget.supabaseAnonKey,
        'supabaseAccessToken': widget.supabaseAccessToken,
      };

  String _signature(BuildContext context) {
    final buffer = StringBuffer()
      ..write(Theme.of(context).brightness.name)
      ..write('|')
      ..write(widget.navigationMode)
      ..write('|')
      ..write(widget.followVehicle)
      ..write('|')
      ..write(widget.navigationZoom.toStringAsFixed(2))
      ..write('|')
      ..write(widget.is3D)
      ..write('|')
      ..write(widget.liveNavigation)
      ..write('|')
      ..write(widget.bottomPadding.toStringAsFixed(1))
      ..write('|')
      ..write(widget.showRoute)
      ..write('|')
      ..write(widget.selectedRouteId ?? '')
      ..write('|')
      ..write(widget.rideId ?? '')
      ..write('|')
      ..write(widget.headingToPickup)
      ..write('|')
      ..write(widget.supabaseAccessToken?.hashCode ?? 0)
      ..write('|');

    // A assinatura é calculada em todo rebuild do pai. Percorrer centenas de
    // coordenadas e serializá-las várias vezes por segundo concorria com a
    // PlatformView. As listas de rota são imutáveis; comprimento e amostras
    // de início/meio/fim detectam os commits sem custo proporcional à rota.
    void addPoints(List<LatLng> points) {
      buffer
        ..write(points.length)
        ..write(':');
      if (points.isEmpty) return;
      final indexes = <int>{0, points.length ~/ 2, points.length - 1};
      for (final index in indexes) {
        final point = points[index];
        buffer
          ..write(point.latitude.toStringAsFixed(5))
          ..write(',')
          ..write(point.longitude.toStringAsFixed(5))
          ..write(';');
      }
    }

    addPoints(widget.routePoints);
    for (final route in widget.alternativeRoutes) {
      buffer
        ..write('|')
        ..write(route.id)
        ..write('=');
      addPoints(route.points);
    }
    final destination = widget.destination;
    if (destination != null) {
      buffer
        ..write('|d=')
        ..write(destination.latitude.toStringAsFixed(5))
        ..write(',')
        ..write(destination.longitude.toStringAsFixed(5));
    }
    return buffer.toString();
  }

  static Map<String, double>? _point(LatLng? point) =>
      point == null ? null : _pointRequired(point);

  static Map<String, double> _pointRequired(LatLng point) => <String, double>{
        'lat': point.latitude,
        'lng': point.longitude,
      };

}
