import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/map_point_model.dart';
import 'supabase_service.dart';

class LocationAccessException implements Exception {
  final String message;

  const LocationAccessException(this.message);

  @override
  String toString() => message;
}

class LocationService {
  static const MapPoint fallbackPickup = MapPoint(
    label: 'Localização aproximada',
    address: 'Lago Pôr-do-Sol, Iporá - GO',
    lat: -16.441550,
    lng: -51.117812,
  );

  static const MapPoint fallbackDestination = MapPoint(
    label: 'Destino sugerido',
    address: 'Praça João Ernesto Faggin, Iporá - GO',
    lat: -16.439205,
    lng: -51.116905,
  );

  Future<void> ensureLocationAccess() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      throw const LocationAccessException(
        'Ative a localização do dispositivo antes de ficar online.',
      );
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }

    if (permission == LocationPermission.deniedForever) {
      throw const LocationAccessException(
        'A localização está bloqueada. Libere a permissão precisa nas configurações do dispositivo.',
      );
    }
    if (permission == LocationPermission.denied) {
      throw const LocationAccessException(
        'Permissão de localização não concedida. O motorista não pode ficar online sem uma posição real.',
      );
    }
  }

  Future<Position> currentRawPosition() async {
    await ensureLocationAccess();

    Position? position;
    try {
      position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.bestForNavigation,
          distanceFilter: 0,
        ),
      ).timeout(const Duration(seconds: 15));
    } catch (_) {
      try {
        final lastKnown = await Geolocator.getLastKnownPosition();
        if (_isRecentAndAccurate(lastKnown)) position = lastKnown;
      } catch (_) {
        position = null;
      }
    }

    if (position == null) {
      throw const LocationAccessException(
        'Não foi possível obter uma localização confiável. Verifique o GPS e tente novamente.',
      );
    }
    _validatePosition(position);
    return position;
  }

  Stream<Position> positionStream({required bool navigation}) async* {
    await ensureLocationAccess();
    final distanceFilter = navigation ? 0 : 3;
    final LocationSettings settings;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      settings = AndroidSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        distanceFilter: distanceFilter,
        intervalDuration: Duration(
          milliseconds: navigation ? 1000 : 1800,
        ),
      );
    } else if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      settings = AppleSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        distanceFilter: distanceFilter,
        activityType: ActivityType.automotiveNavigation,
        pauseLocationUpdatesAutomatically: false,
        showBackgroundLocationIndicator: false,
      );
    } else {
      settings = LocationSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        distanceFilter: distanceFilter,
      );
    }
    yield* Geolocator.getPositionStream(locationSettings: settings);
  }

  MapPoint pointFromPosition(
    Position position, {
    String addressLabel = 'Localização do motorista',
    String? previousAddress,
  }) {
    _validatePosition(position);
    return MapPoint(
      label: addressLabel,
      address: previousAddress?.trim().isNotEmpty == true
          ? previousAddress!
          : addressLabel,
      lat: position.latitude,
      lng: position.longitude,
    );
  }

  Future<MapPoint> currentPosition({
    String addressLabel = 'Minha localização atual',
  }) async {
    final position = await currentRawPosition();
    final address = await reverseAddress(position.latitude, position.longitude);
    return pointFromPosition(
      position,
      addressLabel: addressLabel,
      previousAddress: address,
    );
  }

  static bool _isRecentAndAccurate(Position? position) {
    if (position == null) return false;
    final timestamp = position.timestamp;
    final recent = timestamp == null ||
        DateTime.now().difference(timestamp.toLocal()).abs() <=
            const Duration(minutes: 2);
    return recent && position.accuracy.isFinite && position.accuracy <= 500;
  }

  static void _validatePosition(Position position) {
    final latitude = position.latitude;
    final longitude = position.longitude;
    if (!latitude.isFinite ||
        !longitude.isFinite ||
        latitude < -90 ||
        latitude > 90 ||
        longitude < -180 ||
        longitude > 180 ||
        (latitude.abs() < .000001 && longitude.abs() < .000001)) {
      throw const LocationAccessException(
        'O dispositivo retornou uma coordenada inválida.',
      );
    }

    if (!position.accuracy.isFinite || position.accuracy > 500) {
      final meters = position.accuracy.isFinite
          ? position.accuracy.round().toString()
          : 'muitos';
      throw LocationAccessException(
        'A localização do motorista está imprecisa (erro de cerca de $meters m). Ative a localização precisa antes de ficar online.',
      );
    }
  }

  Future<MapPoint> pointFromAddress(String input, {bool destination = false}) async {
    final value = input.trim();
    if (value.isEmpty) return destination ? fallbackDestination : fallbackPickup;

    final edgePoint = await geocodeWithEdge(value, destination: destination);
    if (edgePoint != null) return edgePoint;


    return _fallbackPointFromSeed(value, destination: destination);
  }

  Future<MapPoint?> geocodeWithEdge(String input, {bool destination = false}) async {
    final value = input.trim();
    if (value.length < 3) return null;

    try {
      final response = await SupabaseService.client.functions.invoke(
        'route_directions',
        body: {
          'action': 'geocode',
          'provider': 'mapbox',
          'address': value,
        },
      ).timeout(const Duration(seconds: 8));

      final data = response.data;
      if (data is Map) {
        final map = Map<String, dynamic>.from(data);
        final location = map['location'] is Map ? Map<String, dynamic>.from(map['location'] as Map) : const <String, dynamic>{};
        final lat = num.tryParse('${map['lat'] ?? location['lat'] ?? ''}')?.toDouble();
        final lng = num.tryParse('${map['lng'] ?? location['lng'] ?? ''}')?.toDouble();
        if (lat != null && lng != null) {
          return MapPoint(
            label: destination ? 'Destino' : 'Origem',
            address: (map['address'] ?? value).toString(),
            lat: lat,
            lng: lng,
          );
        }
      }
    } on FunctionException catch (_) {
      // Edge Function ainda não publicada ou sem secret: usa fallback.
    } catch (_) {
      // Erro temporário: usa fallback.
    }
    return null;
  }

  Future<String?> reverseAddress(double lat, double lng) async {
    try {
      final response = await SupabaseService.client.functions.invoke(
        'route_directions',
        body: {
          'action': 'reverse',
          'provider': 'mapbox',
          'point': {'lat': lat, 'lng': lng},
        },
      ).timeout(const Duration(seconds: 8));
      final data = response.data;
      if (data is Map) {
        final map = Map<String, dynamic>.from(data);
        final address = (map['address'] ?? '').toString().trim();
        if (address.isNotEmpty) return address;
        final rawLocation = map['location'];
        if (rawLocation is Map) {
          final resolved = (rawLocation['address'] ?? '').toString().trim();
          if (resolved.isNotEmpty) return resolved;
        }
      }
    } catch (_) {
      // O mapa continua utilizável mesmo se a geocodificação reversa estiver indisponível.
    }
    return null;
  }

  Future<RoutePreviewModel> buildRealRouteFromAddresses({
    required String pickupAddress,
    required String destinationAddress,
  }) async {
    final pickupText = pickupAddress.trim();
    final destinationText = destinationAddress.trim();

    if (pickupText.isEmpty || destinationText.isEmpty) {
      return buildLocalRoute(
        pickup: fallbackPickup,
        destination: fallbackDestination,
      );
    }

    try {
      final response = await SupabaseService.client.functions.invoke(
        'route_directions',
        body: {
          'provider': 'mapbox',
          'origin_address': pickupText,
          'destination_address': destinationText,
        },
      ).timeout(const Duration(seconds: 12));

      final data = response.data;
      if (data is Map) {
        final map = Map<String, dynamic>.from(data);
        final origin = _pointFromPayload(
              map['origin_point'],
              fallbackAddress: pickupText,
              label: 'Origem',
            ) ??
            await pointFromAddress(pickupText, destination: false);
        final destination = _pointFromPayload(
              map['destination_point'],
              fallbackAddress: destinationText,
              label: 'Destino',
            ) ??
            await pointFromAddress(destinationText, destination: true);
        final preview = _routePreviewFromPayload(
          map,
          pickup: origin,
          destination: destination,
        );
        if (preview != null) return preview;
      }
    } on FunctionException catch (_) {
      // Sem Edge Function/deploy/key: usa fallback local.
    } catch (_) {
      // Sem internet/erro temporário: usa fallback local.
    }

    final pickup = await pointFromAddress(pickupText, destination: false);
    final destination =
        await pointFromAddress(destinationText, destination: true);
    return buildLocalRoute(pickup: pickup, destination: destination);
  }

  Future<RoutePreviewModel> buildSmartRoute({
    required MapPoint pickup,
    required MapPoint destination,
    double? originBearing,
    double? originAccuracyMeters,
    bool allowLocalFallback = true,
    bool includeAlternatives = false,
  }) async {
    try {
      final response = await SupabaseService.client.functions.invoke(
        'route_directions',
        body: {
          'provider': 'mapbox',
          'origin': {'lat': pickup.lat, 'lng': pickup.lng},
          'destination': {'lat': destination.lat, 'lng': destination.lng},
          if (originBearing != null) 'origin_bearing': originBearing,
          if (originAccuracyMeters != null)
            'origin_accuracy_m': originAccuracyMeters,
          'continue_straight': true,
          'alternatives': includeAlternatives,
        },
      ).timeout(const Duration(seconds: 12));

      final data = response.data;
      if (data is Map) {
        final map = Map<String, dynamic>.from(data);
        final origin = _pointFromPayload(
              map['origin_point'],
              fallbackAddress: pickup.address,
              label: pickup.label,
            ) ??
            pickup;
        final destinationPoint = _pointFromPayload(
              map['destination_point'],
              fallbackAddress: destination.address,
              label: destination.label,
            ) ??
            destination;
        final preview = _routePreviewFromPayload(
          map,
          pickup: origin,
          destination: destinationPoint,
        );
        if (preview != null) return preview;
      }
    } on FunctionException catch (_) {
      // Sem Edge Function/deploy/key: usa fallback local com curva suave.
    } catch (_) {
      // Sem internet/erro temporário: usa fallback local com curva suave.
    }

    if (!allowLocalFallback) {
      throw const LocationAccessException(
        'Não foi possível carregar uma rota viária confiável.',
      );
    }
    return buildLocalRoute(pickup: pickup, destination: destination);
  }

  RoutePreviewModel buildLocalRoute({
    required MapPoint pickup,
    required MapPoint destination,
  }) {
    final distance =
        _distanceKm(pickup.lat, pickup.lng, destination.lat, destination.lng);
    final duration = math.max(3, (distance / 28 * 60).round());
    final points = _interpolateRoute(pickup, destination);
    return RoutePreviewModel(
      pickup: pickup,
      destination: destination,
      distanceKm: distance,
      durationMin: duration,
      points: points,
      routeOptions: [
        RouteOptionModel(
          id: 'route-0',
          distanceKm: distance,
          durationMin: duration,
          points: points,
        ),
      ],
      provider: 'local_fallback',
    );
  }

  RoutePreviewModel? _routePreviewFromPayload(
    Map<String, dynamic> map, {
    required MapPoint pickup,
    required MapPoint destination,
  }) {
    if (map['raw_status'] != null && '${map['raw_status']}' != 'OK') {
      return null;
    }

    final primaryPoints = _pointsFromDirectionsPayload(
      map,
      pickup,
      destination,
    );
    if (primaryPoints.length < 2) return null;

    final fallbackDistance =
        _distanceKm(pickup.lat, pickup.lng, destination.lat, destination.lng);
    final distance =
        num.tryParse('${map['distance_km'] ?? ''}')?.toDouble() ??
            fallbackDistance;
    final duration = int.tryParse('${map['duration_min'] ?? ''}') ??
        math.max(3, (distance / 28 * 60).round());
    final primarySteps = _navigationStepsFromPayload(map);
    final primarySpeedLimits = _speedLimitsFromPayload(map);

    final options = <RouteOptionModel>[];
    final rawOptions = map['route_options'];
    if (rawOptions is List) {
      for (var index = 0; index < rawOptions.length; index++) {
        final raw = rawOptions[index];
        if (raw is! Map) continue;
        final item = Map<String, dynamic>.from(raw);
        final points = _pointsFromDirectionsPayload(item, pickup, destination);
        if (points.length < 2) continue;
        final optionDistance =
            num.tryParse('${item['distance_km'] ?? ''}')?.toDouble() ??
                distance;
        final optionDuration =
            int.tryParse('${item['duration_min'] ?? ''}') ?? duration;
        options.add(
          RouteOptionModel(
            id: (item['id'] ?? 'route-$index').toString(),
            distanceKm: optionDistance,
            durationMin: optionDuration,
            points: List<MapPoint>.unmodifiable(points),
            navigationSteps: _navigationStepsFromPayload(item),
            segmentSpeedLimitsKph: _speedLimitsFromPayload(item),
          ),
        );
      }
    }

    if (options.isEmpty) {
      options.add(
        RouteOptionModel(
          id: 'route-0',
          distanceKm: distance,
          durationMin: duration,
          points: List<MapPoint>.unmodifiable(primaryPoints),
          navigationSteps: primarySteps,
          segmentSpeedLimitsKph: primarySpeedLimits,
        ),
      );
    }

    final primary = options.first;
    return RoutePreviewModel(
      pickup: pickup,
      destination: destination,
      distanceKm: primary.distanceKm,
      durationMin: primary.durationMin,
      points: primary.points,
      navigationSteps: primary.navigationSteps,
      segmentSpeedLimitsKph: primary.segmentSpeedLimitsKph,
      routeOptions: List<RouteOptionModel>.unmodifiable(options),
      provider: (map['provider'] ?? 'mapbox').toString(),
    );
  }

  MapPoint? _pointFromPayload(dynamic raw, {required String fallbackAddress, required String label}) {
    if (raw is! Map) return null;
    final item = Map<String, dynamic>.from(raw);
    final lat = num.tryParse('${item['lat'] ?? ''}')?.toDouble();
    final lng = num.tryParse('${item['lng'] ?? ''}')?.toDouble();
    if (lat == null || lng == null) return null;
    return MapPoint(
      label: (item['label'] ?? label).toString(),
      address: (item['address'] ?? fallbackAddress).toString(),
      lat: lat,
      lng: lng,
    );
  }

  List<NavigationStepModel> _navigationStepsFromPayload(
    Map<String, dynamic> map,
  ) {
    final rawSteps = map['navigation_steps'];
    if (rawSteps is! List) return const [];

    final steps = <NavigationStepModel>[];
    for (final raw in rawSteps) {
      if (raw is! Map) continue;
      final item = Map<String, dynamic>.from(raw);
      final rawLocation = item['location'];
      if (rawLocation is! Map) continue;
      final location = Map<String, dynamic>.from(rawLocation);
      final lat = num.tryParse('${location['lat'] ?? ''}')?.toDouble();
      final lng = num.tryParse('${location['lng'] ?? ''}')?.toDouble();
      if (lat == null || lng == null) continue;

      steps.add(
        NavigationStepModel(
          name: (item['name'] ?? '').toString(),
          reference: (item['ref'] ?? '').toString(),
          destinations: (item['destinations'] ?? '').toString(),
          maneuverType: (item['maneuver_type'] ?? 'continue').toString(),
          maneuverModifier:
              (item['maneuver_modifier'] ?? 'straight').toString(),
          instruction: (item['instruction'] ?? '').toString(),
          distanceMeters:
              num.tryParse('${item['distance_m'] ?? ''}')?.toDouble() ?? 0,
          durationSeconds:
              num.tryParse('${item['duration_s'] ?? ''}')?.toDouble() ?? 0,
          bearingBefore:
              num.tryParse('${item['bearing_before'] ?? ''}')?.toDouble() ?? 0,
          bearingAfter:
              num.tryParse('${item['bearing_after'] ?? ''}')?.toDouble() ?? 0,
          location: MapPoint(
            label: 'Manobra',
            address: (item['name'] ?? '').toString(),
            lat: lat,
            lng: lng,
          ),
        ),
      );
    }
    return List<NavigationStepModel>.unmodifiable(steps);
  }

  List<double?> _speedLimitsFromPayload(Map<String, dynamic> map) {
    final raw = map['segment_speed_limits_kph'];
    if (raw is! List) return const [];
    return List<double?>.unmodifiable(
      raw.map((value) {
        if (value == null) return null;
        final parsed = num.tryParse('$value')?.toDouble();
        return parsed != null && parsed > 0 ? parsed : null;
      }),
    );
  }

  List<MapPoint> _pointsFromDirectionsPayload(Map<String, dynamic> map, MapPoint pickup, MapPoint destination) {
    final stepPolylines = map['step_polylines'];
    if (stepPolylines is List && stepPolylines.isNotEmpty) {
      final points = <MapPoint>[];
      for (final item in stepPolylines) {
        final decoded = _decodePolyline(item.toString());
        for (final point in decoded) {
          if (points.isEmpty || _distanceKm(points.last.lat, points.last.lng, point.lat, point.lng) > .005) {
            points.add(point);
          }
        }
      }
      if (points.length >= 2) return points;
    }

    final encodedPolyline = map['polyline']?.toString();
    if (encodedPolyline != null && encodedPolyline.isNotEmpty) {
      final points = _decodePolyline(encodedPolyline);
      if (points.length >= 2) return points;
    }

    final rawPoints = map['points'];
    if (rawPoints is List) {
      final points = <MapPoint>[];
      for (var i = 0; i < rawPoints.length; i++) {
        final item = rawPoints[i];
        if (item is Map) {
          final lat = num.tryParse('${item['lat'] ?? ''}')?.toDouble();
          final lng = num.tryParse('${item['lng'] ?? ''}')?.toDouble();
          if (lat != null && lng != null) {
            points.add(MapPoint(label: 'Rota ${i + 1}', address: '', lat: lat, lng: lng));
          }
        }
      }
      if (points.length >= 2) return points;
    }

    final geometry = map['geometry'];
    if (geometry is Map && geometry['coordinates'] is List) {
      final coords = geometry['coordinates'] as List;
      final points = <MapPoint>[];
      for (var i = 0; i < coords.length; i++) {
        final item = coords[i];
        if (item is List && item.length >= 2) {
          final lng = num.tryParse('${item[0]}')?.toDouble();
          final lat = num.tryParse('${item[1]}')?.toDouble();
          if (lat != null && lng != null) {
            points.add(MapPoint(label: 'Rota ${i + 1}', address: '', lat: lat, lng: lng));
          }
        }
      }
      if (points.length >= 2) return points;
    }

    return _interpolateRoute(pickup, destination);
  }

  List<MapPoint> _decodePolyline(String encoded) {
    final points = <MapPoint>[];
    var index = 0;
    var lat = 0;
    var lng = 0;

    while (index < encoded.length) {
      var shift = 0;
      var result = 0;
      int byte;
      do {
        if (index >= encoded.length) return points;
        byte = encoded.codeUnitAt(index++) - 63;
        result |= (byte & 0x1f) << shift;
        shift += 5;
      } while (byte >= 0x20);
      final dLat = (result & 1) != 0 ? ~(result >> 1) : (result >> 1);
      lat += dLat;

      shift = 0;
      result = 0;
      do {
        if (index >= encoded.length) return points;
        byte = encoded.codeUnitAt(index++) - 63;
        result |= (byte & 0x1f) << shift;
        shift += 5;
      } while (byte >= 0x20);
      final dLng = (result & 1) != 0 ? ~(result >> 1) : (result >> 1);
      lng += dLng;

      points.add(MapPoint(
        label: 'Ponto ${points.length + 1}',
        address: '',
        lat: lat / 1E5,
        lng: lng / 1E5,
      ));
    }
    return points;
  }

  List<MapPoint> _interpolateRoute(MapPoint start, MapPoint end) {
    final points = <MapPoint>[];
    const steps = 48;
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      final curve = math.sin(t * math.pi) * .0024;
      points.add(MapPoint(
        label: 'Ponto ${i + 1}',
        address: '',
        lat: start.lat + (end.lat - start.lat) * t + curve,
        lng: start.lng + (end.lng - start.lng) * t - curve / 2,
      ));
    }
    return points;
  }

  MapPoint _fallbackPointFromSeed(String value, {required bool destination}) {
    final seed = value.codeUnits.fold<int>(0, (sum, code) => sum + code);
    final latOffset = ((seed % 180) - 90) / 10000;
    final lngOffset = (((seed ~/ 3) % 180) - 90) / 10000;
    final base = destination ? fallbackDestination : fallbackPickup;
    return MapPoint(
      label: destination ? 'Destino estimado' : 'Origem estimada',
      address: value,
      lat: base.lat + latOffset,
      lng: base.lng + lngOffset,
    );
  }

  double _distanceKm(double lat1, double lon1, double lat2, double lon2) {
    const earthRadiusKm = 6371.0;
    final dLat = _degToRad(lat2 - lat1);
    final dLon = _degToRad(lon2 - lon1);
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(_degToRad(lat1)) * math.cos(_degToRad(lat2)) *
            math.sin(dLon / 2) * math.sin(dLon / 2);
    final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
    return double.parse((earthRadiusKm * c).toStringAsFixed(2));
  }

  double _degToRad(double deg) => deg * math.pi / 180;
}
