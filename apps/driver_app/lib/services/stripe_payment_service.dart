import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_stripe/flutter_stripe.dart';

class StripePaymentService {
  StripePaymentService._();

  static final StripePaymentService instance = StripePaymentService._();

  Future<bool> presentPaymentSheet({
    required String publishableKey,
    required String paymentIntentClientSecret,
    required String merchantDisplayName,
    required String merchantCountryCode,
    required String environment,
    required bool darkMode,
    String? appleMerchantId,
    String? customerEmail,
  }) async {
    final key = publishableKey.trim();
    final clientSecret = paymentIntentClientSecret.trim();
    if (key.isEmpty || clientSecret.isEmpty) {
      throw Exception('A Stripe não devolveu a configuração segura do pagamento.');
    }

    final isAndroid = defaultTargetPlatform == TargetPlatform.android;
    final isIOS = defaultTargetPlatform == TargetPlatform.iOS;
    if (kIsWeb || (!isAndroid && !isIOS)) {
      throw Exception('O pagamento nativo da Stripe está disponível somente no Android e iOS.');
    }

    final country = merchantCountryCode.trim().isEmpty
        ? 'BR'
        : merchantCountryCode.trim().toUpperCase();
    final appleId = appleMerchantId?.trim() ?? '';

    Stripe.publishableKey = key;
    Stripe.urlScheme = 'riderxdriver';
    if (appleId.isNotEmpty) Stripe.merchantIdentifier = appleId;
    await Stripe.instance.applySettings();

    try {
      await Stripe.instance.initPaymentSheet(
        paymentSheetParameters: SetupPaymentSheetParameters(
          paymentIntentClientSecret: clientSecret,
          merchantDisplayName: merchantDisplayName.trim().isEmpty
              ? 'Rider X'
              : merchantDisplayName.trim(),
          returnURL: 'riderxdriver://stripe-redirect',
          style: darkMode ? ThemeMode.dark : ThemeMode.light,
          primaryButtonLabel: 'Regularizar saldo',
          billingDetails: BillingDetails(
            email: customerEmail?.trim().isEmpty == false
                ? customerEmail!.trim()
                : null,
          ),
          googlePay: isAndroid
              ? PaymentSheetGooglePay(
                  merchantCountryCode: country,
                  testEnv: environment.toLowerCase() != 'production',
                  buttonType: PlatformButtonType.pay,
                )
              : null,
          applePay: isIOS && appleId.isNotEmpty
              ? PaymentSheetApplePay(
                  merchantCountryCode: country,
                  buttonType: PlatformButtonType.pay,
                )
              : null,
        ),
      );
      await Stripe.instance.presentPaymentSheet();
      return true;
    } on StripeException catch (error) {
      if (error.error.code == FailureCode.Canceled) return false;
      final message = error.error.localizedMessage?.trim();
      throw Exception(
        message?.isNotEmpty == true
            ? message
            : 'Não foi possível concluir o pagamento pela Stripe.',
      );
    }
  }
}
