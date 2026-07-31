import '../core/maps/app_lat_lng.dart';

class ClientRideNavigationPolicy {
  const ClientRideNavigationPolicy._();

  /// O mapa nativo só assume a tela quando há uma corrida ativa e uma posição
  /// válida do motorista recebida em tempo real.
  static bool useNativeTopView({
    required bool nativeSupported,
    required bool trackingDriver,
    required bool hasDriverPosition,
  }) =>
      nativeSupported && trackingDriver && hasDriverPosition;

  /// Antes do embarque a rota termina no ponto de coleta. Depois que a corrida
  /// inicia, a rota termina no destino final.
  static LatLng? navigationTarget({
    required bool rideInProgress,
    required LatLng? pickup,
    required LatLng? destination,
  }) =>
      rideInProgress ? destination : pickup;

  /// Regra de UX: atualizações de localização e mudanças de status nunca movem
  /// a câmera do passageiro. Recentrar é sempre uma ação manual.
  static bool get automaticRecenteringEnabled => false;
}
