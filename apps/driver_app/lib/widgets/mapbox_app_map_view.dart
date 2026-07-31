import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mb;

import '../core/config/app_env.dart';
import '../core/maps/app_lat_lng.dart';
import 'map_models.dart';
import 'map_placeholder.dart';

class MapboxAppMapView extends StatefulWidget {
  final LatLng? currentPosition;
  final LatLng? destination;
  final List<LatLng> routePoints;
  final bool showRoute;
  final String? label;
  final IconData vehicleIcon;
  final String vehicleType;
  final bool pickingMode;
  final ValueChanged<LatLng>? onCameraMove;
  final ValueChanged<LatLng>? onMapTap;
  final VoidCallback? onUserCameraInteraction;
  final double bottomPadding;
  final LatLng? vehiclePosition;
  final double? vehicleBearing;
  final double? navigationCameraBearing;
  final double vehicleSpeedMps;
  final bool showVehicleMarker;
  final bool animateVehiclePreview;
  final bool showPickupMarker;
  final bool showDestinationMarker;
  final bool navigationMode;
  final bool useNavigationStyle;
  final bool followVehicle;
  final double navigationZoom;
  final bool is3D;
  final List<MapVehicleMarker> nearbyVehicles;
  final List<MapRouteOption> alternativeRoutes;
  final String? selectedRouteId;
  final ValueChanged<String>? onRouteSelected;

  const MapboxAppMapView({
    super.key,
    this.currentPosition,
    this.destination,
    this.routePoints = const [],
    this.showRoute = false,
    this.label,
    this.vehicleIcon = Icons.navigation_rounded,
    this.vehicleType = 'car',
    this.pickingMode = false,
    this.onCameraMove,
    this.onMapTap,
    this.onUserCameraInteraction,
    this.bottomPadding = 250,
    this.vehiclePosition,
    this.vehicleBearing,
    this.navigationCameraBearing,
    this.vehicleSpeedMps = 0,
    this.showVehicleMarker = false,
    this.animateVehiclePreview = false,
    this.showPickupMarker = true,
    this.showDestinationMarker = true,
    this.navigationMode = false,
    this.useNavigationStyle = false,
    this.followVehicle = false,
    this.navigationZoom = 17.4,
    this.is3D = false,
    this.nearbyVehicles = const [],
    this.alternativeRoutes = const [],
    this.selectedRouteId,
    this.onRouteSelected,
  });

  @override
  State<MapboxAppMapView> createState() => _MapboxAppMapViewState();
}

class _MapboxAppMapViewState extends State<MapboxAppMapView>
    with TickerProviderStateMixin {
  static const _buildingsLayerId = 'riderx-3d-buildings';
  static const _nativePuckLayerId = 'mapbox-location-indicator-layer';

  mb.MapboxMap? _map;
  mb.PolylineAnnotationManager? _routeManager;
  int _routeManagerGeneration = 0;
  String? _renderedRouteSignature;
  String? _routeBelowLayerId;
  mb.CircleAnnotationManager? _endpointManager;
  mb.PointAnnotationManager? _vehicleManager;
  mb.PointAnnotationManager? _fleetManager;
  mb.PointAnnotation? _vehicleAnnotation;

  Uint8List? _carImage;
  Uint8List? _motoImage;
  bool _styleReady = false;
  bool _syncing = false;
  bool _syncPending = false;
  bool _vehicleSyncing = false;
  bool _vehicleSyncPending = false;
  bool _cameraBusy = false;
  bool _buildingSyncing = false;
  String? _loadError;

  late final AnimationController _movementAnimation;
  late final AnimationController _previewAnimation;
  LatLng? _displayVehiclePosition;
  LatLng? _movementFrom;
  LatLng? _movementTo;
  double _displayVehicleBearing = 0;
  double _bearingFrom = 0;
  double _bearingTo = 0;
  DateTime? _lastVehicleTargetAt;
  DateTime? _lastCameraFrameAt;

  @override
  void initState() {
    super.initState();
    _displayVehiclePosition = widget.vehiclePosition;
    _displayVehicleBearing = widget.vehicleBearing ?? 0;
    _movementAnimation = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    )..addListener(_onMovementTick);
    _previewAnimation = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 14),
    )..addListener(_onPreviewTick);
    if (widget.animateVehiclePreview) _previewAnimation.repeat();
  }

  @override
  void didUpdateWidget(covariant MapboxAppMapView oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.animateVehiclePreview != widget.animateVehiclePreview) {
      if (widget.animateVehiclePreview) {
        _previewAnimation.repeat();
      } else {
        _previewAnimation
          ..stop()
          ..value = 0;
      }
    }

    if (oldWidget.vehiclePosition != widget.vehiclePosition &&
        widget.vehiclePosition != null) {
      _animateVehicleTo(widget.vehiclePosition!, widget.vehicleBearing);
    } else if (oldWidget.vehicleBearing != widget.vehicleBearing &&
        widget.vehicleBearing != null &&
        _displayVehiclePosition != null) {
      _animateVehicleTo(
        _displayVehiclePosition!,
        widget.vehicleBearing,
        bearingOnly: true,
      );
    }

    final routeChanged =
        _routeSignatureFor(oldWidget) != _routeSignatureFor(widget);
    final endpointsChanged =
        oldWidget.currentPosition != widget.currentPosition ||
            oldWidget.destination != widget.destination ||
            oldWidget.showPickupMarker != widget.showPickupMarker ||
            oldWidget.showDestinationMarker != widget.showDestinationMarker;
    final fleetChanged = oldWidget.nearbyVehicles != widget.nearbyVehicles;
    final navigationPresentationChanged =
        oldWidget.navigationMode != widget.navigationMode ||
            oldWidget.navigationZoom != widget.navigationZoom ||
            oldWidget.is3D != widget.is3D;
    final cameraModeChanged = navigationPresentationChanged ||
        oldWidget.followVehicle != widget.followVehicle;
    final nativePuckChanged =
        oldWidget.useNavigationStyle != widget.useNavigationStyle ||
            oldWidget.showVehicleMarker != widget.showVehicleMarker ||
            oldWidget.navigationMode != widget.navigationMode;

    if (nativePuckChanged) {
      unawaited(_syncNativeNavigationPuck());
    }

    // A localização/heading do veículo muda várias vezes por segundo. Antes,
    // qualquer rebuild apagava e recriava todas as polylines, causando o
    // piscar da rota. A parte estática do mapa só é sincronizada quando seus
    // próprios dados mudam.
    if (routeChanged || endpointsChanged || fleetChanged) {
      _scheduleSync();
    }
    if (oldWidget.is3D != widget.is3D) {
      unawaited(_sync3DBuildings());
    }

    if (widget.followVehicle && _displayVehiclePosition != null) {
      if (cameraModeChanged ||
          oldWidget.navigationCameraBearing !=
              widget.navigationCameraBearing) {
        unawaited(_followVehicleCamera(animate: true));
      }
    } else if (widget.useNavigationStyle && navigationPresentationChanged) {
      unawaited(
        _updateDetachedCameraPresentation(
          adjustZoom: oldWidget.navigationMode != widget.navigationMode,
        ),
      );
    } else if (!widget.useNavigationStyle &&
        (routeChanged || cameraModeChanged)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_fitVisibleRoute());
      });
    }
  }

  @override
  void dispose() {
    _movementAnimation.dispose();
    _previewAnimation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (AppEnv.mapboxAccessToken.isEmpty) {
      return MapPlaceholder(
        currentPosition: widget.currentPosition,
        destination: widget.destination,
        routePoints: widget.routePoints,
        showRoute: widget.showRoute,
        label: 'Configure MAPBOX_ACCESS_TOKEN para carregar o mapa',
        vehicleIcon: widget.vehicleIcon,
        vehiclePosition: widget.vehiclePosition,
        showVehicleMarker: widget.showVehicleMarker,
      );
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final style = widget.useNavigationStyle
        ? (isDark
            ? AppEnv.mapboxNavigationStyleDark
            : AppEnv.mapboxNavigationStyleLight)
        : (isDark ? AppEnv.mapboxStyleDark : AppEnv.mapboxStyleLight);
    final initial = widget.vehiclePosition ??
        widget.currentPosition ??
        const LatLng(-20.3155, -40.3128);

    return Stack(
      fit: StackFit.expand,
      children: [
        mb.MapWidget(
          key: ValueKey('mapbox-${isDark ? 'dark' : 'light'}-$style'),
          styleUri: style,
          cameraOptions: mb.CameraOptions(
            center: _point(initial),
            zoom: widget.followVehicle ? widget.navigationZoom : 14.2,
            bearing: _cameraBearing,
            pitch: _cameraPitch,
            padding: _cameraPadding,
          ),
          onMapCreated: _onMapCreated,
          onStyleLoadedListener: (_) => unawaited(_onStyleLoaded()),
          onCameraChangeListener: (_) {
            if (widget.pickingMode) unawaited(_notifyCameraMove());
          },
          onMapIdleListener: (_) {
            if (widget.pickingMode) unawaited(_notifyCameraMove());
          },
          onScrollListener: (_) => _notifyUserCameraInteraction(),
          onZoomListener: (_) => _notifyUserCameraInteraction(),
          onTapListener: (gesture) {
            unawaited(_handleMapTap(_latLng(gesture.point)));
          },
          onMapLoadErrorListener: (event) {
            if (!mounted) return;
            setState(() => _loadError = event.toString());
          },
        ),
        if (_loadError != null)
          Positioned(
            top: 16,
            left: 16,
            right: 16,
            child: Material(
              elevation: 4,
              borderRadius: BorderRadius.circular(14),
              color: Theme.of(context).colorScheme.errorContainer,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Text(
                  'Mapbox: $_loadError',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onErrorContainer,
                    fontSize: 12,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  double get _cameraPitch {
    if (!widget.is3D) return 0;
    return widget.navigationMode ? 60 : 45;
  }

  double get _cameraBearing {
    if (!widget.navigationMode) return 0;
    return _normalizeBearing(
      widget.navigationCameraBearing ?? widget.vehicleBearing ?? 0,
    );
  }

  mb.MbxEdgeInsets get _cameraPadding => mb.MbxEdgeInsets(
        top: widget.navigationMode ? 190 : 68,
        left: 48,
        bottom: math.max(54, widget.bottomPadding),
        right: 48,
      );

  Future<void> _onMapCreated(mb.MapboxMap map) async {
    _map = map;
    await map.setBounds(mb.CameraBoundsOptions(minZoom: 3, maxZoom: 20.5));
    await map.compass.updateSettings(mb.CompassSettings(enabled: false));
    // O logo e a atribuição do Mapbox permanecem ativos conforme os termos do SDK.
  }

  Future<void> _onStyleLoaded() async {
    final map = _map;
    if (map == null) return;
    _styleReady = false;
    // O gerenciador da rota é trocado de forma atômica em _syncRoute.
    // Assim a rota antiga permanece visível até a nova estar pronta.
    _routeManager = null;
    _routeManagerGeneration = 0;
    _renderedRouteSignature = null;
    _routeBelowLayerId = await _routeOverlayAnchorLayerId(map);
    await _hideNavigationTrafficLayers(map);
    _endpointManager = await map.annotations.createCircleAnnotationManager(
      id: 'riderx-endpoints',
    );
    _vehicleManager = await map.annotations.createPointAnnotationManager(
      id: 'riderx-primary-vehicle',
    );
    _fleetManager = await map.annotations.createPointAnnotationManager(
      id: 'riderx-nearby-vehicles',
    );
    _carImage ??= await _loadAsset('assets/vehicles/car_top.png');
    _motoImage ??= await _loadAsset('assets/vehicles/moto_top.png');
    _vehicleAnnotation = null;
    await _syncNativeNavigationPuck();
    if (widget.useNavigationStyle) {
      await _preferNativePuckAsRouteAnchor(map);
    }
    _styleReady = true;
    _loadError = null;
    await _sync3DBuildings();
    await _syncAll();
    if (widget.followVehicle && _displayVehiclePosition != null) {
      await _followVehicleCamera(animate: false);
    } else {
      if (!widget.useNavigationStyle) {
        await _fitVisibleRoute();
      }
    }
  }

  Future<void> _hideNavigationTrafficLayers(mb.MapboxMap map) async {
    if (!widget.useNavigationStyle) return;

    try {
      final styleJson = jsonDecode(await map.style.getStyleJSON());
      if (styleJson is! Map || styleJson['layers'] is! List) return;

      for (final rawLayer in styleJson['layers'] as List) {
        if (rawLayer is! Map) continue;
        final id = rawLayer['id']?.toString();
        if (id == null || id.isEmpty || id.startsWith('riderx-')) continue;

        final type = rawLayer['type']?.toString().toLowerCase() ?? '';
        if (type != 'line') continue;

        final sourceLayer =
            rawLayer['source-layer']?.toString().toLowerCase() ?? '';
        final metadata = rawLayer['metadata'];
        final searchable = <String>[
          id.toLowerCase(),
          sourceLayer,
          if (metadata != null) jsonEncode(metadata).toLowerCase(),
        ].join(' ');

        final isTrafficLayer = searchable.contains('traffic') ||
            searchable.contains('congestion') ||
            searchable.contains('road-speed');
        if (!isTrafficLayer) continue;

        await map.style.setStyleLayerProperty(id, 'visibility', 'none');
      }
    } catch (_) {
      // Estilos customizados podem omitir metadados de tráfego. A polyline
      // RiderX continua sendo renderizada normalmente nesses estilos.
    }
  }

  Future<void> _preferNativePuckAsRouteAnchor(mb.MapboxMap map) async {
    for (var attempt = 0; attempt < 12; attempt++) {
      try {
        if (await map.style.styleLayerExists(_nativePuckLayerId)) {
          _routeBelowLayerId = _nativePuckLayerId;
          return;
        }
      } catch (_) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
  }

  Future<String?> _routeOverlayAnchorLayerId(mb.MapboxMap map) async {
    try {
      final styleJson = jsonDecode(await map.style.getStyleJSON());
      if (styleJson is! Map || styleJson['layers'] is! List) return null;

      final layers = styleJson['layers'] as List;
      var lastPhysicalLayerIndex = -1;
      for (var index = 0; index < layers.length; index++) {
        final rawLayer = layers[index];
        if (rawLayer is! Map) continue;
        final id = rawLayer['id']?.toString() ?? '';
        if (id.startsWith('riderx-')) continue;
        final type = rawLayer['type']?.toString().toLowerCase() ?? '';
        if (type != 'symbol') lastPhysicalLayerIndex = index;
      }

      // Insere a rota acima de ruas, túneis, pontes, prédios e demais camadas
      // físicas, mas abaixo dos textos/ícones. O antigo "primeiro symbol" podia
      // existir antes de outras camadas de rua, deixando a polyline encoberta.
      for (var index = lastPhysicalLayerIndex + 1;
          index < layers.length;
          index++) {
        final rawLayer = layers[index];
        if (rawLayer is! Map ||
            rawLayer['type']?.toString().toLowerCase() != 'symbol') {
          continue;
        }
        final id = rawLayer['id']?.toString();
        if (id != null && id.isNotEmpty && !id.startsWith('riderx-')) {
          return id;
        }
      }
    } catch (_) {
      // Sem âncora, o SDK adiciona a rota no topo do estilo, mantendo-a visível.
    }
    return null;
  }

  void _scheduleSync() {
    if (!_styleReady) return;
    if (_syncing) {
      _syncPending = true;
      return;
    }
    unawaited(_syncAll());
  }

  Future<void> _syncAll() async {
    if (!_styleReady || _syncing) {
      _syncPending = true;
      return;
    }
    _syncing = true;
    try {
      await Future.wait([
        _syncRoute(),
        _syncEndpoints(),
        _syncFleet(),
      ]);
      await _syncVehicle();
    } finally {
      _syncing = false;
      if (_syncPending) {
        _syncPending = false;
        _scheduleSync();
      }
    }
  }

  Future<void> _syncRoute() async {
    final map = _map;
    if (map == null || !_styleReady) return;

    final signature = _routeSignature();
    if (signature == _renderedRouteSignature) return;

    final annotations = <mb.PolylineAnnotationOptions>[];
    final activeRideStyle = widget.useNavigationStyle;
    final darkMap = Theme.of(context).brightness == Brightness.dark;
    final alternativeCasingColor = darkMap ? 0xE6111827 : 0xF2FFFFFF;
    final alternativeLineColor = darkMap ? 0xFFE2E8F0 : 0xFF3F4A58;
    final alternativeBorderColor = darkMap ? 0xFF111827 : 0xFFFFFFFF;
    for (var index = 0; index < widget.alternativeRoutes.length; index++) {
      final alternative = widget.alternativeRoutes[index];
      if (alternative.points.length < 2 ||
          alternative.id == widget.selectedRouteId) {
        continue;
      }
      final line = _lineString(alternative.points);
      annotations.addAll([
        mb.PolylineAnnotationOptions(
          geometry: line,
          lineColor: alternativeCasingColor,
          lineWidth: activeRideStyle
              ? (widget.navigationMode ? 8.0 : 6.4)
              : (widget.navigationMode ? 7.0 : 5.8),
          lineOpacity: .96,
          lineSortKey: index * 2,
          customData: {'route_id': alternative.id, 'role': 'alternative'},
        ),
        mb.PolylineAnnotationOptions(
          geometry: line,
          lineColor: alternativeLineColor,
          lineBorderColor: alternativeBorderColor,
          lineBorderWidth: activeRideStyle ? 1.0 : .9,
          lineWidth: activeRideStyle
              ? (widget.navigationMode ? 4.8 : 4.0)
              : (widget.navigationMode ? 5.0 : 4.2),
          lineOpacity: 1,
          lineSortKey: index * 2 + 1,
          customData: {'route_id': alternative.id, 'role': 'alternative'},
        ),
      ]);
    }

    if (widget.showRoute && widget.routePoints.length >= 2) {
      final activeLine = _lineString(widget.routePoints);
      annotations.addAll([
        mb.PolylineAnnotationOptions(
          geometry: activeLine,
          lineColor: 0xCC111827,
          lineWidth: activeRideStyle
              ? (widget.navigationMode ? 10.0 : 8.0)
              : (widget.navigationMode ? 9.0 : 7.2),
          lineOpacity: .82,
          lineSortKey: 1000,
          customData: const {'role': 'primary_route'},
        ),
        mb.PolylineAnnotationOptions(
          geometry: activeLine,
          lineColor: 0xFF2679FF,
          lineBorderColor: darkMap ? 0xFF111827 : 0xFFFFFFFF,
          lineBorderWidth: activeRideStyle
              ? (widget.navigationMode ? 1.1 : .9)
              : (widget.navigationMode ? 1.1 : .9),
          lineWidth: activeRideStyle
              ? (widget.navigationMode ? 6.2 : 5.0)
              : (widget.navigationMode ? 6.0 : 4.8),
          lineOpacity: 1,
          lineSortKey: 1001,
          customData: const {'role': 'primary_route'},
        ),
      ]);
    }

    final previousManager = _routeManager;
    if (annotations.isEmpty) {
      // Durante uma corrida, respostas vazias podem existir por poucos frames
      // entre o refresh da rota e a aplicação do resultado. Não removemos a
      // última rota válida; ela só desaparece quando o próprio mapa da corrida
      // é desmontado ao encerrar/cancelar a viagem.
      if (widget.useNavigationStyle && previousManager != null) return;

      _routeManager = null;
      _renderedRouteSignature = signature;
      if (previousManager != null) {
        await map.annotations.removeAnnotationManager(previousManager);
      }
      return;
    }

    final nextManager = await map.annotations.createPolylineAnnotationManager(
      id: 'riderx-route-${++_routeManagerGeneration}',
      below: _routeBelowLayerId,
    );
    try {
      await nextManager.createMulti(annotations);
      if (!_styleReady || _map != map) {
        await map.annotations.removeAnnotationManager(nextManager);
        return;
      }

      // Primeiro publica a nova rota; só depois remove a anterior. Isso elimina
      // o frame vazio que fazia a polyline piscar a cada avanço da geometria.
      _routeManager = nextManager;
      _renderedRouteSignature = signature;
      if (previousManager != null) {
        await map.annotations.removeAnnotationManager(previousManager);
      }
    } catch (_) {
      await map.annotations.removeAnnotationManager(nextManager);
      rethrow;
    }
  }

  String _routeSignature() => _routeSignatureFor(widget);

  static String _routeSignatureFor(MapboxAppMapView value) {
    final buffer = StringBuffer()
      ..write(value.useNavigationStyle ? 'ride|' : 'base|')
      ..write(value.navigationMode ? 'nav|' : 'top|')
      ..write(value.showRoute ? '1|' : '0|')
      ..write(value.selectedRouteId ?? '')
      ..write('|');

    void addPoints(List<LatLng> points) {
      buffer.write(points.length);
      buffer.write(':');
      for (final point in points) {
        buffer
          ..write(point.latitude.toStringAsFixed(5))
          ..write(',')
          ..write(point.longitude.toStringAsFixed(5))
          ..write(';');
      }
    }

    addPoints(value.routePoints);
    for (final route in value.alternativeRoutes) {
      buffer
        ..write('|')
        ..write(route.id)
        ..write('=');
      addPoints(route.points);
    }
    return buffer.toString();
  }

  Future<void> _syncEndpoints() async {
    final manager = _endpointManager;
    if (manager == null) return;
    await manager.deleteAll();
    final options = <mb.CircleAnnotationOptions>[];
    if (widget.showPickupMarker && widget.currentPosition != null) {
      options.add(
        mb.CircleAnnotationOptions(
          geometry: _point(widget.currentPosition!),
          circleColor: 0xFF111827,
          circleRadius: 7,
          circleStrokeColor: 0xFFFFFFFF,
          circleStrokeWidth: 3,
          circleSortKey: 10,
        ),
      );
    }
    if (widget.showDestinationMarker && widget.destination != null) {
      options.add(
        mb.CircleAnnotationOptions(
          geometry: _point(widget.destination!),
          circleColor: 0xFF2563EB,
          circleRadius: 8,
          circleStrokeColor: 0xFFFFFFFF,
          circleStrokeWidth: 3,
          circleSortKey: 11,
        ),
      );
    }
    if (options.isNotEmpty) await manager.createMulti(options);
  }

  Future<void> _syncFleet() async {
    final manager = _fleetManager;
    if (manager == null) return;
    await manager.deleteAll();
    if (widget.nearbyVehicles.isEmpty) return;
    final options = <mb.PointAnnotationOptions>[];
    for (final vehicle in widget.nearbyVehicles) {
      final isMoto = vehicle.vehicleType.toLowerCase() == 'moto';
      options.add(
        mb.PointAnnotationOptions(
          geometry: _point(vehicle.position),
          image: isMoto ? _motoImage : _carImage,
          iconSize: isMoto ? .075 : .04,
          iconRotate: _normalizeBearing(
            vehicle.bearing + AppEnv.mapboxVehicleRotationOffset,
          ),
          iconAnchor: mb.IconAnchor.CENTER,
          symbolSortKey: 15,
          customData: {'vehicle_id': vehicle.id},
        ),
      );
    }
    await manager.createMulti(options);
  }

  double get _primaryVehicleIconScale {
    // Fora da navegação mostramos apenas o ícone do veículo no mapa comum.
    return widget.vehicleType.toLowerCase() == 'moto' ? .075 : .04;
  }

  Future<void> _syncNativeNavigationPuck() async {
    final map = _map;
    if (map == null) return;

    final enabled = widget.useNavigationStyle && widget.showVehicleMarker;
    await map.location.updateSettings(
      mb.LocationComponentSettings(
        enabled: enabled,
        puckBearingEnabled: enabled,
        puckBearing: mb.PuckBearing.COURSE,
        pulsingEnabled: false,
        showAccuracyRing: false,
        locationPuck: mb.LocationPuck(
          // Mantém somente a bearingImage padrão do SDK. topImage e
          // shadowImage vazias removem o ponto/sombra sem substituir a seta por
          // qualquer PNG do RiderX.
          locationPuck2D: mb.DefaultLocationPuck2D(
            topImage: Uint8List.fromList(const <int>[]),
            shadowImage: Uint8List.fromList(const <int>[]),
            scaleExpression:
                '["interpolate",["linear"],["zoom"],10,0.38,14,0.45,18,0.54,22,0.62]',
          ),
        ),
      ),
    );
  }

  Future<void> _syncVehicle() async {
    if (_vehicleSyncing) {
      _vehicleSyncPending = true;
      return;
    }
    _vehicleSyncing = true;
    try {
      do {
        _vehicleSyncPending = false;
        await _syncVehicleNow();
      } while (_vehicleSyncPending);
    } finally {
      _vehicleSyncing = false;
    }
  }

  Future<void> _syncVehicleNow() async {
    final manager = _vehicleManager;
    final position = _displayVehiclePosition;
    final visible = widget.showVehicleMarker || widget.animateVehiclePreview;
    if (manager == null) return;

    // Durante a corrida a posição é desenhada exclusivamente pelo Location
    // Component nativo do Mapbox. Isso evita sobrepor um asset Flutter sobre o
    // puck oficial e elimina a impressão de duas setas no mesmo ponto.
    if (widget.useNavigationStyle) {
      if (_vehicleAnnotation != null) {
        await manager.deleteAll();
        _vehicleAnnotation = null;
      }
      return;
    }

    if (!visible || position == null) {
      await manager.deleteAll();
      _vehicleAnnotation = null;
      return;
    }

    final geometry = _point(position);
    final rotate = _normalizeBearing(_displayVehicleBearing);
    final isMoto = widget.vehicleType.toLowerCase() == 'moto';
    final annotation = _vehicleAnnotation;
    if (annotation == null) {
      _vehicleAnnotation = await manager.create(
        mb.PointAnnotationOptions(
          geometry: geometry,
          image: isMoto ? _motoImage : _carImage,
          iconSize: _primaryVehicleIconScale,
          iconRotate: rotate,
          iconAnchor: mb.IconAnchor.CENTER,
          symbolSortKey: 30,
          customData: const {'role': 'driver_vehicle'},
        ),
      );
    } else {
      annotation.geometry = geometry;
      annotation.iconRotate = rotate;
      annotation.iconSize = _primaryVehicleIconScale;
      await manager.update(annotation);
    }
  }

  Future<void> _sync3DBuildings() async {
    final map = _map;
    if (map == null || !_styleReady || _buildingSyncing) return;
    _buildingSyncing = true;
    try {
      final exists = await map.style.styleLayerExists(_buildingsLayerId);
      if (!widget.is3D) {
        if (exists) await map.style.removeStyleLayer(_buildingsLayerId);
        return;
      }
      if (exists) return;

      var buildingSourceId = 'composite';
      var buildingSourceLayer = 'building';
      mb.LayerPosition? position;

      // Os estilos Streets, Dark e Navigation normalmente usam "composite",
      // mas estilos clonados podem renomear a fonte. Descobre a fonte real a
      // partir da camada de edifícios em vez de desistir do 3D silenciosamente.
      try {
        final styleJson = jsonDecode(await map.style.getStyleJSON());
        if (styleJson is Map && styleJson['layers'] is List) {
          for (final rawLayer in styleJson['layers'] as List) {
            if (rawLayer is! Map) continue;
            final id = rawLayer['id']?.toString();
            final type = rawLayer['type']?.toString();
            final sourceLayer = rawLayer['source-layer']?.toString();
            final source = rawLayer['source']?.toString();

            if (sourceLayer == 'building' &&
                source != null &&
                source.isNotEmpty) {
              buildingSourceId = source;
              buildingSourceLayer = sourceLayer!;
            }
            if (position == null && type == 'symbol' && id != null && id.isNotEmpty) {
              position = mb.LayerPosition(below: id);
            }
          }
        }
      } catch (_) {
        // Mantém os nomes padrão dos estilos oficiais.
      }

      if (!await map.style.styleSourceExists(buildingSourceId)) return;
      final isDark = Theme.of(context).brightness == Brightness.dark;
      final layer = mb.FillExtrusionLayer(
        id: _buildingsLayerId,
        sourceId: buildingSourceId,
        sourceLayer: buildingSourceLayer,
        minZoom: 14.2,
        filter: <Object>[
          '==',
          <Object>['get', 'extrude'],
          'true',
        ],
        fillExtrusionColor: isDark ? 0xFF222831 : 0xFFD8DCE3,
        fillExtrusionOpacity: .90,
        fillExtrusionAmbientOcclusionIntensity: .30,
        fillExtrusionVerticalGradient: true,
        fillExtrusionBaseExpression: <Object>[
          'interpolate',
          <Object>['linear'],
          <Object>['zoom'],
          14.2,
          0,
          14.7,
          <Object>['coalesce', <Object>['get', 'min_height'], 0],
        ],
        fillExtrusionHeightExpression: <Object>[
          'interpolate',
          <Object>['linear'],
          <Object>['zoom'],
          14.2,
          0,
          14.7,
          <Object>['coalesce', <Object>['get', 'height'], 6],
        ],
      );

      if (position == null) {
        await map.style.addLayer(layer);
      } else {
        await map.style.addLayerAt(layer, position);
      }
    } catch (_) {
      // A inclinação continua ativa caso um estilo sem dados de altura seja usado.
    } finally {
      _buildingSyncing = false;
    }
  }

  Future<void> _handleMapTap(LatLng tap) async {
    final callback = widget.onRouteSelected;
    if (callback != null && widget.alternativeRoutes.isNotEmpty) {
      final map = _map;
      var zoom = widget.navigationZoom;
      if (map != null) {
        try {
          zoom = (await map.getCameraState()).zoom;
        } catch (_) {
          // Mantém o zoom conhecido do modo de navegação.
        }
      }
      final metersPerPixel = 156543.03392 *
          math.cos(tap.latitude * math.pi / 180).abs() /
          math.pow(2, zoom);
      final tolerance = (metersPerPixel * 22).clamp(22.0, 110.0).toDouble();
      MapRouteOption? nearest;
      var nearestDistance = double.infinity;
      for (final route in widget.alternativeRoutes) {
        if (route.id == widget.selectedRouteId || route.points.length < 2) {
          continue;
        }
        final distance = _distanceToPolylineMeters(tap, route.points);
        if (distance < nearestDistance) {
          nearestDistance = distance;
          nearest = route;
        }
      }
      if (nearest != null && nearestDistance <= tolerance) {
        callback(nearest.id);
        return;
      }
    }
    widget.onMapTap?.call(tap);
  }

  void _notifyUserCameraInteraction() {
    if (!widget.followVehicle) return;
    widget.onUserCameraInteraction?.call();
  }

  Future<void> _notifyCameraMove() async {
    final map = _map;
    if (map == null || widget.onCameraMove == null) return;
    final state = await map.getCameraState();
    widget.onCameraMove?.call(_latLng(state.center));
  }

  Future<void> _fitVisibleRoute() async {
    final map = _map;
    if (map == null || !_styleReady || widget.followVehicle) return;
    final points = <LatLng>{
      if (widget.currentPosition != null) widget.currentPosition!,
      if (widget.destination != null) widget.destination!,
      if (widget.showRoute) ...widget.routePoints,
      for (final route in widget.alternativeRoutes) ...route.points,
    }.map(_point).toList(growable: false);

    if (points.length >= 2) {
      final camera = await map.cameraForCoordinates(
        points,
        _cameraPadding,
        0,
        _cameraPitch,
      );
      await map.easeTo(camera, mb.MapAnimationOptions(duration: 520));
    } else if (points.length == 1) {
      await map.easeTo(
        mb.CameraOptions(
          center: points.first,
          zoom: 15.2,
          pitch: _cameraPitch,
          bearing: 0,
          padding: _cameraPadding,
        ),
        mb.MapAnimationOptions(duration: 420),
      );
    }
  }

  Future<void> _updateDetachedCameraPresentation({
    required bool adjustZoom,
  }) async {
    final map = _map;
    if (map == null || !_styleReady || widget.followVehicle) return;
    try {
      final state = await map.getCameraState();
      await map.easeTo(
        mb.CameraOptions(
          center: state.center,
          zoom: adjustZoom ? widget.navigationZoom : state.zoom,
          bearing: _cameraBearing,
          pitch: _cameraPitch,
          padding: _cameraPadding,
        ),
        mb.MapAnimationOptions(duration: 280),
      );
    } catch (_) {
      // Mantém a câmera manual caso o mapa esteja trocando de estilo.
    }
  }

  Future<void> _followVehicleCamera({
    required bool animate,
    bool animationFrame = false,
  }) async {
    final map = _map;
    final position = _displayVehiclePosition;
    if (map == null ||
        position == null ||
        !widget.followVehicle ||
        _cameraBusy) {
      return;
    }

    if (animationFrame) {
      final now = DateTime.now();
      final previous = _lastCameraFrameAt;
      if (previous != null &&
          now.difference(previous) < const Duration(milliseconds: 70)) {
        return;
      }
      _lastCameraFrameAt = now;
    }

    _cameraBusy = true;
    try {
      final options = mb.CameraOptions(
        center: _point(position),
        zoom: widget.navigationZoom,
        bearing: _cameraBearing,
        pitch: _cameraPitch,
        padding: _cameraPadding,
      );
      if (animate) {
        await map.easeTo(options, mb.MapAnimationOptions(duration: 280));
      } else {
        await map.setCamera(options);
      }
    } finally {
      _cameraBusy = false;
    }
  }

  void _animateVehicleTo(
    LatLng target,
    double? targetBearing, {
    bool bearingOnly = false,
  }) {
    final from = _displayVehiclePosition ?? target;
    final distance = _haversineMeters(from, target);
    final bearing = _normalizeBearing(
      targetBearing ??
          (distance > 1.2 ? _bearing(from, target) : _displayVehicleBearing),
    );

    if (!bearingOnly && distance > 160) {
      _movementAnimation.stop();
      _displayVehiclePosition = target;
      _displayVehicleBearing = bearing;
      unawaited(_syncVehicle());
      unawaited(_followVehicleCamera(animate: false));
      return;
    }

    final now = DateTime.now();
    final sampleMs = _lastVehicleTargetAt == null
        ? 720
        : now.difference(_lastVehicleTargetAt!).inMilliseconds;
    _lastVehicleTargetAt = now;
    _movementFrom = from;
    _movementTo = bearingOnly ? from : target;
    _bearingFrom = _displayVehicleBearing;
    _bearingTo = bearing;
    _movementAnimation.duration = Duration(
      milliseconds: (sampleMs * .86).clamp(220, 720).round(),
    );
    _movementAnimation
      ..stop()
      ..value = 0
      ..forward();
  }

  void _onMovementTick() {
    final from = _movementFrom;
    final to = _movementTo;
    if (from == null || to == null) return;
    final t = Curves.easeOutCubic.transform(_movementAnimation.value);
    _displayVehiclePosition = LatLng(
      from.latitude + (to.latitude - from.latitude) * t,
      from.longitude + (to.longitude - from.longitude) * t,
    );
    _displayVehicleBearing = _interpolateBearing(_bearingFrom, _bearingTo, t);
    unawaited(_syncVehicle());
    unawaited(
      _followVehicleCamera(animate: false, animationFrame: true),
    );
  }

  void _onPreviewTick() {
    if (!widget.animateVehiclePreview || widget.routePoints.length < 2) return;
    final sample = _sampleRoute(widget.routePoints, _previewAnimation.value);
    _displayVehiclePosition = sample.position;
    _displayVehicleBearing = sample.bearing;
    unawaited(_syncVehicle());
  }

  Future<Uint8List> _loadAsset(String path) async {
    final data = await rootBundle.load(path);
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  static mb.LineString _lineString(List<LatLng> points) => mb.LineString(
        coordinates: points
            .map((point) => mb.Position(point.longitude, point.latitude))
            .toList(growable: false),
      );

  static mb.Point _point(LatLng value) => mb.Point(
        coordinates: mb.Position(value.longitude, value.latitude),
      );

  static LatLng _latLng(mb.Point value) => LatLng(
        value.coordinates.lat.toDouble(),
        value.coordinates.lng.toDouble(),
      );

  static double _distanceToPolylineMeters(
    LatLng point,
    List<LatLng> route,
  ) {
    var best = double.infinity;
    for (var index = 0; index < route.length - 1; index++) {
      best = math.min(
        best,
        _distanceToSegmentMeters(point, route[index], route[index + 1]),
      );
    }
    return best;
  }

  static double _distanceToSegmentMeters(
    LatLng point,
    LatLng start,
    LatLng end,
  ) {
    const earthRadius = 6371000.0;
    final referenceLat = point.latitude * math.pi / 180;
    double x(LatLng value) =>
        (value.longitude - point.longitude) *
        math.pi /
        180 *
        earthRadius *
        math.cos(referenceLat);
    double y(LatLng value) =>
        (value.latitude - point.latitude) * math.pi / 180 * earthRadius;

    final ax = x(start);
    final ay = y(start);
    final bx = x(end);
    final by = y(end);
    final dx = bx - ax;
    final dy = by - ay;
    final lengthSquared = dx * dx + dy * dy;
    if (lengthSquared <= .0001) return math.sqrt(ax * ax + ay * ay);
    final t = (-(ax * dx + ay * dy) / lengthSquared).clamp(0.0, 1.0);
    final px = ax + dx * t;
    final py = ay + dy * t;
    return math.sqrt(px * px + py * py);
  }

  static _RouteSample _sampleRoute(List<LatLng> route, double progress) {
    final clamped = progress.clamp(0.0, .999999);
    final scaled = clamped * (route.length - 1);
    final index = scaled.floor();
    final local = scaled - index;
    final a = route[index];
    final b = route[math.min(index + 1, route.length - 1)];
    return _RouteSample(
      position: LatLng(
        a.latitude + (b.latitude - a.latitude) * local,
        a.longitude + (b.longitude - a.longitude) * local,
      ),
      bearing: _bearing(a, b),
    );
  }

  static double _bearing(LatLng from, LatLng to) {
    final lat1 = from.latitude * math.pi / 180;
    final lat2 = to.latitude * math.pi / 180;
    final dLng = (to.longitude - from.longitude) * math.pi / 180;
    final y = math.sin(dLng) * math.cos(lat2);
    final x = math.cos(lat1) * math.sin(lat2) -
        math.sin(lat1) * math.cos(lat2) * math.cos(dLng);
    return _normalizeBearing(math.atan2(y, x) * 180 / math.pi);
  }

  static double _haversineMeters(LatLng a, LatLng b) {
    const radius = 6371000.0;
    final dLat = (b.latitude - a.latitude) * math.pi / 180;
    final dLng = (b.longitude - a.longitude) * math.pi / 180;
    final lat1 = a.latitude * math.pi / 180;
    final lat2 = b.latitude * math.pi / 180;
    final h = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1) *
            math.cos(lat2) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return radius * 2 * math.atan2(math.sqrt(h), math.sqrt(1 - h));
  }

  static double _interpolateBearing(double from, double to, double t) {
    var delta = (_normalizeBearing(to) - _normalizeBearing(from)) % 360;
    if (delta > 180) delta -= 360;
    if (delta < -180) delta += 360;
    return _normalizeBearing(from + delta * t);
  }

  static double _normalizeBearing(double value) {
    final normalized = value % 360;
    return normalized < 0 ? normalized + 360 : normalized;
  }
}

class _RouteSample {
  final LatLng position;
  final double bearing;

  const _RouteSample({required this.position, required this.bearing});
}
