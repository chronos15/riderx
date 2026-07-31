import 'package:flutter_test/flutter_test.dart';
import 'package:uber_driver_app/widgets/incoming_offer_layout.dart';

void main() {
  group('layout da chamada recebida', () {
    test('usa fallback compacto em janela baixa', () {
      expect(useCompactIncomingOfferLayout(220), isTrue);
      expect(
        incomingOfferAvailableHeight(220, verticalPadding: 8),
        204,
      );
    });

    test('mantém card completo em tela normal', () {
      expect(useCompactIncomingOfferLayout(800), isFalse);
      expect(
        incomingOfferAvailableHeight(800, verticalPadding: 14),
        772,
      );
      expect(incomingOfferCardMaxHeight(772), 720);
    });

    test('não ultrapassa uma janela extremamente baixa', () {
      expect(
        incomingOfferAvailableHeight(100, verticalPadding: 8),
        84,
      );
      expect(incomingOfferCardMaxHeight(84), 84);
    });
  });
}
