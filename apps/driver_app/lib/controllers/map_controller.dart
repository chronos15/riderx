import 'package:flutter/material.dart';
import 'package:uber_driver_app/core/maps/app_lat_lng.dart';
import '../models/map_point_model.dart';
import '../services/location_service.dart';

enum MapPickTarget { pickup, destination }

class MapController extends ChangeNotifier {
  final LocationService _locationService = LocationService();

  bool loading = false;
  String? error;
  MapPoint? pickup;
  MapPoint? destination;
  RoutePreviewModel? route;
  MapPickTarget? pickTarget;
  LatLng? pickingCenter;

  bool get isPicking => pickTarget != null;
  bool get isPickingPickup => pickTarget == MapPickTarget.pickup;
  bool get isPickingDestination => pickTarget == MapPickTarget.destination;

  List<LatLng> get polyline => route?.points.map((point) => point.toLatLng()).toList() ?? const [];

  double? get pickupLat => pickup?.lat;
  double? get pickupLng => pickup?.lng;
  double? get destinationLat => destination?.lat;
  double? get destinationLng => destination?.lng;

  Future<void> loadCurrentPosition({TextEditingController? pickupTextController}) async {
    loading = true;
    error = null;
    notifyListeners();
    try {
      pickup = await _locationService.currentPosition();
      pickupTextController?.text = pickup!.address;
      _rebuildRouteIfPossible();
    } catch (_) {
      error = 'Não foi possível acessar sua localização agora.';
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<void> previewRouteFromInputs({
    required String pickupAddress,
    required String destinationAddress,
  }) async {
    loading = true;
    error = null;
    notifyListeners();
    try {
      route = await _locationService.buildRealRouteFromAddresses(
        pickupAddress: pickupAddress,
        destinationAddress: destinationAddress,
      );
      pickup = route!.pickup;
      destination = route!.destination;
    } catch (_) {
      error = 'Não foi possível montar a rota visual.';
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<void> previewRouteFromCurrentPoints() async {
    if (pickup == null || destination == null) return;
    loading = true;
    error = null;
    notifyListeners();
    try {
      route = await _locationService.buildSmartRoute(pickup: pickup!, destination: destination!);
      pickup = route!.pickup;
      destination = route!.destination;
    } catch (_) {
      route = _locationService.buildLocalRoute(pickup: pickup!, destination: destination!);
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  void setDestination(MapPoint point) {
    destination = point;
    _rebuildRouteIfPossible();
    notifyListeners();
  }

  void setPickup(MapPoint point) {
    pickup = point;
    _rebuildRouteIfPossible();
    notifyListeners();
  }

  void startPicking(MapPickTarget target) {
    pickTarget = target;
    final base = target == MapPickTarget.pickup
        ? pickup ?? LocationService.fallbackPickup
        : destination ?? LocationService.fallbackDestination;
    pickingCenter = LatLng(base.lat, base.lng);
    error = null;
    notifyListeners();
  }

  void updatePickingCenter(LatLng center) {
    if (pickTarget == null) return;
    pickingCenter = center;
  }

  Future<void> confirmPickedPoint({TextEditingController? pickupTextController, TextEditingController? destinationTextController}) async {
    final target = pickTarget;
    final center = pickingCenter;
    if (target == null || center == null) return;

    loading = true;
    error = null;
    notifyListeners();

    try {
      final address = await _locationService.reverseAddress(center.latitude, center.longitude) ??
          'Ponto selecionado no mapa';
      final point = MapPoint(
        label: target == MapPickTarget.pickup ? 'Origem no mapa' : 'Destino no mapa',
        address: address,
        lat: center.latitude,
        lng: center.longitude,
      );

      if (target == MapPickTarget.pickup) {
        pickup = point;
        pickupTextController?.text = point.address;
      } else {
        destination = point;
        destinationTextController?.text = point.address;
      }

      pickTarget = null;
      pickingCenter = null;
      await previewRouteFromCurrentPoints();
    } catch (_) {
      error = 'Não foi possível confirmar o ponto no mapa.';
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  void cancelPicking() {
    pickTarget = null;
    pickingCenter = null;
    notifyListeners();
  }

  void clearRoute() {
    destination = null;
    route = null;
    error = null;
    pickTarget = null;
    pickingCenter = null;
    notifyListeners();
  }

  void _rebuildRouteIfPossible() {
    if (pickup != null && destination != null) {
      _locationService.buildSmartRoute(pickup: pickup!, destination: destination!).then((result) {
        route = result;
        pickup = result.pickup;
        destination = result.destination;
        notifyListeners();
      }).catchError((_) {
        route = _locationService.buildLocalRoute(pickup: pickup!, destination: destination!);
        notifyListeners();
      });
    }
  }
}
