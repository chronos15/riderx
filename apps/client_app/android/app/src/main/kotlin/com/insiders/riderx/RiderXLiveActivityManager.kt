package com.insiders.riderx

import com.insiders.riderx.R
import android.app.Notification
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.os.Build
import android.view.View
import android.widget.RemoteViews
import com.example.live_activities.LiveActivityManager
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.net.HttpURLConnection
import java.net.URL

class RiderXLiveActivityManager(context: Context) : LiveActivityManager(context) {
   private val appContext: Context = context.applicationContext
private var avatarSource = ""
private var avatarBitmap: Bitmap? = null
private var vehicleSource = ""
private var vehicleBitmap: Bitmap? = null

private val launchIntent: Intent = Intent().apply {
    setClassName(
        appContext.packageName,
        "${appContext.packageName}.MainActivity",
    )
    addFlags(
        Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or
            Intent.FLAG_ACTIVITY_SINGLE_TOP,
    )
}

private val pendingIntent: PendingIntent = PendingIntent.getActivity(
    appContext,
    901,
    launchIntent,
    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
)

    private fun text(data: Map<String, Any>, key: String, fallback: String = "") =
        data[key]?.toString()?.takeIf { it.isNotBlank() } ?: fallback

    private fun number(data: Map<String, Any>, key: String, fallback: Int = 0) =
        (data[key] as? Number)?.toInt() ?: data[key]?.toString()?.toIntOrNull() ?: fallback

    private suspend fun loadBitmap(source: String): Bitmap? = withContext(Dispatchers.IO) {
        if (source.isBlank()) return@withContext null
        try {
            val bitmap = if (source.startsWith("http://") || source.startsWith("https://")) {
                val connection = URL(source).openConnection() as HttpURLConnection
                connection.connectTimeout = 3500
                connection.readTimeout = 3500
                connection.doInput = true
                connection.connect()
                connection.inputStream.use { input -> BitmapFactory.decodeStream(input) }
            } else {
                BitmapFactory.decodeFile(File(source).absolutePath)
            }
            bitmap?.let { original ->
                val maxWidth = (appContext.resources.displayMetrics.density * 160).toInt()
                if (original.width <= maxWidth) original else {
                    val targetHeight = (original.height * (maxWidth.toFloat() / original.width)).toInt()
                    Bitmap.createScaledBitmap(original, maxWidth, targetHeight, true)
                }
            }
        } catch (_: Exception) {
            null
        }
    }

    private suspend fun cachedBitmap(source: String, avatar: Boolean): Bitmap? {
        if (source.isBlank()) return null
        if (avatar && source == avatarSource) return avatarBitmap
        if (!avatar && source == vehicleSource) return vehicleBitmap
        val loaded = loadBitmap(source)
        if (avatar) {
            avatarSource = source
            avatarBitmap = loaded
        } else {
            vehicleSource = source
            vehicleBitmap = loaded
        }
        return loaded
    }

    private suspend fun bind(remote: RemoteViews, data: Map<String, Any>, expanded: Boolean) {
        val headline = text(data, "headline", "Motorista a caminho")
        val driverName = text(data, "driverName", "Motorista Rider X")
        val vehicleLine = text(data, "vehicleLine", "VeÃƒÂ­culo confirmado")
        val progress = number(data, "progress", 4).coerceIn(0, 100)
        val etaMinutes = number(data, "etaMinutes", 1).coerceAtLeast(0)
        val etaEndMs = (data["etaEndEpochMs"] as? Number)?.toLong()
            ?: data["etaEndEpochMs"]?.toString()?.toLongOrNull()
            ?: (System.currentTimeMillis() + etaMinutes * 60_000L)

        remote.setTextViewText(R.id.rider_x_brand, "Rider X")
        remote.setTextViewText(R.id.rider_x_headline, headline)
        remote.setTextViewText(R.id.rider_x_driver, driverName)
        remote.setTextViewText(R.id.rider_x_vehicle, vehicleLine)
        remote.setProgressBar(R.id.rider_x_progress, 100, progress, false)

        if (etaMinutes > 0) {
            val base = android.os.SystemClock.elapsedRealtime() + (etaEndMs - System.currentTimeMillis())
            remote.setViewVisibility(R.id.rider_x_countdown, View.VISIBLE)
            remote.setViewVisibility(R.id.rider_x_arrived, View.GONE)
            remote.setChronometer(R.id.rider_x_countdown, base, null, true)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                remote.setChronometerCountDown(R.id.rider_x_countdown, true)
            }
        } else {
            remote.setViewVisibility(R.id.rider_x_countdown, View.GONE)
            remote.setViewVisibility(R.id.rider_x_arrived, View.VISIBLE)
        }

        val avatar = cachedBitmap(text(data, "driverAvatarUrl"), true)
        if (avatar != null) remote.setImageViewBitmap(R.id.rider_x_driver_image, avatar)

        if (expanded) {
            val vehiclePhoto = cachedBitmap(text(data, "vehiclePhotoUrl"), false)
            if (vehiclePhoto != null) remote.setImageViewBitmap(R.id.rider_x_vehicle_image, vehiclePhoto)
        }
    }

    override suspend fun buildNotification(
        notification: Notification.Builder,
        event: String,
        data: Map<String, Any>,
    ): Notification {
        val compact = RemoteViews(appContext.packageName, R.layout.rider_x_live_activity_compact)
        val expanded = RemoteViews(appContext.packageName, R.layout.rider_x_live_activity_expanded)
        bind(compact, data, false)
        bind(expanded, data, true)

        return notification
            .setSmallIcon(R.mipmap.ic_launcher)
            .setColor(Color.rgb(47, 107, 255))
            .setContentTitle("Rider X")
            .setContentText(text(data, "headline", "Motorista a caminho"))
            .setContentIntent(pendingIntent)
            .setStyle(Notification.DecoratedCustomViewStyle())
            .setCustomContentView(compact)
            .setCustomBigContentView(expanded)
            .setCustomHeadsUpContentView(compact)
            .setOngoing(true)
            .setOnlyAlertOnce(event == "update")
            .setCategory(Notification.CATEGORY_NAVIGATION)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setPriority(Notification.PRIORITY_HIGH)
            .build()
    }
}
