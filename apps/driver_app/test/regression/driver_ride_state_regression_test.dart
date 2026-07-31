import 'package:flutter_test/flutter_test.dart';
import 'package:uber_driver_app/models/ride_model.dart';
import 'package:uber_driver_app/models/ride_request_model.dart';

void main() {
  group('regressão do estado da corrida do motorista', () {
    test('oferta preserva pagamento híbrido e estimativas', () {
      final request = RideRequestModel.fromMap({
        'id': 'request-1',
        'client_id': 'client-1',
        'status': 'searching',
        'pickup_address': 'Origem',
        'destination_address': 'Destino',
        'estimated_distance_km': 4.3,
        'estimated_duration_min': '16',
        'estimated_price': 18.75,
        'payment_method': 'cash',
        'payment_timing': 'postpaid',
        'payment_channel': 'physical',
      });

      expect(request.status, 'searching');
      expect(request.estimatedDistanceKm, 4.3);
      expect(request.estimatedDurationMin, 16);
      expect(request.estimatedPrice, 18.75);
      expect(request.paymentMethod, 'cash');
      expect(request.paymentTiming, 'postpaid');
      expect(request.paymentChannel, 'physical');
    });

    test('corrida restaura embarque, segurança e finalização antecipada', () {
      final ride = RideModel.fromMap({
        'id': 'ride-1',
        'ride_request_id': 'request-1',
        'client_id': 'client-1',
        'driver_id': 'driver-1',
        'status': 'in_progress',
        'pickup_lat': '-16.6799',
        'pickup_lng': '-49.2550',
        'destination_lat': '-16.6860',
        'destination_lng': '-49.2700',
        'boarding_code': '4821',
        'actual_distance_km': '2.25',
        'actual_duration_min': '9',
        'distance_to_destination_m': '870.5',
        'early_finish': true,
        'finish_reason_code': 'client_requested',
        'emergency_active': true,
        'safety_status': 'incident_reported',
      });

      expect(ride.status, 'in_progress');
      expect(ride.boardingCode, '4821');
      expect(ride.pickupLat, closeTo(-16.6799, .000001));
      expect(ride.actualDistanceKm, 2.25);
      expect(ride.actualDurationMin, 9);
      expect(ride.distanceToDestinationM, 870.5);
      expect(ride.earlyFinish, isTrue);
      expect(ride.finishReasonCode, 'client_requested');
      expect(ride.emergencyActive, isTrue);
      expect(ride.safetyStatus, 'incident_reported');
    });
  });
}
