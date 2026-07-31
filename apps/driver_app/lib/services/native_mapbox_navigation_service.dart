import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../core/config/app_env.dart';

/// Ponte isolada entre o Flutter e o Mapbox Navigation SDK nativo do Android.
///
/// O estado da corrida continua no controller Flutter. Esta classe só abre e
/// recebe o retorno da Activity nativa de navegação.
class NativeMapboxNavigationService {
  const NativeMapboxNavigationService();

  static const MethodChannel _channel =
      MethodChannel('riderx/mapbox_native_navigation');

  bool get isSupportedPlatform =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<bool> isAvailable() async {
    if (!isSupportedPlatform) return false;
    try {
      return await _channel.invokeMethod<bool>('isAvailable') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<NativeMapboxNavigationResult> startNavigation({
    required String rideId,
    required String destinationName,
    required double destinationLat,
    required double destinationLng,
    double? originLat,
    double? originLng,
    double? originBearing,
    required bool darkTheme,
    required bool headingToPickup,
  }) async {
    // Desde o Hotfix 10.40.6, a navegação de corrida é embutida na tela
    // principal Flutter por meio do MapWidget nativo. Este retorno mantém
    // compatibilidade com chamadas antigas sem abrir uma segunda Activity.
    return const NativeMapboxNavigationResult(
      completed: true,
      reason: 'embedded_navigation',
    );
  }

  Future<NativeMapboxNavigationResult> startFreeDrive({
    double? originLat,
    double? originLng,
    double? originBearing,
    required bool darkTheme,
  }) async {
    if (!isSupportedPlatform) {
      throw const NativeMapboxNavigationException(
        code: 'unsupported_platform',
        message: 'O Free Drive nativo está disponível primeiro no Android.',
      );
    }
    try {
      final response = await _channel.invokeMapMethod<String, dynamic>(
        'startFreeDrive',
        <String, dynamic>{
          'originLat': originLat,
          'originLng': originLng,
          'originBearing': originBearing,
          'darkTheme': darkTheme,
        }..removeWhere((_, value) => value == null),
      );
      return NativeMapboxNavigationResult(
        completed: response?['completed'] == true,
        reason: response?['reason']?.toString(),
        rideId: response?['rideId']?.toString(),
      );
    } on PlatformException catch (error) {
      throw NativeMapboxNavigationException(
        code: error.code,
        message: error.message ?? 'Não foi possível abrir o Free Drive.',
      );
    } on MissingPluginException {
      throw const NativeMapboxNavigationException(
        code: 'missing_plugin',
        message: 'A ponte Android da navegação nativa não foi registrada.',
      );
    }
  }
}

@immutable
class NativeMapboxNavigationResult {
  final bool completed;
  final String? reason;
  final String? rideId;

  const NativeMapboxNavigationResult({
    required this.completed,
    this.reason,
    this.rideId,
  });
}

class NativeMapboxNavigationException implements Exception {
  final String code;
  final String message;

  const NativeMapboxNavigationException({
    required this.code,
    required this.message,
  });

  @override
  String toString() => message;
}
