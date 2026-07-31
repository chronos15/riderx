package com.insiders.riderxdriver

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat

object RiderXRideOfferNotification {
    const val CHANNEL_ID = "ride_calls"
    private const val CHANNEL_NAME = "Chamadas de corrida"
    private const val CHANNEL_DESCRIPTION = "Novas solicitações de corrida do Rider X"

    const val ACTION_OPEN = "open"
    const val ACTION_ACCEPT = "accept"
    const val ACTION_REJECT = "reject"

    const val EXTRA_IS_RIDE_OFFER = "riderx_is_ride_offer"
    const val EXTRA_RIDE_OFFER_ID = "riderx_ride_offer_id"
    const val EXTRA_RIDE_REQUEST_ID = "riderx_ride_request_id"
    const val EXTRA_ACTION = "riderx_notification_action"
    const val EXTRA_NOTIFICATION_ID = "riderx_notification_id"
    const val ACTION_FREE_DRIVE_RIDE_OFFER =
        "com.insiders.riderxdriver.action.FREE_DRIVE_RIDE_OFFER"

    fun notificationId(offerId: String): Int = offerId.hashCode() and 0x7fffffff

    fun show(context: Context, data: Map<String, String>) {
        val offerId = data["ride_offer_id"]?.trim().orEmpty()
        if (offerId.isEmpty()) return

        createChannel(context)

        val requestId = data["ride_request_id"]?.trim().orEmpty()
        val notificationId = notificationId(offerId)
        val title = data["title"]?.takeIf { it.isNotBlank() }
            ?: "Nova corrida próxima"
        val body = data["body"]?.takeIf { it.isNotBlank() }
            ?: "Toque para conferir a chamada."
        val passenger = data["passenger_name"]?.takeIf { it.isNotBlank() }
        val pickup = data["pickup_address"]?.takeIf { it.isNotBlank() }
        val destination = data["destination_address"]?.takeIf { it.isNotBlank() }
        val price = data["estimated_price"]?.toDoubleOrNull()
        val distanceToPickup = data["distance_to_pickup_km"]?.toDoubleOrNull()
        val durationSeconds = data["visible_duration_seconds"]
            ?.toIntOrNull()
            ?.coerceIn(5, 120)
            ?: 15
        val soundEnabled = data["sound_enabled"]?.lowercase() != "false"

        val details = buildString {
            if (!passenger.isNullOrBlank()) {
                append("Passageiro: ").append(passenger)
            }
            if (price != null) {
                if (isNotEmpty()) append("\n")
                append("R$ ")
                append(String.format(java.util.Locale("pt", "BR"), "%.2f", price))
            }
            if (distanceToPickup != null) {
                if (isNotEmpty()) append(" • ")
                append(String.format(java.util.Locale("pt", "BR"), "%.1f km até você", distanceToPickup))
            }
            if (!pickup.isNullOrBlank()) {
                if (isNotEmpty()) append("\n")
                append("Embarque: ")
                append(pickup)
            }
            if (!destination.isNullOrBlank()) {
                if (isNotEmpty()) append("\n")
                append("Destino: ")
                append(destination)
            }
            if (isEmpty()) append(body)
        }

        val contentIntent = actionPendingIntent(
            context = context,
            offerId = offerId,
            requestId = requestId,
            action = ACTION_OPEN,
            notificationId = notificationId,
            requestCodeOffset = 0,
        )
        val rejectIntent = actionPendingIntent(
            context = context,
            offerId = offerId,
            requestId = requestId,
            action = ACTION_REJECT,
            notificationId = notificationId,
            requestCodeOffset = 1,
        )
        val acceptIntent = actionPendingIntent(
            context = context,
            offerId = offerId,
            requestId = requestId,
            action = ACTION_ACCEPT,
            notificationId = notificationId,
            requestCodeOffset = 2,
        )

        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setColor(Color.rgb(47, 128, 237))
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(details))
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(NotificationCompat.CATEGORY_TRANSPORT)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setContentIntent(contentIntent)
            .setAutoCancel(true)
            .setOnlyAlertOnce(false)
            .setSilent(!soundEnabled)
            .setTimeoutAfter(durationSeconds * 1_000L)
            .setVibrate(longArrayOf(0L, 450L, 220L, 450L))
            .addAction(0, "Recusar", rejectIntent)
            .addAction(0, "Aceitar", acceptIntent)
            .build()

        // O Free Drive é uma Activity Android separada e fica acima do Flutter.
        // O broadcast restrito ao pacote permite que ela mostre a chamada sobre
        // o mapa, sem depender do heads-up do fabricante do aparelho.
        showInForegroundFreeDrive(context, data)

        try {
            NotificationManagerCompat.from(context).notify(notificationId, notification)
        } catch (_: SecurityException) {
            // Android 13+: mesmo sem POST_NOTIFICATIONS, a oferta continua
            // aparecendo dentro do Free Drive enquanto ele estiver visível.
        }
    }

    fun showInForegroundFreeDrive(
        context: Context,
        data: Map<String, String>,
    ) {
        val intent = Intent(ACTION_FREE_DRIVE_RIDE_OFFER).apply {
            setPackage(context.packageName)
            data.forEach { (key, value) -> putExtra(key, value) }
        }
        context.sendBroadcast(intent)
    }

    fun cancel(context: Context, offerId: String) {
        if (offerId.isBlank()) return
        NotificationManagerCompat.from(context).cancel(notificationId(offerId))
    }

    private fun actionPendingIntent(
        context: Context,
        offerId: String,
        requestId: String,
        action: String,
        notificationId: Int,
        requestCodeOffset: Int,
    ): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(EXTRA_IS_RIDE_OFFER, true)
            putExtra(EXTRA_RIDE_OFFER_ID, offerId)
            putExtra(EXTRA_RIDE_REQUEST_ID, requestId)
            putExtra(EXTRA_ACTION, action)
            putExtra(EXTRA_NOTIFICATION_ID, notificationId)
        }
        val requestCode = (notificationId + requestCodeOffset) and 0x7fffffff
        return PendingIntent.getActivity(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun createChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val channel = NotificationChannel(
            CHANNEL_ID,
            CHANNEL_NAME,
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            description = CHANNEL_DESCRIPTION
            enableVibration(true)
            vibrationPattern = longArrayOf(0L, 450L, 220L, 450L)
            lockscreenVisibility = android.app.Notification.VISIBILITY_PUBLIC
            setShowBadge(true)
        }
        manager.createNotificationChannel(channel)
    }
}
