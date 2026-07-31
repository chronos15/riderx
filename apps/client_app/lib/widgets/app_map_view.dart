import 'package:flutter/material.dart';

import '../core/maps/app_lat_lng.dart';
import 'mapbox_app_map_view.dart';
import 'map_models.dart';
export 'map_models.dart';

class AppMapView extends StatelessWidget {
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

  const AppMapView({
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
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness.name;
    return MapboxAppMapView(
      key: ValueKey('mapbox-$brightness'),
      currentPosition: currentPosition,
      destination: destination,
      routePoints: routePoints,
      showRoute: showRoute,
      label: label,
      vehicleIcon: vehicleIcon,
      vehicleType: vehicleType,
      pickingMode: pickingMode,
      onCameraMove: onCameraMove,
      onMapTap: onMapTap,
      onUserCameraInteraction: onUserCameraInteraction,
      cameraFocus: cameraFocus,
      cameraFocusZoom: cameraFocusZoom,
      cameraFocusRevision: cameraFocusRevision,
      recenterTarget: recenterTarget,
      recenterZoom: recenterZoom,
      recenterRevision: recenterRevision,
      automaticCameraUpdates: automaticCameraUpdates,
      bottomPadding: bottomPadding,
      vehiclePosition: vehiclePosition,
      vehicleBearing: vehicleBearing,
      navigationCameraBearing: navigationCameraBearing,
      vehicleSpeedMps: vehicleSpeedMps,
      showVehicleMarker: showVehicleMarker,
      animateVehiclePreview: animateVehiclePreview,
      showPickupMarker: showPickupMarker,
      showDestinationMarker: showDestinationMarker,
      navigationMode: navigationMode,
      followVehicle: followVehicle,
      navigationZoom: navigationZoom,
      nearbyVehicles: nearbyVehicles,
      pickupMarkers: pickupMarkers,
      updatesPaused: updatesPaused,
    );
  }
}
