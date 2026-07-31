import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/maps/app_lat_lng.dart';
import '../models/driver_location_model.dart';

class NativeDriverTrackingMapController {
  _NativeDriverTrackingMapState? _state;

  Future<void> recenter() async {
    await _state?._invoke('recenter');
  }

  bool get isReady => _state?._mapReady ?? false;

  void _attach(_NativeDriverTrackingMapState state) => _state = state;

  void _detach(_NativeDriverTrackingMapState state) {
    if (identical(_state, state)) _state = null;
  }
}

/// Mapa Android nativo do cliente durante a corrida.
///
/// O Flutter envia somente um novo alvo por atualização Realtime. A duração,
/// projeção sobre a rota, keypoints, bearing e animação do puck são resolvidos
/// inteiramente no Kotlin. Configuração/rota usam uma chamada separada e não
/// são reenviadas em cada posição.
class NativeDriverTrackingMap extends StatefulWidget {
  static const viewType = 'riderx/client_driver_tracking_map';

  final NativeDriverTrackingMapController controller;
  final LatLng? currentPosition;
  final LatLng? destination;
  final LatLng? intermediateStop;
  final List<LatLng> routePoints;
  final bool showRoute;
  final LatLng? driverPosition;
  final double driverBearing;
  final double driverSpeedMps;
  final double? driverAccuracyMeters;
  final DateTime? driverLocationAt;
  final ValueListenable<DriverLocationModel?>? driverLocationListenable;
  final bool is3D;
  final double bottomPadding;
  final double navigationZoom;
  final VoidCallback? onUserCameraInteraction;

  const NativeDriverTrackingMap({
    super.key,
    required this.controller,
    this.currentPosition,
    this.destination,
    this.intermediateStop,
    this.routePoints = const [],
    this.showRoute = false,
    this.driverPosition,
    this.driverBearing = 0,
    this.driverSpeedMps = 0,
    this.driverAccuracyMeters,
    this.driverLocationAt,
    this.driverLocationListenable,
    this.is3D = true,
    this.bottomPadding = 250,
    this.navigationZoom = 16.65,
    this.onUserCameraInteraction,
  });

  static bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  State<NativeDriverTrackingMap> createState() =>
      _NativeDriverTrackingMapState();
}

class _NativeDriverTrackingMapState extends State<NativeDriverTrackingMap> {
  MethodChannel? _channel;
  Timer? _loadingWatchdog;
  String? _sentConfigurationSignature;
  String? _sentLocationSignature;
  bool _mapReady = false;
  String? _mapError;

  @override
  void initState() {
    super.initState();
    widget.controller._attach(this);
    widget.driverLocationListenable?.addListener(_onDriverLocationChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _sendConfigurationIfNeeded();
    });
  }

  @override
  void didUpdateWidget(covariant NativeDriverTrackingMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller._detach(this);
      widget.controller._attach(this);
    }
    if (!identical(
      oldWidget.driverLocationListenable,
      widget.driverLocationListenable,
    )) {
      oldWidget.driverLocationListenable
          ?.removeListener(_onDriverLocationChanged);
      widget.driverLocationListenable?.addListener(_onDriverLocationChanged);
      _sentLocationSignature = null;
    }
    _sendConfigurationIfNeeded();
    _sendDriverLocationIfNeeded();
  }

  @override
  void dispose() {
    widget.controller._detach(this);
    widget.driverLocationListenable?.removeListener(_onDriverLocationChanged);
    _loadingWatchdog?.cancel();
    _channel?.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final creationParams = _creationPayload(context);
    final dark = Theme.of(context).brightness == Brightness.dark;

    return Stack(
      fit: StackFit.expand,
      children: [
        AndroidView(
          viewType: NativeDriverTrackingMap.viewType,
          creationParams: creationParams,
          creationParamsCodec: const StandardMessageCodec(),
          onPlatformViewCreated: (viewId) {
            final channel = MethodChannel(
              'riderx/client_driver_tracking_map_$viewId',
            );
            _channel = channel;
            _sentConfigurationSignature = _configurationSignature(context);
            _sentLocationSignature = _locationSignature(_currentLocation());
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
                color: dark
                    ? const Color(0xFF12161C)
                    : const Color(0xFFEFF3F8),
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
                            Text('Carregando acompanhamento...'),
                          ],
                        )
                      : Padding(
                          padding: const EdgeInsets.all(28),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.map_outlined, size: 32),
                              const SizedBox(height: 10),
                              Text(_mapError!, textAlign: TextAlign.center),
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

  Future<void> _invoke(String method) async {
    final channel = _channel;
    if (channel == null) return;
    await channel.invokeMethod<void>(method);
  }

  void _armLoadingWatchdog() {
    _loadingWatchdog?.cancel();
    _loadingWatchdog = Timer(const Duration(seconds: 20), () async {
      if (!mounted || _mapReady || _mapError != null) return;
      final channel = _channel;
      if (channel != null) await _readNativeState(channel);
      if (!mounted || _mapReady || _mapError != null) return;
      setState(() {
        _mapError =
            'O mapa nativo não concluiu a inicialização. Feche e abra novamente a tela da corrida.';
      });
    });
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
      // O evento mapReady encerra o loading quando o estilo terminar.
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
        _sendDriverLocationIfNeeded(force: true);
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
      case 'cameraDetached':
        widget.onUserCameraInteraction?.call();
        return;
    }
  }

  void _onDriverLocationChanged() {
    _sendDriverLocationIfNeeded();
  }

  void _sendConfigurationIfNeeded() {
    final channel = _channel;
    if (channel == null || !mounted) return;
    final signature = _configurationSignature(context);
    if (signature == _sentConfigurationSignature) return;
    _sentConfigurationSignature = signature;
    unawaited(
      channel.invokeMethod<void>(
        'updateConfiguration',
        _configurationPayload(context),
      ),
    );
  }

  void _sendDriverLocationIfNeeded({bool force = false}) {
    final channel = _channel;
    if (channel == null || !mounted) return;
    final location = _currentLocation();
    if (location == null) return;
    final signature = _locationSignature(location);
    if (!force && signature == _sentLocationSignature) return;
    _sentLocationSignature = signature;
    unawaited(
      channel.invokeMethod<void>(
        'updateDriverLocation',
        _locationPayload(location),
      ),
    );
  }

  DriverLocationModel? _currentLocation() {
    final live = widget.driverLocationListenable?.value;
    if (live != null) return live;
    final point = widget.driverPosition;
    if (point == null) return null;
    return DriverLocationModel(
      lat: point.latitude,
      lng: point.longitude,
      bearing: widget.driverBearing,
      speedMps: widget.driverSpeedMps,
      accuracyMeters: widget.driverAccuracyMeters,
      recordedAt: widget.driverLocationAt,
    );
  }

  Map<String, Object?> _creationPayload(BuildContext context) {
    final payload = _configurationPayload(context);
    final location = _currentLocation();
    if (location != null) payload.addAll(_locationPayload(location));
    return payload;
  }

  Map<String, Object?> _configurationPayload(BuildContext context) =>
      <String, Object?>{
        'darkTheme': Theme.of(context).brightness == Brightness.dark,
        'currentPosition': _point(widget.currentPosition),
        'destination': _point(widget.destination),
        'intermediateStop': _point(widget.intermediateStop),
        'routePoints':
            widget.routePoints.map(_pointRequired).toList(growable: false),
        'showRoute': widget.showRoute,
        'is3D': widget.is3D,
        'bottomPadding': widget.bottomPadding,
        'navigationZoom': widget.navigationZoom,
        'automaticRecentering': false,
        'topView': true,
      };

  Map<String, Object?> _locationPayload(DriverLocationModel location) =>
      <String, Object?>{
        'vehiclePosition': <String, double>{
          'lat': location.lat,
          'lng': location.lng,
        },
        'bearing': location.bearing ?? widget.driverBearing,
        'speedMps': location.speedMps ?? widget.driverSpeedMps,
        'accuracyMeters': location.accuracyMeters,
        'locationTimestampMs':
            location.effectiveAt?.millisecondsSinceEpoch ??
                DateTime.now().millisecondsSinceEpoch,
      };

  String _configurationSignature(BuildContext context) {
    final buffer = StringBuffer()
      ..write(Theme.of(context).brightness.name)
      ..write('|')
      ..write(widget.is3D)
      ..write('|')
      ..write(widget.bottomPadding.toStringAsFixed(1))
      ..write('|')
      ..write(widget.navigationZoom.toStringAsFixed(2))
      ..write('|')
      ..write(widget.showRoute)
      ..write('|');

    void addPoint(LatLng? point) {
      if (point == null) {
        buffer.write('null');
        return;
      }
      buffer
        ..write(point.latitude.toStringAsFixed(6))
        ..write(',')
        ..write(point.longitude.toStringAsFixed(6));
    }

    addPoint(widget.currentPosition);
    buffer.write('|');
    addPoint(widget.destination);
    buffer.write('|');
    addPoint(widget.intermediateStop);
    buffer
      ..write('|')
      ..write(widget.routePoints.length)
      ..write(':');
    for (final point in widget.routePoints) {
      buffer
        ..write(point.latitude.toStringAsFixed(6))
        ..write(',')
        ..write(point.longitude.toStringAsFixed(6))
        ..write(';');
    }
    return buffer.toString();
  }

  String? _locationSignature(DriverLocationModel? location) {
    if (location == null) return null;
    return '${location.lat.toStringAsFixed(7)}|'
        '${location.lng.toStringAsFixed(7)}|'
        '${(location.bearing ?? widget.driverBearing).toStringAsFixed(2)}|'
        '${(location.speedMps ?? widget.driverSpeedMps).toStringAsFixed(2)}|'
        '${(location.accuracyMeters ?? -1).toStringAsFixed(1)}|'
        '${location.effectiveAt?.millisecondsSinceEpoch ?? 0}';
  }

  static Map<String, double>? _point(LatLng? point) =>
      point == null ? null : _pointRequired(point);

  static Map<String, double> _pointRequired(LatLng point) => <String, double>{
        'lat': point.latitude,
        'lng': point.longitude,
      };
}
