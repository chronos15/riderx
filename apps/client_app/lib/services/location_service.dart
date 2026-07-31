import 'dart:math' as math;
import 'package:geolocator/geolocator.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/map_point_model.dart';
import '../models/pickup_candidate_model.dart';
import 'supabase_service.dart';


class LocationSuggestion {
  final String id;
  final String title;
  final String subtitle;
  final String address;
  final double? lat;
  final double? lng;
  final double? distanceKm;
  final String provider;

  const LocationSuggestion({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.address,
    this.lat,
    this.lng,
    this.distanceKm,
    this.provider = 'mapbox',
  });

  factory LocationSuggestion.fromJson(Map<String, dynamic> json) {
    return LocationSuggestion(
      id: (json['id'] ?? json['place_id'] ?? json['address'] ?? '').toString(),
      title: (json['title'] ?? json['name'] ?? json['address'] ?? '').toString(),
      subtitle: (json['subtitle'] ?? json['display_name'] ?? '').toString(),
      address: (json['address'] ?? json['display_name'] ?? json['title'] ?? '').toString(),
      lat: num.tryParse('${json['lat'] ?? ''}')?.toDouble(),
      lng: num.tryParse('${json['lng'] ?? json['lon'] ?? ''}')?.toDouble(),
      distanceKm: num.tryParse('${json['distance_km'] ?? ''}')?.toDouble(),
      provider: (json['provider'] ?? 'mapbox').toString(),
    );
  }
}


class LocationAccessException implements Exception {
  final String message;

  const LocationAccessException(this.message);

  @override
  String toString() => message;
}

class LocationService {
  static String newPlacesSessionToken() {
    final time = DateTime.now().microsecondsSinceEpoch;
    final random = math.Random.secure().nextInt(0x7fffffff);
    return '$time-$random';
  }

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

  Future<MapPoint> currentPosition({String addressLabel = 'Minha localização atual'}) async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      throw const LocationAccessException(
        'Ative a localização do dispositivo para usar sua posição atual.',
      );
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }

    if (permission == LocationPermission.deniedForever) {
      throw const LocationAccessException(
        'A permissão de localização está bloqueada. Libere a localização precisa nas configurações do navegador ou dispositivo.',
      );
    }
    if (permission == LocationPermission.denied) {
      throw const LocationAccessException(
        'Permissão de localização não concedida. Informe a origem manualmente ou use o pino no mapa.',
      );
    }

    Position? position;
    try {
      position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.bestForNavigation,
        timeLimit: const Duration(seconds: 15),
      );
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
        'Não foi possível obter uma localização confiável. Tente novamente ou escolha a origem no mapa.',
      );
    }

    _validatePosition(position);

    final address = await reverseAddress(position.latitude, position.longitude);
    return MapPoint(
      label: addressLabel,
      address: address ?? addressLabel,
      lat: position.latitude,
      lng: position.longitude,
    );
  }

  Future<MapPoint?> lastKnownSearchCenter() async {
    try {
      final permission = await Geolocator.checkPermission();
      if (permission != LocationPermission.always &&
          permission != LocationPermission.whileInUse) {
        return null;
      }
      final position = await Geolocator.getLastKnownPosition();
      if (position == null ||
          !position.latitude.isFinite ||
          !position.longitude.isFinite ||
          position.latitude.abs() > 90 ||
          position.longitude.abs() > 180) {
        return null;
      }
      return MapPoint(
        label: 'Próximo de mim',
        address: 'Localização de referência',
        lat: position.latitude,
        lng: position.longitude,
      );
    } catch (_) {
      return null;
    }
  }

  static bool _isRecentAndAccurate(Position? position) {
    if (position == null) return false;
    final timestamp = position.timestamp;
    final recent = timestamp == null ||
        DateTime.now().difference(timestamp.toLocal()).abs() <=
            const Duration(minutes: 2);
    return recent && position.accuracy.isFinite && position.accuracy <= 800;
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
        'O dispositivo retornou uma coordenada inválida. Tente novamente.',
      );
    }

    if (!position.accuracy.isFinite || position.accuracy > 800) {
      final meters = position.accuracy.isFinite
          ? position.accuracy.round().toString()
          : 'muitos';
      throw LocationAccessException(
        'A localização recebida é apenas aproximada (erro de cerca de $meters m). Ative a localização precisa ou selecione o ponto no mapa.',
      );
    }
  }


  Future<List<LocationSuggestion>> searchPlaces(
    String input, {
    MapPoint? near,
    String? sessionToken,
  }) async {
    final query = input.trim();
    if (query.length < 2) return const [];

    try {
      final response = await SupabaseService.client.functions.invoke(
        'places_autocomplete',
        body: {
          'provider': 'mapbox',
          'query': query,
          'country': 'br',
          if (sessionToken != null && sessionToken.isNotEmpty)
            'session_token': sessionToken,
          if (near != null)
            'proximity': {
              'lat': near.lat,
              'lng': near.lng,
            },
        },
      ).timeout(const Duration(seconds: 7));

      final data = response.data;
      if (data is Map) {
        final map = Map<String, dynamic>.from(data);
        final raw = map['suggestions'];
        if (raw is List) {
          final suggestions = raw
              .whereType<Map>()
              .map((item) => LocationSuggestion.fromJson(Map<String, dynamic>.from(item)))
              .where((item) => item.title.trim().isNotEmpty || item.address.trim().isNotEmpty)
              .take(8)
              .toList();
          return suggestions;
        }
      }
    } on FunctionException catch (_) {
      // A interface apresenta o estado vazio sem reciclar locais fictícios.
    } catch (_) {
      // Erro temporário: não mistura resultados antigos com a nova busca.
    }

    return const [];
  }

  Future<List<PickupCandidateModel>> pickupCandidates({
    required MapPoint pickup,
    required MapPoint destination,
  }) async {
    try {
      final response = await SupabaseService.client.functions.invoke(
        'route_directions',
        body: {
          'action': 'pickup_candidates',
          'origin': {'lat': pickup.lat, 'lng': pickup.lng},
          'destination': {
            'lat': destination.lat,
            'lng': destination.lng,
          },
        },
      ).timeout(const Duration(seconds: 14));
      final data = response.data;
      if (data is Map) {
        final raw = Map<String, dynamic>.from(data)['candidates'];
        if (raw is List) {
          return raw
              .whereType<Map>()
              .map((item) => PickupCandidateModel.fromMap(
                    Map<String, dynamic>.from(item),
                  ))
              .where((item) =>
                  item.lat.isFinite &&
                  item.lng.isFinite &&
                  item.lat.abs() <= 90 &&
                  item.lng.abs() <= 180)
              .take(3)
              .toList(growable: false);
        }
      }
    } catch (_) {
      // O ponto exato escolhido pelo passageiro continua disponível como fallback.
    }
    return [
      PickupCandidateModel(
        id: 'pickup-current',
        label: 'Local informado',
        address: pickup.address,
        lat: pickup.lat,
        lng: pickup.lng,
        walkingDistanceM: 0,
        routeDistanceKm: 0,
        routeDurationMin: 0,
      ),
    ];
  }

  Future<MapPoint> reversePoint(double lat, double lng, {required bool destination}) async {
    final address = await reverseAddress(lat, lng) ?? 'Ponto selecionado no mapa';
    return MapPoint(
      label: destination ? 'Destino' : 'Origem',
      address: address,
      lat: lat,
      lng: lng,
    );
  }

  Future<MapPoint> pointFromSuggestion(
    LocationSuggestion suggestion, {
    required bool destination,
    String? sessionToken,
  }) async {
    if (suggestion.lat != null && suggestion.lng != null) {
      return MapPoint(
        label: destination ? 'Destino' : 'Origem',
        address: suggestion.address.isNotEmpty ? suggestion.address : suggestion.title,
        lat: suggestion.lat!,
        lng: suggestion.lng!,
      );
    }

    if (suggestion.provider == 'mapbox' && suggestion.id.isNotEmpty) {
      try {
        final response = await SupabaseService.client.functions.invoke(
          'places_autocomplete',
          body: {
            'action': 'resolve',
            'provider': 'mapbox',
            'place_id': suggestion.id,
            'country': 'br',
            if (sessionToken != null && sessionToken.isNotEmpty)
              'session_token': sessionToken,
          },
        ).timeout(const Duration(seconds: 7));

        final data = response.data;
        if (data is Map) {
          final root = Map<String, dynamic>.from(data);
          final rawLocation = root['location'];
          if (rawLocation is Map) {
            final location = Map<String, dynamic>.from(rawLocation);
            final lat = num.tryParse('${location['lat'] ?? ''}')?.toDouble();
            final lng = num.tryParse('${location['lng'] ?? ''}')?.toDouble();
            if (lat != null && lng != null) {
              final resolvedAddress =
                  (location['address'] ?? suggestion.address).toString().trim();
              return MapPoint(
                label: destination ? 'Destino' : 'Origem',
                address: resolvedAddress.isNotEmpty
                    ? resolvedAddress
                    : suggestion.address,
                lat: lat,
                lng: lng,
              );
            }
          }
        }
      } catch (_) {
        // Se o detalhe do Mapbox falhar, tenta a geocodificação textual abaixo.
      }
    }

    return pointFromAddress(suggestion.address.isNotEmpty ? suggestion.address : suggestion.title, destination: destination);
  }

  Future<MapPoint> pointFromAddress(String input, {bool destination = false}) async {
    final value = input.trim();
    if (value.isEmpty) return destination ? fallbackDestination : fallbackPickup;

    final edgePoint = await geocodeWithEdge(value, destination: destination);
    if (edgePoint != null) return edgePoint;


    throw const LocationAccessException(
      'Sem locais encontrados para o endereço informado.',
    );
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
      return buildLocalRoute(pickup: fallbackPickup, destination: fallbackDestination);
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
        final origin = _pointFromPayload(map['origin_point'], fallbackAddress: pickupText, label: 'Origem') ?? await pointFromAddress(pickupText, destination: false);
        final dest = _pointFromPayload(map['destination_point'], fallbackAddress: destinationText, label: 'Destino') ?? await pointFromAddress(destinationText, destination: true);
        final distance = num.tryParse('${map['distance_km'] ?? ''}');
        final duration = int.tryParse('${map['duration_min'] ?? ''}');
        final points = _pointsFromDirectionsPayload(map, origin, dest);

        if (points.length >= 2 && (map['raw_status'] == null || '${map['raw_status']}' == 'OK')) {
          return RoutePreviewModel(
            pickup: origin,
            destination: dest,
            distanceKm: (distance ?? _distanceKm(origin.lat, origin.lng, dest.lat, dest.lng)).toDouble(),
            durationMin: duration ?? math.max(3, (((distance ?? 1).toDouble()) / 28 * 60).round()).toInt(),
            points: points,
            provider: (map['provider'] ?? 'mapbox').toString(),
          );
        }
      }
    } on FunctionException catch (_) {
      // Sem Edge Function/deploy/key: usa fallback local.
    } catch (_) {
      // Sem internet/erro temporário: usa fallback local.
    }

    final pickup = await pointFromAddress(pickupText, destination: false);
    final destination = await pointFromAddress(destinationText, destination: true);
    return buildLocalRoute(pickup: pickup, destination: destination);
  }

  Future<RoutePreviewModel> buildSmartRoute({
    required MapPoint pickup,
    required MapPoint destination,
    double? originBearing,
    double? originAccuracyMeters,
    bool allowLocalFallback = true,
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
        },
      ).timeout(const Duration(seconds: 10));

      final data = response.data;
      if (data is Map) {
        final map = Map<String, dynamic>.from(data);
        final distance = num.tryParse('${map['distance_km'] ?? ''}');
        final duration = int.tryParse('${map['duration_min'] ?? ''}');
        final origin = _pointFromPayload(map['origin_point'], fallbackAddress: pickup.address, label: pickup.label) ?? pickup;
        final dest = _pointFromPayload(map['destination_point'], fallbackAddress: destination.address, label: destination.label) ?? destination;
        final points = _pointsFromDirectionsPayload(map, origin, dest);
        if (points.length >= 2 && (map['raw_status'] == null || '${map['raw_status']}' == 'OK')) {
          return RoutePreviewModel(
            pickup: origin,
            destination: dest,
            distanceKm: (distance ?? _distanceKm(origin.lat, origin.lng, dest.lat, dest.lng)).toDouble(),
            durationMin: duration ?? math.max(3, (((distance ?? 1).toDouble()) / 28 * 60).round()).toInt(),
            points: points,
            provider: (map['provider'] ?? 'mapbox').toString(),
          );
        }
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

  RoutePreviewModel buildLocalRoute({required MapPoint pickup, required MapPoint destination}) {
    final distance = _distanceKm(pickup.lat, pickup.lng, destination.lat, destination.lng);
    final duration = math.max(3, (distance / 28 * 60).round());
    return RoutePreviewModel(
      pickup: pickup,
      destination: destination,
      distanceKm: distance,
      durationMin: duration,
      points: _interpolateRoute(pickup, destination),
      provider: 'local_fallback',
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
