import 'package:flutter/material.dart';
import 'package:uber_client_app/core/maps/app_lat_lng.dart';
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
  int _activeRequestRouteGeneration = 0;
  String? _activeRequestRouteKey;
  RoutePreviewModel? _cachedPolylineRoute;
  List<LatLng> _cachedPolyline = const <LatLng>[];

  bool get isPicking => pickTarget != null;
  bool get isPickingPickup => pickTarget == MapPickTarget.pickup;
  bool get isPickingDestination => pickTarget == MapPickTarget.destination;

  List<LatLng> get polyline {
    final currentRoute = route;
    if (identical(currentRoute, _cachedPolylineRoute)) {
      return _cachedPolyline;
    }
    _cachedPolylineRoute = currentRoute;
    _cachedPolyline = currentRoute == null
        ? const <LatLng>[]
        : List<LatLng>.unmodifiable(
            currentRoute.points.map((point) => point.toLatLng()),
          );
    return _cachedPolyline;
  }

  double? get pickupLat => pickup?.lat;
  double? get pickupLng => pickup?.lng;
  double? get destinationLat => destination?.lat;
  double? get destinationLng => destination?.lng;


  Future<void> syncActiveRequestRoute({
    required String requestId,
    required int routeRevision,
    required String pickupAddress,
    required double pickupLat,
    required double pickupLng,
    required String destinationAddress,
    required double destinationLat,
    required double destinationLng,
    double? distanceKm,
    int? durationMin,
    List<LatLng> routePoints = const <LatLng>[],
    bool force = false,
  }) async {
    final key = '$requestId:$routeRevision:'
        '${pickupLat.toStringAsFixed(6)},${pickupLng.toStringAsFixed(6)}:'
        '${destinationLat.toStringAsFixed(6)},${destinationLng.toStringAsFixed(6)}';
    if (!force && _activeRequestRouteKey == key && route != null) return;

    final generation = ++_activeRequestRouteGeneration;
    _activeRequestRouteKey = key;
    final nextPickup = MapPoint(
      label: 'Origem',
      address: pickupAddress,
      lat: pickupLat,
      lng: pickupLng,
    );
    final nextDestination = MapPoint(
      label: 'Destino',
      address: destinationAddress,
      lat: destinationLat,
      lng: destinationLng,
    );
    pickup = nextPickup;
    destination = nextDestination;
    error = null;

    if (routePoints.length >= 2) {
      route = RoutePreviewModel(
        pickup: nextPickup,
        destination: nextDestination,
        distanceKm: distanceKm ?? 0,
        durationMin: durationMin ?? 0,
        points: routePoints
            .map((point) => MapPoint(
                  label: 'Rota',
                  address: '',
                  lat: point.latitude,
                  lng: point.longitude,
                ))
            .toList(growable: false),
        provider: 'server_route_change',
      );
      notifyListeners();
      return;
    }

    // Exibe uma rota local no mesmo frame e substitui pela geometria Mapbox
    // assim que a consulta terminar. Isso também restaura a rota ao reabrir o
    // aplicativo enquanto a solicitação ainda está procurando motorista.
    route = _locationService.buildLocalRoute(
      pickup: nextPickup,
      destination: nextDestination,
    );
    notifyListeners();

    try {
      final resolved = await _locationService.buildSmartRoute(
        pickup: nextPickup,
        destination: nextDestination,
      );
      if (generation != _activeRequestRouteGeneration ||
          _activeRequestRouteKey != key) {
        return;
      }
      route = resolved;
      pickup = resolved.pickup;
      destination = resolved.destination;
      notifyListeners();
    } catch (_) {
      // A linha local já está visível e nunca restaura uma geometria antiga.
    }
  }

  void _clearActiveRequestRouteSync() {
    _activeRequestRouteGeneration++;
    _activeRequestRouteKey = null;
  }

  Future<bool> loadCurrentPosition({TextEditingController? pickupTextController}) async {
    loading = true;
    error = null;
    notifyListeners();
    try {
      final point = await _locationService.currentPosition();
      pickup = point;
      pickupTextController?.text = point.address;
      _rebuildRouteIfPossible();
      return true;
    } on LocationAccessException catch (exception) {
      error = exception.message;
      return false;
    } catch (_) {
      error = 'Não foi possível acessar sua localização agora. Tente novamente ou escolha a origem no mapa.';
      return false;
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

  Future<void> confirmPickedPoint({
    TextEditingController? pickupTextController,
    TextEditingController? destinationTextController,
  }) async {
    final target = pickTarget;
    final center = pickingCenter;
    if (target == null || center == null) {
      error = 'Mova o mapa até o ponto desejado e tente novamente.';
      notifyListeners();
      return;
    }

    loading = true;
    error = null;

    // Confirma as coordenadas imediatamente. A busca do endereço e a rota real
    // são refinamentos posteriores e nunca bloqueiam o botão do pino.
    var selectedPoint = MapPoint(
      label: target == MapPickTarget.pickup
          ? 'Origem no mapa'
          : 'Destino no mapa',
      address: 'Ponto selecionado no mapa',
      lat: center.latitude,
      lng: center.longitude,
    );

    void applySelectedPoint(MapPoint point) {
      selectedPoint = point;
      if (target == MapPickTarget.pickup) {
        pickup = point;
        pickupTextController?.text = point.address;
      } else {
        destination = point;
        destinationTextController?.text = point.address;
      }
    }

    applySelectedPoint(selectedPoint);
    pickTarget = null;
    pickingCenter = null;

    if (pickup != null && destination != null) {
      // A rota local aparece no mesmo frame; a rota Mapbox substitui depois.
      route = _locationService.buildLocalRoute(
        pickup: pickup!,
        destination: destination!,
      );
    }
    notifyListeners();

    try {
      final resolvedAddress = await _locationService
          .reverseAddress(center.latitude, center.longitude)
          .timeout(const Duration(seconds: 6));
      if (resolvedAddress != null && resolvedAddress.trim().isNotEmpty) {
        applySelectedPoint(
          MapPoint(
            label: selectedPoint.label,
            address: resolvedAddress,
            lat: selectedPoint.lat,
            lng: selectedPoint.lng,
          ),
        );
        notifyListeners();
      }

      if (pickup != null && destination != null) {
        try {
          route = await _locationService
              .buildSmartRoute(pickup: pickup!, destination: destination!)
              .timeout(const Duration(seconds: 12));
          pickup = route!.pickup;
          destination = route!.destination;
        } catch (_) {
          // A rota local já está desenhada; não volta para a tela do pino.
          route ??= _locationService.buildLocalRoute(
            pickup: pickup!,
            destination: destination!,
          );
        }
      }
    } catch (_) {
      // Endereço reverso indisponível não invalida as coordenadas escolhidas.
      if (pickup != null && destination != null) {
        route ??= _locationService.buildLocalRoute(
          pickup: pickup!,
          destination: destination!,
        );
      }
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


  void resetPlanning() {
    _clearActiveRequestRouteSync();
    pickup = null;
    destination = null;
    route = null;
    error = null;
    loading = false;
    pickTarget = null;
    pickingCenter = null;
    notifyListeners();
  }

  void clearRoute() {
    _clearActiveRequestRouteSync();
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
