import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class PixPaymentLauncher {
  const PixPaymentLauncher._();

  static const MethodChannel _channel = MethodChannel('riderx/payments');

  static Future<bool> openGooglePay(String pixCode) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      return await _channel.invokeMethod<bool>(
            'openGooglePayPix',
            <String, dynamic>{'pixCode': pixCode},
          ) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
