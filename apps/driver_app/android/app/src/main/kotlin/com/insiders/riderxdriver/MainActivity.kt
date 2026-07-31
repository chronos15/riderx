package com.insiders.riderxdriver

import android.app.Activity
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import com.mapbox.navigation.core.MapboxNavigation
import com.mapbox.navigation.core.lifecycle.MapboxNavigationApp
import com.mapbox.navigation.core.lifecycle.MapboxNavigationObserver
import com.mapbox.navigation.core.lifecycle.requireMapboxNavigation
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    private companion object {
        const val NAVIGATION_CHANNEL = "riderx/mapbox_native_navigation"
        const val RIDE_OFFER_NOTIFICATION_CHANNEL = "riderx/ride_offer_notifications"
        const val NAVIGATION_REQUEST_CODE = 10392
    }

    private val mapboxNavigation: MapboxNavigation by requireMapboxNavigation(
        onResumedObserver = object : MapboxNavigationObserver {
            override fun onAttached(mapboxNavigation: MapboxNavigation) = Unit
            override fun onDetached(mapboxNavigation: MapboxNavigation) = Unit
        },
        onInitialize = {
            if (!MapboxNavigationApp.isSetup()) {
                MapboxNavigationApp.setup(RiderXNavigationOptions.build(this))
            }
        },
    )

    private var pendingNavigationResult: MethodChannel.Result? = null
    private var rideOfferNotificationChannel: MethodChannel? = null
    private var pendingRideOfferAction: Map<String, String>? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // O mapa ativo da corrida usa a mesma base nativa do Free Drive,
        // embutida sob a UI Flutter. Não abre uma segunda Activity.
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "riderx/embedded_free_drive_navigation",
            RiderXEmbeddedFreeDriveMapFactory(
                messenger = flutterEngine.dartExecutor.binaryMessenger,
                activity = this,
                navigationProvider = { mapboxNavigation },
            ),
        )

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            NAVIGATION_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "isAvailable" -> result.success(true)
                "startNavigation" -> result.success(
                    mapOf(
                        "resultCode" to Activity.RESULT_OK,
                        "completed" to true,
                        "reason" to "embedded_navigation",
                    ),
                )
                "startFreeDrive" -> startNativeFreeDrive(call, result)
                else -> result.notImplemented()
            }
        }

        rideOfferNotificationChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            RIDE_OFFER_NOTIFICATION_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "consumePendingAction" -> {
                        val pending = pendingRideOfferAction ?: rideOfferActionFromIntent(intent)
                        pendingRideOfferAction = null
                        clearRideOfferIntent(intent)
                        result.success(pending)
                    }
                    "clearPendingAction" -> {
                        pendingRideOfferAction = null
                        clearRideOfferIntent(intent)
                        result.success(true)
                    }
                    "cancelOfferNotification" -> {
                        val offerId = call.argument<String>("ride_offer_id")?.trim().orEmpty()
                        RiderXRideOfferNotification.cancel(this@MainActivity, offerId)
                        result.success(true)
                    }
                    "showOfferInFreeDrive" -> {
                        val data = (call.arguments as? Map<*, *>)
                            ?.entries
                            ?.mapNotNull { (key, value) ->
                                val normalizedKey = key?.toString()?.trim().orEmpty()
                                if (normalizedKey.isEmpty() || value == null) null
                                else normalizedKey to value.toString()
                            }
                            ?.toMap()
                            .orEmpty()
                        RiderXRideOfferNotification.showInForegroundFreeDrive(
                            this@MainActivity,
                            data,
                        )
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        }

        captureRideOfferAction(intent, notifyFlutter = false)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        captureRideOfferAction(intent, notifyFlutter = true)
    }

    private fun captureRideOfferAction(intent: Intent?, notifyFlutter: Boolean) {
        val action = rideOfferActionFromIntent(intent) ?: return
        pendingRideOfferAction = action

        action["notification_id"]?.toIntOrNull()?.let { notificationId ->
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            manager.cancel(notificationId)
        }

        if (notifyFlutter) {
            rideOfferNotificationChannel?.invokeMethod("rideOfferAction", action)
        }
    }

    private fun rideOfferActionFromIntent(intent: Intent?): Map<String, String>? {
        if (intent == null || !intent.getBooleanExtra(RiderXRideOfferNotification.EXTRA_IS_RIDE_OFFER, false)) {
            return null
        }

        val offerId = intent.getStringExtra(RiderXRideOfferNotification.EXTRA_RIDE_OFFER_ID)
            ?.trim()
            .orEmpty()
        if (offerId.isEmpty()) return null

        return buildMap {
            put("screen", "ride_offer")
            put("ride_offer_id", offerId)
            intent.getStringExtra(RiderXRideOfferNotification.EXTRA_RIDE_REQUEST_ID)
                ?.takeIf { it.isNotBlank() }
                ?.let { put("ride_request_id", it) }
            put(
                "notification_action",
                intent.getStringExtra(RiderXRideOfferNotification.EXTRA_ACTION)
                    ?.takeIf { it.isNotBlank() }
                    ?: RiderXRideOfferNotification.ACTION_OPEN,
            )
            put(
                "notification_id",
                intent.getIntExtra(
                    RiderXRideOfferNotification.EXTRA_NOTIFICATION_ID,
                    RiderXRideOfferNotification.notificationId(offerId),
                ).toString(),
            )
        }
    }

    private fun clearRideOfferIntent(intent: Intent?) {
        intent ?: return
        intent.removeExtra(RiderXRideOfferNotification.EXTRA_IS_RIDE_OFFER)
        intent.removeExtra(RiderXRideOfferNotification.EXTRA_RIDE_OFFER_ID)
        intent.removeExtra(RiderXRideOfferNotification.EXTRA_RIDE_REQUEST_ID)
        intent.removeExtra(RiderXRideOfferNotification.EXTRA_ACTION)
        intent.removeExtra(RiderXRideOfferNotification.EXTRA_NOTIFICATION_ID)
    }

    private fun startNativeFreeDrive(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        if (pendingNavigationResult != null) {
            result.error(
                "navigation_already_open",
                "O Free Drive nativo já está aberto.",
                null,
            )
            return
        }

        val navigationIntent = Intent(this, RiderXFreeDriveActivity::class.java).apply {
            call.numberArgument("originLat")?.let {
                putExtra(RiderXNavigationActivity.EXTRA_ORIGIN_LAT, it)
            }
            call.numberArgument("originLng")?.let {
                putExtra(RiderXNavigationActivity.EXTRA_ORIGIN_LNG, it)
            }
            call.numberArgument("originBearing")?.let {
                putExtra(RiderXNavigationActivity.EXTRA_ORIGIN_BEARING, it)
            }
            putExtra(
                RiderXNavigationActivity.EXTRA_DARK_THEME,
                call.argument<Boolean>("darkTheme") ?: false,
            )
        }

        pendingNavigationResult = result
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(navigationIntent, NAVIGATION_REQUEST_CODE)
        } catch (error: Throwable) {
            pendingNavigationResult = null
            result.error(
                "native_free_drive_launch_failed",
                "Não foi possível abrir o Free Drive nativo: ${error.message}",
                error.javaClass.simpleName,
            )
        }
    }

    @Deprecated("Deprecated in Android API 30, mantido para compatibilidade com FlutterFragmentActivity")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)

        if (requestCode != NAVIGATION_REQUEST_CODE) return

        val flutterResult = pendingNavigationResult
        pendingNavigationResult = null

        flutterResult?.success(
            mapOf(
                "resultCode" to resultCode,
                "completed" to (resultCode == Activity.RESULT_OK),
                "reason" to data?.getStringExtra(
                    RiderXNavigationActivity.EXTRA_RESULT_REASON,
                ),
                "rideId" to data?.getStringExtra(
                    RiderXNavigationActivity.EXTRA_RIDE_ID,
                ),
            ),
        )
    }

    private fun MethodCall.numberArgument(name: String): Double? =
        argument<Number>(name)?.toDouble()

    override fun onDestroy() {
        pendingNavigationResult?.error(
            "activity_destroyed",
            "A tela principal foi encerrada antes do retorno da navegação.",
            null,
        )
        pendingNavigationResult = null
        rideOfferNotificationChannel = null
        super.onDestroy()
    }
}
