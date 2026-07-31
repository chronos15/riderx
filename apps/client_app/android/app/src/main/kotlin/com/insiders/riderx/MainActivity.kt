package com.insiders.riderx

import android.content.Intent
import android.net.Uri
import com.example.live_activities.LiveActivityManagerHolder
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    private val paymentsChannel = "riderx/payments"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        LiveActivityManagerHolder.instance =
            RiderXLiveActivityManager(applicationContext)

        flutterEngine.platformViewsController.registry.registerViewFactory(
            "riderx/client_driver_tracking_map",
            RiderXClientRideMapFactory(
                messenger = flutterEngine.dartExecutor.binaryMessenger,
                activity = this,
            ),
        )

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, paymentsChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openGooglePayPix" -> {
                        val pixCode = call.argument<String>("pixCode").orEmpty().trim()
                        result.success(openGooglePayPix(pixCode))
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun openGooglePayPix(pixCode: String): Boolean {
        val walletPackage = "com.google.android.apps.walletnfcrel"

        if (pixCode.isNotBlank()) {
            // A Carteira do Google aceita PIX por QR Code/Copia e Cola no Brasil.
            // Primeiro tenta entregar o payload EMV diretamente pelo esquema pix.
            val pixUri = Uri.Builder()
                .scheme("pix")
                .authority("riderx.app")
                .appendQueryParameter("qr", pixCode)
                .build()
            val pixIntent = Intent(Intent.ACTION_VIEW, pixUri).apply {
                setPackage(walletPackage)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            if (startIfAvailable(pixIntent)) return true

            // Algumas versões da Carteira expõem o fluxo pelo compartilhamento
            // de texto. O código também permanece no clipboard pelo Flutter.
            val shareIntent = Intent(Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(Intent.EXTRA_TEXT, pixCode)
                setPackage(walletPackage)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            if (startIfAvailable(shareIntent)) return true
        }

        packageManager.getLaunchIntentForPackage(walletPackage)?.let { launchIntent ->
            launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            if (startIfAvailable(launchIntent)) return true
        }

        val storeUris = listOf(
            "market://details?id=$walletPackage",
            "https://play.google.com/store/apps/details?id=$walletPackage"
        )
        for (uri in storeUris) {
            if (startIfAvailable(Intent(Intent.ACTION_VIEW, Uri.parse(uri)))) {
                return true
            }
        }
        return false
    }

    private fun startIfAvailable(intent: Intent): Boolean {
        return try {
            if (intent.resolveActivity(packageManager) == null) return false
            startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

}
