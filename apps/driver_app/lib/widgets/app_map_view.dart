import 'package:flutter/material.dart';

import '../core/maps/app_lat_lng.dart';
import 'mapbox_app_map_view.dart';
import 'native_free_drive_navigation_map.dart';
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
  final bool liveNavigation;
  final List<MapVehicleMarker> nearbyVehicles;
  final List<MapRouteOption> alternativeRoutes;
  final String? selectedRouteId;
  final ValueChanged<String>? onRouteSelected;
  final ValueChanged<NativeNavigationRouteUpdate>? onNativeRouteUpdated;
  final ValueChanged<NativeNavigationTelemetry>? onNativeNavigationTelemetry;
  final ValueChanged<bool>? onNativeGuidanceStateChanged;
  final String? rideId;
  final bool headingToPickup;
  final String? supabaseUrl;
  final String? supabaseAnonKey;
  final String? supabaseAccessToken;

  const AppMapView({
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
    this.liveNavigation = false,
    this.nearbyVehicles = const [],
    this.alternativeRoutes = const [],
    this.selectedRouteId,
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

  @override
  Widget build(BuildContext context) {
    if (useNavigationStyle && NativeFreeDriveNavigationMap.isSupported) {
      return NativeFreeDriveNavigationMap(
        key: const ValueKey('riderx-embedded-free-drive-navigation'),
        currentPosition: currentPosition,
        destination: destination,
        routePoints: routePoints,
        alternativeRoutes: alternativeRoutes,
        selectedRouteId: selectedRouteId,
        showRoute: showRoute,
        navigationMode: navigationMode,
        followVehicle: followVehicle,
        navigationZoom: navigationZoom,
        is3D: is3D,
        liveNavigation: liveNavigation,
        bottomPadding: bottomPadding,
        vehiclePosition: vehiclePosition,
        vehicleBearing: vehicleBearing,
        onMapTap: onMapTap,
        onUserCameraInteraction: onUserCameraInteraction,
        onRouteSelected: onRouteSelected,
        onNativeRouteUpdated: onNativeRouteUpdated,
        onNativeNavigationTelemetry: onNativeNavigationTelemetry,
        onNativeGuidanceStateChanged: onNativeGuidanceStateChanged,
        rideId: rideId,
        headingToPickup: headingToPickup,
        supabaseUrl: supabaseUrl,
        supabaseAnonKey: supabaseAnonKey,
        supabaseAccessToken: supabaseAccessToken,
      );
    }

    final brightness = Theme.of(context).brightness.name;
    final styleMode = useNavigationStyle ? 'navigation' : 'standard';
    return MapboxAppMapView(
      key: ValueKey('mapbox-$brightness-$styleMode'),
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
      useNavigationStyle: useNavigationStyle,
      followVehicle: followVehicle,
      navigationZoom: navigationZoom,
      is3D: is3D,
      nearbyVehicles: nearbyVehicles,
      alternativeRoutes: alternativeRoutes,
      selectedRouteId: selectedRouteId,
      onRouteSelected: onRouteSelected,
    );
  }
}
