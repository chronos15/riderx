import 'package:flutter_test/flutter_test.dart';
import 'package:uber_client_app/core/maps/app_lat_lng.dart';
import 'package:uber_client_app/utils/client_ride_navigation_policy.dart';

void main() {
  const pickup = LatLng(-20.31, -40.30);
  const destination = LatLng(-20.28, -40.29);

  test('usa mapa nativo apenas com motorista rastreável', () {
    expect(
      ClientRideNavigationPolicy.useNativeTopView(
        nativeSupported: true,
        trackingDriver: true,
        hasDriverPosition: true,
      ),
      isTrue,
    );
    expect(
      ClientRideNavigationPolicy.useNativeTopView(
        nativeSupported: true,
        trackingDriver: true,
        hasDriverPosition: false,
      ),
      isFalse,
    );
  });

  test('antes do embarque o alvo é a coleta', () {
    expect(
      ClientRideNavigationPolicy.navigationTarget(
        rideInProgress: false,
        pickup: pickup,
        destination: destination,
      ),
      pickup,
    );
  });

  test('durante a corrida o alvo é o destino final', () {
    expect(
      ClientRideNavigationPolicy.navigationTarget(
        rideInProgress: true,
        pickup: pickup,
        destination: destination,
      ),
      destination,
    );
  });

  test('a câmera nunca recentraliza automaticamente', () {
    expect(
      ClientRideNavigationPolicy.automaticRecenteringEnabled,
      isFalse,
    );
  });
}
