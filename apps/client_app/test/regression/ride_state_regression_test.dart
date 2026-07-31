import 'package:flutter_test/flutter_test.dart';
import 'package:uber_client_app/models/ride_model.dart';
import 'package:uber_client_app/models/ride_request_model.dart';

void main() {
  group('regressão do estado da corrida do cliente', () {
    test('restaura agenda, passageiro, pagamento e revisão de rota', () {
      final request = RideRequestModel.fromMap({
        'id': 'request-1',
        'client_id': 'client-1',
        'status': 'scheduled',
        'route_revision': '4',
        'last_route_change_at': '2026-07-30T12:00:00Z',
        'passenger_name': 'Passageiro Teste',
        'passenger_phone': '62999999999',
        'scheduled_for': '2026-08-01T12:30:00Z',
        'schedule_status': 'scheduled',
        'schedule_confirmation_status': 'pending',
        'pickup_lat': '-16.6799',
        'pickup_lng': -49.255,
        'destination_lat': '-16.6860',
        'destination_lng': '-49.2700',
        'estimated_duration_min': '12',
        'payment_method': 'cash',
        'payment_timing': 'postpaid',
        'payment_channel': 'physical',
        'operation_snapshot': {'search_timeout_minutes': 5},
      });

      expect(request.status, 'scheduled');
      expect(request.routeRevision, 4);
      expect(request.passengerName, 'Passageiro Teste');
      expect(request.scheduledFor, isNotNull);
      expect(request.scheduleStatus, 'scheduled');
      expect(request.scheduleConfirmationStatus, 'pending');
      expect(request.pickupLat, closeTo(-16.6799, .000001));
      expect(request.destinationLng, closeTo(-49.27, .000001));
      expect(request.estimatedDurationMin, 12);
      expect(request.paymentTiming, 'postpaid');
      expect(request.operationSnapshot?['search_timeout_minutes'], 5);
    });

    test('mutação de rota preserva dados financeiros e do passageiro', () {
      final original = RideRequestModel(
        id: 'request-2',
        clientId: 'client-2',
        status: 'searching',
        routeRevision: 1,
        passengerName: 'Maria',
        passengerPhone: '62999999999',
        pickupAddress: 'Origem antiga',
        destinationAddress: 'Destino antigo',
        estimatedPrice: 20,
        paymentMethod: 'card',
        paymentTiming: 'prepaid',
        paymentChannel: 'online',
        paymentStatus: 'paid',
      );

      final changed = original.copyWithRouteMutation(
        pickupAddress: 'Origem nova',
        destinationAddress: 'Destino novo',
        estimatedPrice: 23.50,
        routeRevision: 2,
      );

      expect(changed.pickupAddress, 'Origem nova');
      expect(changed.destinationAddress, 'Destino novo');
      expect(changed.estimatedPrice, 23.50);
      expect(changed.routeRevision, 2);
      expect(changed.passengerName, 'Maria');
      expect(changed.paymentMethod, 'card');
      expect(changed.paymentTiming, 'prepaid');
      expect(changed.paymentStatus, 'paid');
    });

    test('corrida concluída restaura valores numéricos enviados como texto', () {
      final ride = RideModel.fromMap({
        'id': 'ride-1',
        'ride_request_id': 'request-1',
        'client_id': 'client-1',
        'driver_id': 'driver-1',
        'status': 'completed',
        'distance_km': '8.45',
        'duration_min': '24',
        'final_price': '31.90',
        'platform_fee': '6.38',
        'driver_earning': '25.52',
        'actual_distance_km': '8.51',
        'actual_duration_min': '25',
        'early_finish': false,
      });

      expect(ride.status, 'completed');
      expect(ride.distanceKm, 8.45);
      expect(ride.durationMin, 24);
      expect(ride.finalPrice, 31.90);
      expect(ride.platformFee, 6.38);
      expect(ride.driverEarning, 25.52);
      expect(ride.actualDistanceKm, 8.51);
      expect(ride.actualDurationMin, 25);
    });
  });
}
