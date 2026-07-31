import 'package:flutter_dotenv/flutter_dotenv.dart';

class AppConfigurationException implements Exception {
  const AppConfigurationException(this.message);

  final String message;

  @override
  String toString() => message;
}

class AppEnv {
  static String _read(String name) {
    final fromDefine = String.fromEnvironment(name).trim();
    if (fromDefine.isNotEmpty) return fromDefine;
    return (dotenv.env[name] ?? '').trim();
  }

  static String get supabaseUrl => _normalizeUrl(_read('SUPABASE_URL'));
  static String get supabaseAnonKey => _read('SUPABASE_ANON_KEY');

  static String get mapboxAccessToken => _read('MAPBOX_ACCESS_TOKEN');
  static String get mapboxStyleLight {
    final value = _read('MAPBOX_STYLE_LIGHT');
    return value.isEmpty ? 'mapbox://styles/mapbox/light-v11' : value;
  }

  static String get mapboxStyleDark {
    final value = _read('MAPBOX_STYLE_DARK');
    return value.isEmpty ? 'mapbox://styles/mapbox/dark-v11' : value;
  }

  static String get mapboxNavigationStyleLight {
    final value = _read('MAPBOX_NAVIGATION_STYLE_LIGHT');
    return value.isEmpty
        ? 'mapbox://styles/mapbox/light-v11'
        : value;
  }

  static String get mapboxNavigationStyleDark {
    final value = _read('MAPBOX_NAVIGATION_STYLE_DARK');
    return value.isEmpty
        ? 'mapbox://styles/mapbox/dark-v11'
        : value;
  }

  static double get mapboxVehicleRotationOffset =>
      double.tryParse(_read('MAPBOX_VEHICLE_ROTATION_OFFSET')) ?? 0;

  static String get firebaseApiKey => _read('FIREBASE_API_KEY');
  static String get firebaseAppId => _read('FIREBASE_APP_ID');
  static String get firebaseMessagingSenderId =>
      _read('FIREBASE_MESSAGING_SENDER_ID');
  static String get firebaseProjectId => _read('FIREBASE_PROJECT_ID');
  static String get firebaseStorageBucket => _read('FIREBASE_STORAGE_BUCKET');
  static String get firebaseAuthDomain => _read('FIREBASE_AUTH_DOMAIN');
  static String get firebaseIosBundleId => _read('FIREBASE_IOS_BUNDLE_ID');
  static String get firebaseVapidKey => _read('FIREBASE_VAPID_KEY');

  static bool get hasFirebaseConfig =>
      firebaseApiKey.isNotEmpty &&
      firebaseAppId.isNotEmpty &&
      firebaseMessagingSenderId.isNotEmpty &&
      firebaseProjectId.isNotEmpty;

  static void validateSupabase() {
    final url = supabaseUrl;
    final key = supabaseAnonKey;
    final uri = Uri.tryParse(url);

    if (url.isEmpty || key.isEmpty) {
      throw const AppConfigurationException(
        'SUPABASE_URL e SUPABASE_ANON_KEY não foram configurados no driver_app.',
      );
    }

    if (mapboxAccessToken.isEmpty || !mapboxAccessToken.startsWith('pk.')) {
      throw const AppConfigurationException(
        'MAPBOX_ACCESS_TOKEN ausente ou inválido no driver_app. Use um token público iniciado por pk.',
      );
    }

    if (uri == null ||
        !uri.hasScheme ||
        !uri.hasAuthority ||
        (uri.scheme != 'https' && uri.scheme != 'http')) {
      throw AppConfigurationException(
        'SUPABASE_URL inválida: "$url". Use a URL completa, por exemplo '
        'https://seu-projeto.supabase.co.',
      );
    }
  }

  static String _normalizeUrl(String value) {
    if (value.isEmpty) return '';
    return value.replaceFirst(RegExp(r'/+$'), '');
  }


  static String get publicTrackingBaseUrl {
    final value = _read('PUBLIC_TRACKING_BASE_URL');
    if (value.isNotEmpty) return value.replaceFirst(RegExp(r'/+$'), '');
    final base = Uri.base;
    if (base.hasAuthority && (base.scheme == 'http' || base.scheme == 'https')) {
      return '${base.scheme}://${base.authority}';
    }
    return 'https://seu-app-cliente.vercel.app';
  }
}
