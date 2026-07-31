import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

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
  final LatLng? cameraFocus;
  final double cameraFocusZoom;
  final int cameraFocusRevision;
  final LatLng? recenterTarget;
  final double recenterZoom;
  final int recenterRevision;
  final bool automaticCameraUpdates;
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
  final bool followVehicle;
  final double navigationZoom;
  final List<MapVehicleMarker> nearbyVehicles;
  final List<MapPickupMarker> pickupMarkers;
  final bool updatesPaused;

  const MapboxAppMapView({
    super.key,
    this.currentPosition,
    this.destination,
    this.routePoints = const [],
    this.showRoute = false,
    this.label,
    this.vehicleIcon = Icons.directions_car_filled_rounded,
    this.vehicleType = 'car',
    this.pickingMode = false,
    this.onCameraMove,
    this.onMapTap,
    this.onUserCameraInteraction,
    this.cameraFocus,
    this.cameraFocusZoom = 17.4,
    this.cameraFocusRevision = 0,
    this.recenterTarget,
    this.recenterZoom = 16.4,
    this.recenterRevision = 0,
    this.automaticCameraUpdates = true,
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
    this.followVehicle = false,
    this.navigationZoom = 17.4,
    this.nearbyVehicles = const [],
    this.pickupMarkers = const [],
    this.updatesPaused = false,
  });

  @override
  State<MapboxAppMapView> createState() => _MapboxAppMapViewState();
}

class _MapboxAppMapViewState extends State<MapboxAppMapView>
    with TickerProviderStateMixin {
  static const int _syncRouteFlag = 1 << 0;
  static const int _syncEndpointsFlag = 1 << 1;
  static const int _syncFleetFlag = 1 << 2;
  static const int _syncPickupCandidatesFlag = 1 << 3;
  static const int _syncVehicleFlag = 1 << 4;
  static const int _syncAllFlags = _syncRouteFlag |
      _syncEndpointsFlag |
      _syncFleetFlag |
      _syncPickupCandidatesFlag |
      _syncVehicleFlag;

  mb.MapboxMap? _map;
  mb.PolylineAnnotationManager? _routeManager;
  mb.CircleAnnotationManager? _endpointManager;
  mb.PointAnnotationManager? _destinationManager;
  mb.PointAnnotationManager? _vehicleManager;
  mb.PointAnnotationManager? _fleetManager;
  mb.CircleAnnotationManager? _pickupCandidatesManager;
  mb.PointAnnotation? _vehicleAnnotation;
  List<mb.PolylineAnnotation> _routeAnnotations = const [];
  String? _renderedRouteSignature;
  String? _renderedEndpointSignature;
  String? _renderedFleetSignature;
  String? _renderedPickupCandidatesSignature;
  String? _renderedVehicleSignature;

  Uint8List? _carImage;
  Uint8List? _motoImage;
  Uint8List? _navigationArrowImage;
  Uint8List? _destinationPinImage;
  bool _styleReady = false;
  bool _syncing = false;
  int _pendingSyncFlags = 0;
  bool _vehicleSyncing = false;
  bool _vehicleSyncPending = false;
  bool _cameraBusy = false;
  bool _cameraNotifyInFlight = false;
  bool _cameraNotifyPending = false;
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

    if (oldWidget.updatesPaused != widget.updatesPaused) {
      if (widget.updatesPaused) {
        _movementAnimation.stop();
        _previewAnimation.stop();
        return;
      }
      _displayVehiclePosition = widget.vehiclePosition;
      _displayVehicleBearing = widget.vehicleBearing ?? _displayVehicleBearing;
      if (widget.animateVehiclePreview) _previewAnimation.repeat();
      _scheduleSync(flags: _syncAllFlags);
    }
    if (widget.updatesPaused) return;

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

    final routeChanged = oldWidget.showRoute != widget.showRoute ||
        oldWidget.navigationMode != widget.navigationMode ||
        (!identical(oldWidget.routePoints, widget.routePoints) &&
            _routeInputSignature(oldWidget) != _routeInputSignature(widget));
    final endpointsChanged =
        _endpointInputSignature(oldWidget) != _endpointInputSignature(widget);
    final fleetChanged =
        !identical(oldWidget.nearbyVehicles, widget.nearbyVehicles) &&
            _fleetInputSignature(oldWidget) != _fleetInputSignature(widget);
    final pickupCandidatesChanged =
        !identical(oldWidget.pickupMarkers, widget.pickupMarkers) &&
            _pickupCandidatesInputSignature(oldWidget) !=
                _pickupCandidatesInputSignature(widget);
    final vehicleVisibilityChanged =
        oldWidget.showVehicleMarker != widget.showVehicleMarker ||
            oldWidget.animateVehiclePreview != widget.animateVehiclePreview ||
            (oldWidget.vehiclePosition != widget.vehiclePosition &&
                widget.vehiclePosition == null);

    var syncFlags = 0;
    if (routeChanged) syncFlags |= _syncRouteFlag;
    if (endpointsChanged || routeChanged) syncFlags |= _syncEndpointsFlag;
    if (fleetChanged) syncFlags |= _syncFleetFlag;
    if (pickupCandidatesChanged) syncFlags |= _syncPickupCandidatesFlag;
    if (vehicleVisibilityChanged) syncFlags |= _syncVehicleFlag;
    if (syncFlags != 0) _scheduleSync(flags: syncFlags);

    final cameraModeChanged =
        oldWidget.navigationMode != widget.navigationMode ||
            oldWidget.followVehicle != widget.followVehicle ||
            oldWidget.navigationZoom != widget.navigationZoom;
    final focusChanged = oldWidget.cameraFocus != widget.cameraFocus ||
        oldWidget.cameraFocusZoom != widget.cameraFocusZoom ||
        oldWidget.cameraFocusRevision != widget.cameraFocusRevision;
    final recenterRequested =
        oldWidget.recenterRevision != widget.recenterRevision &&
            widget.recenterTarget != null;

    if (widget.pickingMode &&
        (!oldWidget.pickingMode ||
            oldWidget.currentPosition != widget.currentPosition)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !widget.updatesPaused) {
          unawaited(_moveToPickingCenter(animate: true));
        }
      });
    }

    if (focusChanged && widget.cameraFocus != null) {
      unawaited(_moveToCameraFocus(animate: true));
    } else if (recenterRequested) {
      unawaited(_moveToRecenterTarget(animate: true));
    } else if (widget.followVehicle && _displayVehiclePosition != null) {
      if (cameraModeChanged ||
          oldWidget.navigationCameraBearing != widget.navigationCameraBearing) {
        unawaited(_followVehicleCamera(animate: true));
      }
    } else if (widget.automaticCameraUpdates &&
        widget.cameraFocus == null &&
        (routeChanged || cameraModeChanged)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !widget.updatesPaused) unawaited(_fitVisibleRoute());
      });
    }
  }

  static String _routeInputSignature(MapboxAppMapView value) {
    if (!value.showRoute || value.routePoints.length < 2) {
      return 'hidden|${value.navigationMode}';
    }
    return '${value.navigationMode}|${Object.hashAll(
      value.routePoints.map(
        (point) => Object.hash(
          point.latitude.toStringAsFixed(6),
          point.longitude.toStringAsFixed(6),
        ),
      ),
    )}';
  }

  static String _endpointInputSignature(MapboxAppMapView value) {
    final origin = value.routePoints.isNotEmpty
        ? value.routePoints.first
        : value.currentPosition;
    return '${value.showPickupMarker}|${_pointSignature(origin)}|'
        '${value.showDestinationMarker}|${_pointSignature(value.destination)}';
  }

  static String _fleetInputSignature(MapboxAppMapView value) {
    final vehicles = [...value.nearbyVehicles]
      ..sort((a, b) => a.id.compareTo(b.id));
    return Object.hashAll(
      vehicles.map(
        (vehicle) => Object.hash(
          vehicle.id,
          _pointSignature(vehicle.position),
          vehicle.bearing.toStringAsFixed(1),
          vehicle.vehicleType,
        ),
      ),
    ).toString();
  }

  static String _pickupCandidatesInputSignature(MapboxAppMapView value) {
    final markers = [...value.pickupMarkers]
      ..sort((a, b) => a.id.compareTo(b.id));
    return Object.hashAll(
      markers.map(
        (marker) => Object.hash(
          marker.id,
          _pointSignature(marker.position),
          marker.selected,
        ),
      ),
    ).toString();
  }

  static String _pointSignature(LatLng? point) => point == null
      ? 'none'
      : '${point.latitude.toStringAsFixed(6)},'
          '${point.longitude.toStringAsFixed(6)}';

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
    // O mapa da corrida usa o mesmo par visual do restante do RiderX:
    // Mapbox Light no tema claro e Mapbox Dark no tema escuro.
    final style = isDark ? AppEnv.mapboxStyleDark : AppEnv.mapboxStyleLight;
    final initial = widget.cameraFocus ??
        widget.vehiclePosition ??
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
            zoom: widget.cameraFocus != null
                ? widget.cameraFocusZoom
                : (widget.navigationMode ? widget.navigationZoom : 14.2),
            bearing: widget.navigationMode
                ? (widget.navigationCameraBearing ?? widget.vehicleBearing ?? 0)
                : 0,
            pitch: widget.navigationMode ? 52 : 0,
            padding: _cameraPadding,
          ),
          onMapCreated: _onMapCreated,
          onStyleLoadedListener: (_) => unawaited(_onStyleLoaded()),
          onCameraChangeListener: (_) {
            if (!widget.updatesPaused && widget.pickingMode) {
              unawaited(_notifyCameraMove());
            }
          },
          onMapIdleListener: (_) {
            if (!widget.updatesPaused && widget.pickingMode) {
              unawaited(_notifyCameraMove());
            }
          },
          onScrollListener: (_) {
            if (!widget.updatesPaused) {
              widget.onUserCameraInteraction?.call();
            }
          },
          onZoomListener: (_) {
            if (!widget.updatesPaused) {
              widget.onUserCameraInteraction?.call();
            }
          },
          onTapListener: (gesture) {
            if (!widget.updatesPaused) {
              widget.onMapTap?.call(_latLng(gesture.point));
            }
          },
          onMapLoadErrorListener: (event) {
            if (!mounted) return;
            setState(() => _loadError = event.toString());
          },
        ),
        if (widget.pickingMode)
          Positioned(
            left: 0,
            right: 0,
            top: _pickingPinTop(context),
            child: IgnorePointer(
              child: Center(
                child: SizedBox(
                  width: 58,
                  height: 58,
                  child: Stack(
                    alignment: Alignment.center,
                    clipBehavior: Clip.none,
                    children: [
                      Positioned(
                        top: 43,
                        child: Container(
                          width: 14,
                          height: 6,
                          decoration: BoxDecoration(
                            color: Colors.black.withOpacity(.24),
                            borderRadius: BorderRadius.circular(99),
                          ),
                        ),
                      ),
                      const Icon(
                        Icons.location_pin,
                        size: 58,
                        color: Color(0xFF276EF1),
                        shadows: [
                          Shadow(
                            color: Color(0x55000000),
                            blurRadius: 8,
                            offset: Offset(0, 4),
                          ),
                        ],
                      ),
                      const Positioned(
                        top: 13,
                        child: Icon(
                          Icons.circle,
                          size: 12,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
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
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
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


  double _pickingPinTop(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height;
    final visibleBottom = math.max(88.0, height - widget.bottomPadding);
    final cameraCenterY = (44.0 + visibleBottom) / 2.0;
    // O bico do pin (parte inferior do ícone de 58 px) coincide com o centro
    // da câmera Mapbox já compensado pelo bottom sheet.
    return math.max(8.0, cameraCenterY - 58.0);
  }

  mb.MbxEdgeInsets get _cameraPadding => mb.MbxEdgeInsets(
        top: widget.navigationMode ? 88 : 44,
        left: 42,
        bottom: math.max(42, widget.bottomPadding),
        right: 42,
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
    _routeManager = await map.annotations.createPolylineAnnotationManager(
      id: 'riderx-route',
    );
    _endpointManager = await map.annotations.createCircleAnnotationManager(
      id: 'riderx-origin-endpoint',
    );
    _destinationManager = await map.annotations.createPointAnnotationManager(
      id: 'riderx-destination-endpoint',
    );
    _vehicleManager = await map.annotations.createPointAnnotationManager(
      id: 'riderx-primary-vehicle',
    );
    _fleetManager = await map.annotations.createPointAnnotationManager(
      id: 'riderx-nearby-vehicles',
    );
    _pickupCandidatesManager =
        await map.annotations.createCircleAnnotationManager(
      id: 'riderx-pickup-candidates',
    );
    _carImage ??= await _loadAsset('assets/vehicles/car_top.png');
    _motoImage ??= await _loadAsset('assets/vehicles/moto_top.png');
    _navigationArrowImage ??=
        await _loadAsset('assets/vehicles/navigation_arrow.png');
    _destinationPinImage = null;
    _vehicleAnnotation = null;
    _routeAnnotations = const [];
    _renderedRouteSignature = null;
    _renderedEndpointSignature = null;
    _renderedFleetSignature = null;
    _renderedPickupCandidatesSignature = null;
    _renderedVehicleSignature = null;
    _styleReady = true;
    _loadError = null;
    _pendingSyncFlags |= _syncAllFlags;
    await _drainSyncQueue();
    if (widget.updatesPaused) return;
    if (widget.pickingMode) {
      await _moveToPickingCenter(animate: false);
      await _notifyCameraMove();
    } else if (widget.cameraFocus != null) {
      await _moveToCameraFocus(animate: false);
    } else if (widget.followVehicle && _displayVehiclePosition != null) {
      await _followVehicleCamera(animate: false);
    } else if (!widget.automaticCameraUpdates && widget.recenterTarget != null) {
      await _moveToRecenterTarget(animate: false);
    } else {
      await _fitVisibleRoute();
    }
  }

  void _scheduleSync({required int flags}) {
    if (!_styleReady || widget.updatesPaused || flags == 0) return;
    _pendingSyncFlags |= flags;
    if (!_syncing) unawaited(_drainSyncQueue());
  }

  Future<void> _drainSyncQueue() async {
    if (!_styleReady || _syncing || widget.updatesPaused) return;
    _syncing = true;
    try {
      while (_pendingSyncFlags != 0 && !widget.updatesPaused) {
        final flags = _pendingSyncFlags;
        _pendingSyncFlags = 0;
        final tasks = <Future<void>>[];
        if ((flags & _syncRouteFlag) != 0) tasks.add(_syncRoute());
        if ((flags & _syncEndpointsFlag) != 0) tasks.add(_syncEndpoints());
        if ((flags & _syncFleetFlag) != 0) tasks.add(_syncFleet());
        if ((flags & _syncPickupCandidatesFlag) != 0) {
          tasks.add(_syncPickupCandidates());
        }
        if (tasks.isNotEmpty) await Future.wait(tasks);
        if ((flags & _syncVehicleFlag) != 0) await _syncVehicle();
      }
    } finally {
      _syncing = false;
    }
  }

  Future<void> _syncRoute() async {
    final manager = _routeManager;
    if (manager == null) return;

    if (!widget.showRoute || widget.routePoints.length < 2) {
      if (_routeAnnotations.isNotEmpty) await manager.deleteAll();
      _routeAnnotations = const [];
      _renderedRouteSignature = null;
      return;
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final signature =
        '${isDark ? 'dark' : 'light'}|${_routeInputSignature(widget)}';
    if (signature == _renderedRouteSignature) return;

    final fullLine = mb.LineString(
      coordinates: widget.routePoints
          .map((p) => mb.Position(p.longitude, p.latitude))
          .toList(growable: false),
    );
    final casingWidth = widget.navigationMode ? 8.0 : 6.8;
    final routeWidth = widget.navigationMode ? 5.2 : 4.4;
    final segments = _splitRouteForGradient(widget.routePoints, 18);
    final startColor = isDark ? 0xFFF27016 : 0xFF603AF3;
    final endColor = isDark ? 0xFFFFB020 : 0xFFA32CE6;

    await manager.deleteAll();
    final options = <mb.PolylineAnnotationOptions>[
      mb.PolylineAnnotationOptions(
        geometry: fullLine,
        lineColor: isDark ? 0xD9332315 : 0xEFFFFFFF,
        lineWidth: casingWidth,
        lineOpacity: isDark ? .84 : .94,
        lineSortKey: 1,
      ),
      for (var index = 0; index < segments.length; index++)
        mb.PolylineAnnotationOptions(
          geometry: mb.LineString(
            coordinates: segments[index]
                .map((p) => mb.Position(p.longitude, p.latitude))
                .toList(growable: false),
          ),
          lineColor: _interpolateArgb(
            startColor,
            endColor,
            segments.length <= 1 ? 0 : index / (segments.length - 1),
          ),
          lineWidth: routeWidth,
          lineOpacity: 1,
          lineSortKey: 2 + index / 100,
        ),
    ];
    _routeAnnotations = await manager.createMulti(options);
    _renderedRouteSignature = signature;
  }

  Future<void> _syncPickupCandidates() async {
    final manager = _pickupCandidatesManager;
    if (manager == null) return;
    final signature = _pickupCandidatesInputSignature(widget);
    if (signature == _renderedPickupCandidatesSignature) return;
    await manager.deleteAll();
    _renderedPickupCandidatesSignature = signature;
    if (widget.pickupMarkers.isEmpty) return;

    final options = widget.pickupMarkers
        .map(
          (marker) => mb.CircleAnnotationOptions(
            geometry: _point(marker.position),
            circleColor:
                marker.selected ? 0xFF111111 : 0xFF276EF1,
            circleRadius: marker.selected ? 11 : 9,
            circleStrokeColor: 0xFFFFFFFF,
            circleStrokeWidth: marker.selected ? 4 : 3,
            circleSortKey: marker.selected ? 30 : 29,
            customData: {
              'role': 'pickup_candidate',
              'id': marker.id,
            },
          ),
        )
        .toList(growable: false);
    await manager.createMulti(options);
  }

  Future<void> _syncEndpoints() async {
    final originManager = _endpointManager;
    final destinationManager = _destinationManager;
    if (originManager == null || destinationManager == null) return;

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = isDark ? 0xFFF98518 : 0xFF7C3AED;
    final signature = '${isDark ? 'dark' : 'light'}|'
        '${_endpointInputSignature(widget)}';
    if (signature == _renderedEndpointSignature) return;
    await originManager.deleteAll();
    await destinationManager.deleteAll();
    _renderedEndpointSignature = signature;

    final origin = widget.routePoints.isNotEmpty
        ? widget.routePoints.first
        : widget.currentPosition;
    if (widget.showPickupMarker && origin != null) {
      await originManager.create(
        mb.CircleAnnotationOptions(
          geometry: _point(origin),
          circleColor: accent,
          circleRadius: 7,
          circleStrokeColor: 0xFFFFFFFF,
          circleStrokeWidth: 3,
          circleSortKey: 10,
        ),
      );
    }

    if (widget.showDestinationMarker && widget.destination != null) {
      _destinationPinImage ??= await _buildDestinationPin(accent);
      await destinationManager.create(
        mb.PointAnnotationOptions(
          geometry: _point(widget.destination!),
          image: _destinationPinImage,
          iconAnchor: mb.IconAnchor.BOTTOM,
          iconSize: .72,
          symbolSortKey: 11,
          customData: const {'role': 'ride_destination'},
        ),
      );
    }
  }

  static List<List<LatLng>> _splitRouteForGradient(
    List<LatLng> points,
    int requestedSegments,
  ) {
    if (points.length < 2) return const [];
    final segmentCount = math.min(requestedSegments, points.length - 1);
    return List<List<LatLng>>.generate(segmentCount, (segment) {
      final start = (segment * (points.length - 1) / segmentCount).floor();
      final end = (((segment + 1) * (points.length - 1) / segmentCount).ceil())
          .clamp(start + 1, points.length - 1)
          .toInt();
      return points.sublist(start, end + 1);
    }, growable: false);
  }

  static int _interpolateArgb(int start, int end, num progress) {
    final t = progress.clamp(0, 1).toDouble();
    int channel(int shift) {
      final a = (start >> shift) & 0xFF;
      final b = (end >> shift) & 0xFF;
      return (a + (b - a) * t).round().clamp(0, 255).toInt();
    }

    return (channel(24) << 24) |
        (channel(16) << 16) |
        (channel(8) << 8) |
        channel(0);
  }

  Future<Uint8List> _buildDestinationPin(int colorValue) async {
    const width = 72.0;
    const height = 88.0;
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    final paint = ui.Paint()
      ..isAntiAlias = true
      ..color = ui.Color(colorValue);
    final path = ui.Path()
      ..moveTo(width / 2, height)
      ..cubicTo(width * .42, height * .78, width * .12, height * .60,
          width * .12, height * .35)
      ..cubicTo(width * .12, height * .13, width * .29, 2, width / 2, 2)
      ..cubicTo(width * .71, 2, width * .88, height * .13,
          width * .88, height * .35)
      ..cubicTo(width * .88, height * .60, width * .58, height * .78,
          width / 2, height)
      ..close();
    canvas.drawPath(path, paint);
    paint.color = const ui.Color(0xFFFFFFFF);
    canvas.drawCircle(ui.Offset(width / 2, height * .35), width * .145, paint);
    final image = await recorder.endRecording().toImage(width.toInt(), height.toInt());
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (data == null) {
      throw StateError('Não foi possível gerar o marcador de destino.');
    }
    return data.buffer.asUint8List();
  }

  Future<void> _syncFleet() async {
    final manager = _fleetManager;
    if (manager == null) return;
    final signature = _fleetInputSignature(widget);
    if (signature == _renderedFleetSignature) return;
    await manager.deleteAll();
    _renderedFleetSignature = signature;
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

  Future<void> _syncVehicle() async {
    if (widget.updatesPaused) return;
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
    if (!visible || position == null) {
      if (_vehicleAnnotation != null) await manager.deleteAll();
      _vehicleAnnotation = null;
      _renderedVehicleSignature = null;
      return;
    }

    final geometry = _point(position);
    final rotate = _normalizeBearing(_displayVehicleBearing);
    final signature = '${_pointSignature(position)}|'
        '${rotate.toStringAsFixed(1)}|$visible';
    if (signature == _renderedVehicleSignature) return;
    final annotation = _vehicleAnnotation;
    if (annotation == null) {
      _vehicleAnnotation = await manager.create(
        mb.PointAnnotationOptions(
          geometry: geometry,
          image: _navigationArrowImage,
          iconSize: .19,
          iconRotate: rotate,
          iconAnchor: mb.IconAnchor.CENTER,
          symbolSortKey: 30,
          customData: const {'role': 'driver_navigation_arrow'},
        ),
      );
    } else {
      annotation.geometry = geometry;
      annotation.iconRotate = rotate;
      annotation.iconSize = .19;
      await manager.update(annotation);
    }
    _renderedVehicleSignature = signature;
  }

  Future<void> _notifyCameraMove() async {
    final map = _map;
    if (map == null || widget.onCameraMove == null) return;
    if (_cameraNotifyInFlight) {
      _cameraNotifyPending = true;
      return;
    }
    _cameraNotifyInFlight = true;
    try {
      do {
        _cameraNotifyPending = false;
        final state = await map.getCameraState();
        widget.onCameraMove?.call(_latLng(state.center));
      } while (_cameraNotifyPending && mounted);
    } finally {
      _cameraNotifyInFlight = false;
    }
  }

  Future<void> _moveToPickingCenter({required bool animate}) async {
    final map = _map;
    final center = widget.currentPosition ?? widget.destination;
    if (map == null || center == null || !widget.pickingMode) return;
    final options = mb.CameraOptions(
      center: _point(center),
      zoom: 17.0,
      pitch: 0,
      bearing: 0,
      padding: _cameraPadding,
    );
    if (animate) {
      await map.easeTo(options, mb.MapAnimationOptions(duration: 420));
    } else {
      await map.setCamera(options);
    }
  }


  Future<void> _moveToCameraFocus({required bool animate}) async {
    final map = _map;
    final target = widget.cameraFocus;
    if (map == null || target == null) return;
    final options = mb.CameraOptions(
      center: _point(target),
      zoom: widget.cameraFocusZoom,
      pitch: 0,
      bearing: 0,
      padding: _cameraPadding,
    );
    if (animate) {
      await map.easeTo(options, mb.MapAnimationOptions(duration: 420));
    } else {
      await map.setCamera(options);
    }
  }

  Future<void> _moveToRecenterTarget({required bool animate}) async {
    final map = _map;
    final target = widget.recenterTarget;
    if (map == null || target == null) return;
    final options = mb.CameraOptions(
      center: _point(target),
      zoom: widget.recenterZoom,
      pitch: 0,
      bearing: 0,
      padding: _cameraPadding,
    );
    if (animate) {
      await map.easeTo(options, mb.MapAnimationOptions(duration: 420));
    } else {
      await map.setCamera(options);
    }
  }

  Future<void> _fitVisibleRoute() async {
    final map = _map;
    if (map == null || !_styleReady || widget.navigationMode || widget.pickingMode) return;
    final points = <LatLng>{
      if (widget.currentPosition != null) widget.currentPosition!,
      if (widget.destination != null) widget.destination!,
      if (widget.showRoute) ...widget.routePoints,
    }.map(_point).toList(growable: false);

    if (points.length >= 2) {
      final camera = await map.cameraForCoordinates(
        points,
        _cameraPadding,
        0,
        0,
      );
      await map.easeTo(camera, mb.MapAnimationOptions(duration: 520));
    } else if (points.length == 1) {
      await map.easeTo(
        mb.CameraOptions(
          center: points.first,
          zoom: 15.2,
          pitch: 0,
          bearing: 0,
          padding: _cameraPadding,
        ),
        mb.MapAnimationOptions(duration: 420),
      );
    }
  }

  Future<void> _followVehicleCamera({required bool animate}) async {
    final map = _map;
    final position = _displayVehiclePosition;
    if (map == null || position == null || !widget.followVehicle || _cameraBusy) {
      return;
    }
    _cameraBusy = true;
    try {
      final bearing = widget.navigationMode
          ? _normalizeBearing(
              widget.navigationCameraBearing ?? _displayVehicleBearing,
            )
          : 0.0;
      final options = mb.CameraOptions(
        center: _point(position),
        zoom: widget.navigationZoom,
        bearing: bearing,
        pitch: widget.navigationMode ? 52 : 0,
        padding: _cameraPadding,
      );
      if (animate) {
        await map.easeTo(options, mb.MapAnimationOptions(duration: 380));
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
      targetBearing ?? (distance > 1.2 ? _bearing(from, target) : _displayVehicleBearing),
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
    if (widget.updatesPaused) return;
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
    unawaited(_followVehicleCamera(animate: true));
  }

  void _onPreviewTick() {
    if (widget.updatesPaused ||
        !widget.animateVehiclePreview ||
        widget.routePoints.length < 2) {
      return;
    }
    final sample = _sampleRoute(widget.routePoints, _previewAnimation.value);
    _displayVehiclePosition = sample.position;
    _displayVehicleBearing = sample.bearing;
    unawaited(_syncVehicle());
  }

  Future<Uint8List> _loadAsset(String path) async {
    final data = await rootBundle.load(path);
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  static mb.Point _point(LatLng value) => mb.Point(
        coordinates: mb.Position(value.longitude, value.latitude),
      );

  static LatLng _latLng(mb.Point value) => LatLng(
        value.coordinates.lat.toDouble(),
        value.coordinates.lng.toDouble(),
      );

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
        math.cos(lat1) * math.cos(lat2) *
            math.sin(dLng / 2) * math.sin(dLng / 2);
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
