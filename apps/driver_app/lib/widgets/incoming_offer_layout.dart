import 'dart:math' as math;

/// A chamada precisa continuar utilizável quando o Android abre o app em uma
/// janela reduzida (modo pop-up, multiwindow ou animação de transição).
bool useCompactIncomingOfferLayout(double windowHeight) => windowHeight < 500;

double incomingOfferAvailableHeight(
  double windowHeight, {
  required double verticalPadding,
}) =>
    math.max(80.0, windowHeight - (verticalPadding * 2)).toDouble();

double incomingOfferCardMaxHeight(double availableHeight) =>
    math.min(720.0, availableHeight).toDouble();
