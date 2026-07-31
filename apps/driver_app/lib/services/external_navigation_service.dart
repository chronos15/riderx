import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

class ExternalNavigationService {
  const ExternalNavigationService();

  Future<bool> openWaze({
    required double lat,
    required double lng,
  }) {
    final uri = Uri.https(
      'waze.com',
      '/ul',
      {
        'll': '$lat,$lng',
        'navigate': 'yes',
        'zoom': '17',
      },
    );
    return _launch(uri);
  }


  /// Abre o Google Maps já no modo de navegação.
  ///
  /// O modo `two-wheeler` é usado quando a corrida está vinculada a moto;
  /// caso contrário, a rota é aberta em `driving`.
  Future<bool> openGoogleMaps({
    required double lat,
    required double lng,
    required bool motorcycle,
  }) {
    final uri = Uri.https(
      'www.google.com',
      '/maps/dir/',
      {
        'api': '1',
        'destination': '$lat,$lng',
        'travelmode': motorcycle ? 'two-wheeler' : 'driving',
        'dir_action': 'navigate',
        'utm_source': 'rider_x_driver',
        'utm_campaign': 'ride_navigation',
      },
    );
    return _launch(uri);
  }

  Future<bool> _launch(Uri uri) async {
    try {
      return await launchUrl(
        uri,
        mode: kIsWeb
            ? LaunchMode.platformDefault
            : LaunchMode.externalApplication,
      );
    } catch (_) {
      return false;
    }
  }
}
