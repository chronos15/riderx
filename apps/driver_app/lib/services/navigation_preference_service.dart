import 'package:shared_preferences/shared_preferences.dart';

enum NavigationProvider {
  mapbox,
  waze,
  googleMaps,
}

extension NavigationProviderValue on NavigationProvider {
  String get storageValue => switch (this) {
        NavigationProvider.mapbox => 'internal',
        NavigationProvider.waze => 'waze',
        NavigationProvider.googleMaps => 'google_maps',
      };

  static NavigationProvider fromStorage(String? value) => switch (value) {
        'waze' => NavigationProvider.waze,
        'google_maps' => NavigationProvider.googleMaps,
        _ => NavigationProvider.mapbox,
      };
}

class NavigationPreferenceService {
  const NavigationPreferenceService();

  static const _providerKey = 'driver_navigation_provider';
  static const _autoOpenKey = 'driver_navigation_auto_open';
  static const _liveNavigationKey = 'driver_live_navigation_enabled';

  Future<NavigationPreference> load() async {
    final preferences = await SharedPreferences.getInstance();
    return NavigationPreference(
      provider: NavigationProviderValue.fromStorage(
        preferences.getString(_providerKey),
      ),
      autoOpen: preferences.getBool(_autoOpenKey) ?? true,
    );
  }

  Future<bool> loadLiveNavigation() async {
    final preferences = await SharedPreferences.getInstance();
    return preferences.getBool(_liveNavigationKey) ?? false;
  }

  Future<void> saveLiveNavigation(bool enabled) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool(_liveNavigationKey, enabled);
  }

  Future<void> save({
    required NavigationProvider provider,
    required bool autoOpen,
  }) async {
    final preferences = await SharedPreferences.getInstance();
    await Future.wait([
      preferences.setString(_providerKey, provider.storageValue),
      preferences.setBool(_autoOpenKey, autoOpen),
    ]);
  }
}

class NavigationPreference {
  final NavigationProvider provider;
  final bool autoOpen;

  const NavigationPreference({
    required this.provider,
    required this.autoOpen,
  });
}
