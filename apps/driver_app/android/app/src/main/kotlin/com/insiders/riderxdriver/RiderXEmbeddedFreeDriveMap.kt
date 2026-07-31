package com.insiders.riderxdriver

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.os.Handler
import android.os.HandlerThread
import android.os.SystemClock
import android.view.FrameMetrics
import android.view.Window
import android.view.View
import androidx.core.content.ContextCompat
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.setViewTreeLifecycleOwner
import com.mapbox.api.directions.v5.DirectionsCriteria
import com.mapbox.api.directions.v5.models.Bearing
import com.mapbox.api.directions.v5.models.RouteOptions
import com.mapbox.bindgen.Value
import com.mapbox.common.location.Location
import com.mapbox.geojson.Point
import com.mapbox.geojson.utils.PolylineUtils
import com.mapbox.maps.CameraOptions
import com.mapbox.maps.EdgeInsets
import com.mapbox.maps.ImageHolder
import com.mapbox.maps.extension.style.layers.properties.generated.IconAnchor
import com.mapbox.maps.MapInitOptions
import com.mapbox.maps.LayerPosition
import com.mapbox.maps.MapView
import com.mapbox.maps.MapboxExperimental
import com.mapbox.maps.Style
import com.mapbox.maps.plugin.LocationPuck2D
import com.mapbox.maps.plugin.PuckBearing
import com.mapbox.maps.plugin.animation.camera
import com.mapbox.maps.plugin.annotation.AnnotationConfig
import com.mapbox.maps.plugin.annotation.annotations
import com.mapbox.maps.plugin.annotation.generated.CircleAnnotationManager
import com.mapbox.maps.plugin.annotation.generated.CircleAnnotationOptions
import com.mapbox.maps.plugin.annotation.generated.OnPolylineAnnotationClickListener
import com.mapbox.maps.plugin.annotation.generated.PointAnnotationManager
import com.mapbox.maps.plugin.annotation.generated.PointAnnotationOptions
import com.mapbox.maps.plugin.annotation.generated.PolylineAnnotation
import com.mapbox.maps.plugin.annotation.generated.PolylineAnnotationManager
import com.mapbox.maps.plugin.annotation.generated.PolylineAnnotationOptions
import com.mapbox.maps.plugin.annotation.generated.createCircleAnnotationManager
import com.mapbox.maps.plugin.annotation.generated.createPointAnnotationManager
import com.mapbox.maps.plugin.annotation.generated.createPolylineAnnotationManager
import com.mapbox.maps.plugin.gestures.OnMoveListener
import com.mapbox.maps.plugin.gestures.gestures
import com.mapbox.maps.plugin.locationcomponent.LocationComponentConstants
import com.mapbox.maps.plugin.locationcomponent.location
import com.mapbox.navigation.base.ExperimentalPreviewMapboxNavigationAPI
import com.mapbox.navigation.base.extensions.applyDefaultNavigationOptions
import com.mapbox.navigation.base.extensions.applyLanguageAndVoiceUnitOptions
import com.mapbox.navigation.base.route.NavigationRoute
import com.mapbox.navigation.base.route.NavigationRouterCallback
import com.mapbox.navigation.base.route.RouterFailure
import com.mapbox.navigation.base.route.RouterOrigin
import com.mapbox.navigation.core.MapboxNavigation
import com.mapbox.navigation.core.directions.session.RoutesObserver
import com.mapbox.navigation.core.trip.session.LocationMatcherResult
import com.mapbox.navigation.core.trip.session.LocationObserver
import com.mapbox.navigation.core.trip.session.OffRouteObserver
import com.mapbox.navigation.core.trip.session.RouteProgressObserver
import com.mapbox.navigation.ui.maps.camera.NavigationCamera
import com.mapbox.navigation.ui.maps.camera.data.MapboxNavigationViewportDataSource
import com.mapbox.navigation.ui.maps.camera.data.FollowingFrameOptions
import com.mapbox.navigation.ui.maps.camera.lifecycle.NavigationBasicGesturesHandler
import com.mapbox.navigation.ui.maps.camera.state.NavigationCameraState
import com.mapbox.navigation.ui.maps.camera.transition.NavigationCameraTransitionOptions
import com.mapbox.navigation.ui.maps.location.NavigationLocationProvider
import com.mapbox.android.gestures.MoveGestureDetector
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicLong
import org.json.JSONObject

private const val STANDARD_BASEMAP_IMPORT_ID = "basemap"

// Hotfix 10.46.8: parâmetros conservadores para manter o puck estável e
// impedir que a câmera antecipe curvas/manobras além da posição real do carro.
private const val NAV_FOLLOWING_PITCH_DEGREES = 56.0
private const val LIVE_NAV_FOLLOWING_PITCH_DEGREES = 60.0
private const val PORTRAIT_FOLLOWING_FOCAL_Y = 0.86
private const val LANDSCAPE_FOLLOWING_FOCAL_Y = 0.78
private const val CAMERA_BOTTOM_SAFE_GAP_DP = 24.0

private enum class RiderXRerouteState {
    IDLE,
    SDK_OFF_ROUTE,
}

private data class ManagedPolyline(
    val annotation: PolylineAnnotation,
    var pointsHash: Int,
    var color: Int,
    var width: Double,
    var opacity: Double,
    var sortKey: Double,
)

private data class PolylineRenderSpec(
    val key: String,
    val points: List<Point>,
    val color: Int,
    val width: Double,
    val opacity: Double,
    val sortKey: Double,
    val routeId: String? = null,
)

private object RiderXTripSessionLease {
    private var owners = 0

    @Synchronized
    fun acquire(navigation: MapboxNavigation) {
        owners += 1
        if (owners == 1) {
            runCatching { navigation.startTripSession() }
        }
    }

    @Synchronized
    fun release(navigation: MapboxNavigation) {
        owners = (owners - 1).coerceAtLeast(0)
        if (owners == 0) {
            runCatching { navigation.stopTripSession() }
        }
    }
}

class RiderXEmbeddedFreeDriveMapFactory(
    private val messenger: BinaryMessenger,
    private val activity: Activity,
    private val navigationProvider: () -> MapboxNavigation,
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(
        context: Context,
        viewId: Int,
        args: Any?,
    ): PlatformView = RiderXEmbeddedFreeDriveMap(
        activity = activity,
        viewId = viewId,
        messenger = messenger,
        navigation = navigationProvider(),
        initialArguments = args as? Map<*, *> ?: emptyMap<Any, Any>(),
    )
}

/**
 * Mapa de corrida embutido na árvore Flutter.
 *
 * A superfície, o puck, a posição casada e a NavigationCamera são exatamente a
 * mesma base do Free Drive. O Flutter continua desenhando banner, botões e
 * bottom sheet por cima, portanto não há segunda Activity nem segundo mapa.
 */
@OptIn(ExperimentalPreviewMapboxNavigationAPI::class, MapboxExperimental::class)
private class RiderXEmbeddedFreeDriveMap(
    private val activity: Activity,
    viewId: Int,
    messenger: BinaryMessenger,
    private val navigation: MapboxNavigation,
    initialArguments: Map<*, *>,
) : PlatformView {
    // PlatformView + SurfaceView pode produzir apenas um quadro preto em
    // alguns aparelhos Android. O Free Drive em Activity aceita SurfaceView,
    // mas dentro do Flutter precisamos de TextureView para a composição.
    // styleUri = null evita uma corrida entre o estilo Standard automático e
    // o estilo Navigation carregado abaixo.
    private val mapView = MapView(
        activity,
        MapInitOptions(
            context = activity,
            textureView = true,
            styleUri = null,
            mapName = "riderx-embedded-free-drive",
        ),
    )
    private val channel = MethodChannel(
        messenger,
        "riderx/embedded_free_drive_map_$viewId",
    )
    private val navigationLocationProvider = NavigationLocationProvider()
    private val viewportDataSource = MapboxNavigationViewportDataSource(mapView.mapboxMap)
    private val navigationCamera = NavigationCamera(
        mapView.mapboxMap,
        mapView.camera,
        viewportDataSource,
    )
    private val officialRouteRenderer = RiderXOfficialRouteRenderer(
        context = activity,
        mapView = mapView,
        navigation = navigation,
        onAlternativeSelected = { routeId ->
            channel.invokeMethod("routeSelected", routeId)
        },
        onRouteLineUpdateMeasured = { elapsedNanos ->
            routeLineUpdateCount += 1
            routeLineUpdateTotalNanos += elapsedNanos
            routeLineUpdateMaxNanos = maxOf(routeLineUpdateMaxNanos, elapsedNanos)
        },
    )
    // Pode permanecer nulo durante os primeiros microssegundos de criação da
    // PlatformView. applyArguments é chamado ainda no construtor, portanto o
    // controller não pode ser lateinit: qualquer acesso antecipado derrubava a
    // criação nativa e deixava o Flutter preso em "Carregando navegação".
    private var buildings3DController: RiderXMap3DBuildingsController? = null

    private var arguments: Map<*, *> = initialArguments
    private var styleReady = false
    private var mapConfigured = false
    private var styleLoadGeneration = 0
    private var lastStyleError: String? = null
    private var disposed = false
    private var firstEnhancedLocationReceived = false
    private var navigationMode = true
    private var followVehicle = true
    private var is3D = true
    private var liveNavigation = false
    private var darkTheme = false
    private var bottomPaddingDp = 185.0
    private var navigationZoom = 18.65
    private var renderedRouteSignature: String? = null
    // Camada base: alternativas de rota. A rota principal progressiva fica
    // separada para ser atualizada sem recriar toda a estrutura do mapa.
    private var routeManager: PolylineAnnotationManager? = null
    private var routeLayerGeneration = 0
    private val routePolylines = LinkedHashMap<String, ManagedPolyline>()
    private val routeIdByAnnotationId = HashMap<String, String>()
    private var routeClickListenerRegistered = false
    // Camada ativa: somente o trecho ainda não percorrido, totalmente opaco.
    private var remainingRouteManager: PolylineAnnotationManager? = null
    private var remainingRouteLayerGeneration = 0
    private val remainingPolylines = LinkedHashMap<String, ManagedPolyline>()
    private var endpointManager: CircleAnnotationManager? = null
    private var originLayerGeneration = 0
    private var destinationManager: PointAnnotationManager? = null
    private var cameraDetachedByGesture = false
    private var navigationCameraState = NavigationCameraState.IDLE
    private var followingRecoveryScheduled = false
    private var lastFollowingRecoveryAtMillis = 0L
    private val postRerouteCameraGuard = RiderXPostRerouteCameraGuard()
    private var postRerouteCameraRecoveries = 0L
    private var tripSessionLeased = false
    private var latestEnhancedLocation: Location? = null
    private var lastPresentedTimestampMillis: Long = 0L
    private var lastEnhancedArrivalElapsedMillis: Long = 0L
    private var recentEnhancedIntervalTotalMillis = 0L
    private var recentEnhancedIntervalSamples = 0L
    private var lastFlutterTelemetryAtMillis: Long = 0L
    private var latestRemainingDistanceMeters = 0.0
    private var latestRemainingDurationSeconds = 0.0
    private var latestRouteProgressFraction = 0.0
    private var latestRouteProgressStale = false
    private var latestRouteGeometryIndex = 0
    private var latestLegIndex = 0
    private var latestCurrentStepIndex = 0
    private var latestDistanceToNextManeuverMeters = 0.0
    private var latestRouteProgressState = "initialized"
    private var latestArrived = false
    private var latestRouteProgressAtElapsedMillis = 0L
    private val enhancedFixCount = AtomicLong(0L)
    private var rawFixCount = 0L
    private var rerouteCompletedCount = 0L
    private var rerouteState = RiderXRerouteState.IDLE
    private var routeUpdateCount = 0L
    private var routeUpdateTotalNanos = 0L
    private var routeUpdateMaxNanos = 0L
    private var routeLineUpdateCount = 0L
    private var routeLineUpdateTotalNanos = 0L
    private var routeLineUpdateMaxNanos = 0L
    private var changePositionCount = 0L
    private var changePositionTotalNanos = 0L
    private var changePositionMaxNanos = 0L
    private var viewportEvaluateCount = 0L
    private var viewportEvaluateTotalNanos = 0L
    private var viewportEvaluateMaxNanos = 0L
    private var enhancedAgeSamples = 0L
    private var enhancedAgeTotalMillis = 0L
    private var enhancedAgeMaxMillis = 0L
    private var flutterTelemetryEventCount = 0L
    private var locationCallbackTotalNanos = 0L
    private var locationCallbackMaxNanos = 0L
    private var lastMetricsReportAtMillis = 0L
    private var recentEnhancedFixes = 0L
    private var recentRawFixes = 0L
    private var recentAccuracyTotal = 0.0
    private var recentSpeedTotal = 0.0
    private var recentRawEnhancedDistanceTotal = 0.0
    private var recentRawEnhancedDistanceSamples = 0L
    private var frameMetricsThread: HandlerThread? = null
    private var frameMetricsListener: Window.OnFrameMetricsAvailableListener? = null
    private val framesMeasured = AtomicLong(0L)
    private val framesOver16Ms = AtomicLong(0L)
    private val framesOver33Ms = AtomicLong(0L)
    private val framesOver50Ms = AtomicLong(0L)
    private var nativeNavigationRoutes: List<NavigationRoute> = emptyList()
    private var nativePrimaryPoints: List<Point> = emptyList()
    private var nativeRouteOptions: List<NativeRouteOption> = emptyList()
    private var nativeRouteRequestInFlight = false
    private var nativeRouteRequestRevision = 0
    private var nativeRouteRetryCount = 0
    private var nativeRouteReason = "initial"
    private var requestedDestinationKey: String? = null
    private var lastNativeRouteSignature: String? = null
    private var lastSyncedRouteSignature: String? = null
    private var offRoute = false

    // requestRoutes não deve bloquear indefinidamente um novo cálculo.
    private var nativeRouteRequestStartedAtMillis = 0L

    private val routeSyncExecutor = Executors.newSingleThreadExecutor()

    private val locationObserver = object : LocationObserver {
        override fun onNewRawLocation(rawLocation: Location) {
            if (disposed) return
            rawFixCount += 1
            recentRawFixes += 1
            latestEnhancedLocation?.let { enhanced ->
                recentRawEnhancedDistanceTotal += distanceMeters(rawLocation, enhanced)
                recentRawEnhancedDistanceSamples += 1
            }

        }

        override fun onNewLocationMatcherResult(locationMatcherResult: LocationMatcherResult) {
            if (disposed) return
            val enhancedLocation = locationMatcherResult.enhancedLocation
            latestEnhancedLocation = enhancedLocation

            // O mapa recebe diretamente enhancedLocation + keyPoints do
            // Navigation SDK. Flutter, rede e Supabase ficam fora do caminho
            // crítico que atualiza puck e câmera.
            presentEnhancedLocation(
                enhancedLocation = enhancedLocation,
                keyPoints = locationMatcherResult.keyPoints,
            )

            val viewportStartedNanos = System.nanoTime()
            viewportDataSource.onLocationChanged(enhancedLocation)
            viewportDataSource.evaluate()
            val viewportElapsedNanos = System.nanoTime() - viewportStartedNanos
            viewportEvaluateCount += 1
            viewportEvaluateTotalNanos += viewportElapsedNanos
            viewportEvaluateMaxNanos = maxOf(viewportEvaluateMaxNanos, viewportElapsedNanos)

            if (!firstEnhancedLocationReceived) {
                firstEnhancedLocationReceived = true
                applyCameraMode(animate = false)
            } else {
                ensureFollowingCamera()
            }

            ensureNativeRoute(reason = "initial")
        }
    }

    private fun presentEnhancedLocation(
        enhancedLocation: Location,
        keyPoints: List<Location>,
    ) {
        val callbackStarted = System.nanoTime()
        val fixTimestampMillis = enhancedLocation.timestamp
        if (lastPresentedTimestampMillis > 0L && fixTimestampMillis <= lastPresentedTimestampMillis) return

        val nowElapsed = SystemClock.elapsedRealtime()
        val arrivalInterval = if (lastEnhancedArrivalElapsedMillis == 0L) {
            0L
        } else {
            (nowElapsed - lastEnhancedArrivalElapsedMillis).coerceAtLeast(0L)
        }
        lastEnhancedArrivalElapsedMillis = nowElapsed

        // Fluxo oficial Mapbox: a mesma enhancedLocation e os mesmos keyPoints
        // alimentam diretamente o puck. Não existe displayLocation, bearing
        // secundário, previsão própria nem duração baseada no intervalo do GPS.
        val enhancedAgeMillis = kotlin.math.abs(System.currentTimeMillis() - fixTimestampMillis)
        enhancedAgeSamples += 1
        enhancedAgeTotalMillis += enhancedAgeMillis
        enhancedAgeMaxMillis = maxOf(enhancedAgeMaxMillis, enhancedAgeMillis)

        val changePositionStartedNanos = System.nanoTime()
        navigationLocationProvider.changePosition(
            location = enhancedLocation,
            keyPoints = keyPoints,
        )
        val changePositionElapsedNanos = System.nanoTime() - changePositionStartedNanos
        changePositionCount += 1
        changePositionTotalNanos += changePositionElapsedNanos
        changePositionMaxNanos = maxOf(changePositionMaxNanos, changePositionElapsedNanos)

        lastPresentedTimestampMillis = fixTimestampMillis
        emitThrottledNativeTelemetry(enhancedLocation, nowElapsed)

        enhancedFixCount.incrementAndGet()
        recentEnhancedFixes += 1
        recentAccuracyTotal += enhancedLocation.horizontalAccuracy ?: 0.0
        recentSpeedTotal += enhancedLocation.speed ?: 0.0
        if (arrivalInterval > 0L) {
            recentEnhancedIntervalTotalMillis += arrivalInterval
            recentEnhancedIntervalSamples += 1
        }
        val elapsedNanos = System.nanoTime() - callbackStarted
        locationCallbackTotalNanos += elapsedNanos
        locationCallbackMaxNanos = maxOf(locationCallbackMaxNanos, elapsedNanos)
        reportDebugMetricsIfDue(nowElapsed)
    }

    private fun emitThrottledNativeTelemetry(location: Location, nowElapsed: Long) {
        if (nowElapsed - lastFlutterTelemetryAtMillis < 750L) return
        lastFlutterTelemetryAtMillis = nowElapsed
        flutterTelemetryEventCount += 1
        channel.invokeMethod(
            "nativeNavigationTelemetry",
            mapOf(
                "latitude" to location.latitude,
                "longitude" to location.longitude,
                "bearing" to (location.bearing ?: 0.0),
                "speed" to (location.speed ?: 0.0),
                "accuracy" to (location.horizontalAccuracy ?: 0.0),
                "altitude" to (location.altitude ?: 0.0),
                "remainingDistanceMeters" to latestRemainingDistanceMeters,
                "remainingDurationSeconds" to latestRemainingDurationSeconds,
                "routeProgress" to latestRouteProgressFraction,
                "offRoute" to offRoute,
                "isEnhancedLocation" to true,
                "source" to "mapbox_enhanced",
                "legIndex" to latestLegIndex,
                "routeProgressStale" to latestRouteProgressStale,
                "routeGeometryIndex" to latestRouteGeometryIndex,
                "currentStepIndex" to latestCurrentStepIndex,
                "distanceToNextManeuverMeters" to latestDistanceToNextManeuverMeters,
                "routeProgressState" to latestRouteProgressState,
                "arrived" to latestArrived,
                "routeProgressAgeMillis" to if (latestRouteProgressAtElapsedMillis == 0L) {
                    -1L
                } else {
                    nowElapsed - latestRouteProgressAtElapsedMillis
                },
                "timestamp" to location.timestamp,
            ),
        )
    }

    private fun reportDebugMetricsIfDue(nowElapsed: Long) {
        val isDebuggable =
            (activity.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
        if (!isDebuggable || nowElapsed - lastMetricsReportAtMillis < 10_000L) return
        lastMetricsReportAtMillis = nowElapsed

        val recentFixes = recentEnhancedFixes.coerceAtLeast(1L)
        val averageAccuracy = recentAccuracyTotal / recentFixes
        val averageSpeed = recentSpeedTotal / recentFixes
        val averageInterval = if (recentEnhancedIntervalSamples == 0L) 0.0 else {
            recentEnhancedIntervalTotalMillis.toDouble() / recentEnhancedIntervalSamples
        }
        val averageRawEnhancedDistance = if (recentRawEnhancedDistanceSamples == 0L) 0.0 else {
            recentRawEnhancedDistanceTotal / recentRawEnhancedDistanceSamples
        }
        val callbackAverageMs = locationCallbackTotalNanos / recentFixes / 1_000_000.0
        val enhancedAgeAverageMs = if (enhancedAgeSamples == 0L) 0.0 else {
            enhancedAgeTotalMillis.toDouble() / enhancedAgeSamples
        }
        val changePositionAverageMs = if (changePositionCount == 0L) 0.0 else {
            changePositionTotalNanos.toDouble() / changePositionCount / 1_000_000.0
        }
        val viewportAverageMs = if (viewportEvaluateCount == 0L) 0.0 else {
            viewportEvaluateTotalNanos.toDouble() / viewportEvaluateCount / 1_000_000.0
        }
        val routeLineAverageMs = if (routeLineUpdateCount == 0L) 0.0 else {
            routeLineUpdateTotalNanos.toDouble() / routeLineUpdateCount / 1_000_000.0
        }
        val fallbackRouteAverageMs = if (routeUpdateCount == 0L) 0.0 else {
            routeUpdateTotalNanos.toDouble() / routeUpdateCount / 1_000_000.0
        }
        val usedMemoryMb = (Runtime.getRuntime().totalMemory() - Runtime.getRuntime().freeMemory()) /
            (1024.0 * 1024.0)
        val frameCount = framesMeasured.getAndSet(0L)
        val frameOver16Count = framesOver16Ms.getAndSet(0L)
        val frameOver33Count = framesOver33Ms.getAndSet(0L)
        val frameOver50Count = framesOver50Ms.getAndSet(0L)

        android.util.Log.d(
            "RiderXNavMetrics",
            "windowEnhanced=$recentEnhancedFixes windowRaw=$recentRawFixes " +
                "enhancedIntervalAvgMs=${"%.1f".format(averageInterval)} " +
                "accuracyAvgM=${"%.1f".format(averageAccuracy)} " +
                "speedAvgMps=${"%.1f".format(averageSpeed)} " +
                "rawEnhancedAvgM=${"%.1f".format(averageRawEnhancedDistance)} " +
                "enhancedAgeAvgMs=${"%.1f".format(enhancedAgeAverageMs)} " +
                "enhancedAgeMaxMs=$enhancedAgeMaxMillis " +
                "changePositionAvgMs=${"%.3f".format(changePositionAverageMs)} " +
                "changePositionMaxMs=${"%.3f".format(changePositionMaxNanos / 1_000_000.0)} " +
                "viewportAvgMs=${"%.3f".format(viewportAverageMs)} " +
                "viewportMaxMs=${"%.3f".format(viewportEvaluateMaxNanos / 1_000_000.0)} " +
                "routeLineAvgMs=${"%.3f".format(routeLineAverageMs)} " +
                "routeLineMaxMs=${"%.3f".format(routeLineUpdateMaxNanos / 1_000_000.0)} " +
                "fallbackRouteAvgMs=${"%.3f".format(fallbackRouteAverageMs)} " +
                "fallbackRouteMaxMs=${"%.3f".format(routeUpdateMaxNanos / 1_000_000.0)} " +
                "callbackAvgMs=${"%.2f".format(callbackAverageMs)} " +
                "callbackMaxMs=${"%.2f".format(locationCallbackMaxNanos / 1_000_000.0)} " +
                "telemetryEvents=$flutterTelemetryEventCount reroutes=$rerouteCompletedCount " +
                "postRerouteCameraRecoveries=$postRerouteCameraRecoveries " +
                "rerouteSource=mapbox_sdk offRoute=$offRoute observers=4 listeners=2 " +
                "memoryMb=${"%.1f".format(usedMemoryMb)} " +
                "frames=$frameCount frames16=$frameOver16Count " +
                "frames33=$frameOver33Count frames50=$frameOver50Count",
        )

        recentEnhancedFixes = 0L
        recentRawFixes = 0L
        recentAccuracyTotal = 0.0
        recentSpeedTotal = 0.0
        recentRawEnhancedDistanceTotal = 0.0
        recentRawEnhancedDistanceSamples = 0L
        recentEnhancedIntervalTotalMillis = 0L
        recentEnhancedIntervalSamples = 0L
        locationCallbackTotalNanos = 0L
        locationCallbackMaxNanos = 0L
        routeUpdateCount = 0L
        routeUpdateTotalNanos = 0L
        routeUpdateMaxNanos = 0L
        routeLineUpdateCount = 0L
        routeLineUpdateTotalNanos = 0L
        routeLineUpdateMaxNanos = 0L
        changePositionCount = 0L
        changePositionTotalNanos = 0L
        changePositionMaxNanos = 0L
        viewportEvaluateCount = 0L
        viewportEvaluateTotalNanos = 0L
        viewportEvaluateMaxNanos = 0L
        enhancedAgeSamples = 0L
        enhancedAgeTotalMillis = 0L
        enhancedAgeMaxMillis = 0L
        flutterTelemetryEventCount = 0L
        rerouteCompletedCount = 0L
        postRerouteCameraRecoveries = 0L
    }

    private fun setupDebugFrameMetrics() {
        val isDebuggable =
            (activity.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
        if (!isDebuggable || frameMetricsListener != null) return

        val thread = HandlerThread("RiderXFrameMetrics").apply { start() }
        val listener = Window.OnFrameMetricsAvailableListener { _, metrics, _ ->
            val totalNanos = metrics.getMetric(FrameMetrics.TOTAL_DURATION)
            if (totalNanos > 0L) {
                framesMeasured.incrementAndGet()
                if (totalNanos > 16_600_000L) framesOver16Ms.incrementAndGet()
                if (totalNanos > 33_000_000L) framesOver33Ms.incrementAndGet()
                if (totalNanos > 50_000_000L) framesOver50Ms.incrementAndGet()
            }
        }
        frameMetricsThread = thread
        frameMetricsListener = listener
        activity.window.addOnFrameMetricsAvailableListener(
            listener,
            Handler(thread.looper),
        )
    }

    private fun stopDebugFrameMetrics() {
        frameMetricsListener?.let { listener ->
            runCatching {
                activity.window.removeOnFrameMetricsAvailableListener(listener)
            }
        }
        frameMetricsListener = null
        frameMetricsThread?.quitSafely()
        frameMetricsThread = null
    }

    private fun distanceMeters(from: Location, to: Location): Double {
        val result = FloatArray(1)
        android.location.Location.distanceBetween(
            from.latitude,
            from.longitude,
            to.latitude,
            to.longitude,
            result,
        )
        return result[0].toDouble()
    }

    private val routeProgressObserver = RouteProgressObserver { routeProgress ->
        if (disposed) return@RouteProgressObserver
        latestRemainingDistanceMeters =
            routeProgress.distanceRemaining.toDouble().coerceAtLeast(0.0)
        latestRemainingDurationSeconds =
            routeProgress.durationRemaining.coerceAtLeast(0.0)
        latestRouteProgressFraction =
            routeProgress.fractionTraveled.toDouble().coerceIn(0.0, 1.0)
        latestRouteProgressStale = routeProgress.stale
        latestRouteGeometryIndex = routeProgress.currentRouteGeometryIndex
        routeProgress.currentLegProgress?.let { legProgress ->
            latestLegIndex = legProgress.legIndex
        }
        routeProgress.currentLegProgress?.currentStepProgress?.let { stepProgress ->
            latestCurrentStepIndex = stepProgress.stepIndex
            latestDistanceToNextManeuverMeters =
                stepProgress.distanceRemaining.toDouble().coerceAtLeast(0.0)
        }
        latestRouteProgressState = routeProgress.currentState.name.lowercase()
        latestArrived = routeProgress.currentState.name == "COMPLETE"
        latestRouteProgressAtElapsedMillis = SystemClock.elapsedRealtime()

        viewportDataSource.onRouteProgressChanged(routeProgress)
        viewportDataSource.evaluate()
        // Alguns aparelhos transitam a NavigationCamera para IDLE/OVERVIEW ao
        // recalcular o framing perto de uma manobra. Enquanto o motorista não
        // moveu o mapa manualmente, o modo navegação deve permanecer FOLLOWING.
        ensureFollowingCamera()

        officialRouteRenderer.updateWithRouteProgress(routeProgress)
        latestEnhancedLocation?.let { location ->
            emitThrottledNativeTelemetry(
                location,
                latestRouteProgressAtElapsedMillis,
            )
        }
    }

    private val routesObserver = RoutesObserver { result ->
        if (disposed) return@RoutesObserver
        val routes = result.navigationRoutes
        if (routes.isEmpty()) return@RoutesObserver
        val rerouted = offRoute || nativeRouteReason in setOf(
            "off_route",
            "request_timeout",
        )
        applyNativeRoutes(routes, rerouted = rerouted)
    }

    private val offRouteObserver = object : OffRouteObserver {
        override fun onOffRouteStateChanged(isOffRoute: Boolean) {
            if (disposed) return
            offRoute = isOffRoute
            rerouteState = if (isOffRoute) {
                RiderXRerouteState.SDK_OFF_ROUTE
            } else {
                RiderXRerouteState.IDLE
            }
            channel.invokeMethod(
                "rerouteState",
                mapOf(
                    "offRoute" to isOffRoute,
                    "recalculating" to isOffRoute,
                    "state" to if (isOffRoute) "sdk_off_route" else "idle",
                    "source" to "mapbox_sdk",
                ),
            )
        }
    }



    init {
        // A PlatformView é anexada por uma hierarquia criada pelo Flutter.
        // Informamos explicitamente o LifecycleOwner para o plugin de ciclo de
        // vida do Mapbox, em vez de depender da propagação pelo ViewTree.
        val lifecycleOwner = activity as? LifecycleOwner
            ?: error("A MainActivity precisa implementar LifecycleOwner para hospedar o Mapbox.")
        mapView.setViewTreeLifecycleOwner(lifecycleOwner)

        // Primeiro armazenamos os argumentos primitivos; só depois criamos os
        // objetos que dependem deles. Nenhum controller nativo é acessado antes
        // de estar pronto.
        readArgumentState(initialArguments)
        configureFollowingCameraFraming()
        buildings3DController = RiderXMap3DBuildingsController(darkTheme)
        mapView.setBackgroundColor(
            if (darkTheme) Color.rgb(18, 22, 28) else Color.rgb(239, 243, 248)
        )
        setupDebugFrameMetrics()
        configureChannel()
        attachNavigation()
        configureMapWhenAttached()
    }

    override fun getView(): View = mapView

    override fun dispose() {
        if (disposed) return
        disposed = true
        postRerouteCameraGuard.cancel()
        channel.setMethodCallHandler(null)
        stopDebugFrameMetrics()
        runCatching { navigation.unregisterLocationObserver(locationObserver) }
        runCatching { navigation.unregisterRouteProgressObserver(routeProgressObserver) }
        runCatching { navigation.unregisterRoutesObserver(routesObserver) }
        runCatching { navigation.unregisterOffRouteObserver(offRouteObserver) }
        officialRouteRenderer.cancel()
        routeSyncExecutor.shutdownNow()
        if (tripSessionLeased) {
            RiderXTripSessionLease.release(navigation)
            tripSessionLeased = false
        }
        routeManager?.let { manager ->
            runCatching { mapView.annotations.removeAnnotationManager(manager) }
        }
        remainingRouteManager?.let { manager ->
            runCatching { mapView.annotations.removeAnnotationManager(manager) }
        }
        endpointManager?.let { manager ->
            runCatching { mapView.annotations.removeAnnotationManager(manager) }
        }
        destinationManager?.let { manager ->
            runCatching { mapView.annotations.removeAnnotationManager(manager) }
        }
        buildings3DController?.detach()
        buildings3DController = null
        runCatching { mapView.onDestroy() }
    }

    private fun configureMapWhenAttached() {
        if (mapConfigured || disposed) return
        if (mapView.isAttachedToWindow) {
            mapView.post { configureMapOnce() }
            return
        }
        mapView.addOnAttachStateChangeListener(
            object : View.OnAttachStateChangeListener {
                override fun onViewAttachedToWindow(view: View) {
                    mapView.removeOnAttachStateChangeListener(this)
                    mapView.post { configureMapOnce() }
                }

                override fun onViewDetachedFromWindow(view: View) = Unit
            }
        )
    }

    private fun configureMapOnce() {
        if (mapConfigured || disposed) return
        mapConfigured = true
        // O Mapbox lifecycle plugin acompanha a FlutterFragmentActivity. O ponto
        // importante aqui é iniciar estilo e renderer somente após o View estar
        // anexado, evitando a superfície escura criada antes da composição.
        configureMap()
    }

    private fun configureChannel() {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "update" -> {
                    val next = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
                    val shouldReloadStyle =
                        (next["darkTheme"] as? Boolean) != darkTheme ||
                            (next["liveNavigation"] as? Boolean) != liveNavigation
                    applyArguments(next, reloadStyle = shouldReloadStyle)
                    result.success(true)
                }
                "recenter" -> {
                    postRerouteCameraGuard.cancel()
                    cameraDetachedByGesture = false
                    followVehicle = true
                    applyCameraMode(animate = true)
                    result.success(true)
                }
                "overview" -> {
                    postRerouteCameraGuard.cancel()
                    cameraDetachedByGesture = true
                    followVehicle = false
                    navigationCamera.requestNavigationCameraToOverview()
                    result.success(true)
                }
                "getState" -> result.success(
                    mapOf(
                        "ready" to styleReady,
                        "error" to lastStyleError,
                        "textureView" to true,
                        "liveNavigation" to liveNavigation,
                    )
                )
                else -> result.notImplemented()
            }
        }
    }

    @SuppressLint("MissingPermission")
    private fun attachNavigation() {
        navigation.registerLocationObserver(locationObserver)
        navigation.registerRouteProgressObserver(routeProgressObserver)
        navigation.registerRoutesObserver(routesObserver)
        navigation.registerOffRouteObserver(offRouteObserver)
        navigation.setRerouteEnabled(true)
        if (hasLocationPermission()) {
            RiderXTripSessionLease.acquire(navigation)
            tripSessionLeased = true
        }
    }

    private fun hasLocationPermission(): Boolean =
        ContextCompat.checkSelfPermission(activity, Manifest.permission.ACCESS_FINE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED ||
            ContextCompat.checkSelfPermission(activity, Manifest.permission.ACCESS_COARSE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED

    private fun configureMap() {
        updateViewportPadding()
        mapView.setMaximumFps(60)
        mapView.camera.addCameraAnimationsLifecycleListener(
            NavigationBasicGesturesHandler(navigationCamera)
        )
        navigationCamera.registerNavigationCameraStateChangeObserver { state ->
            if (disposed) return@registerNavigationCameraStateChangeObserver
            navigationCameraState = state
            ensureFollowingCamera()
        }

        applyLocationPuck()
        officialRouteRenderer.attach()

        mapView.gestures.addOnMoveListener(
            object : OnMoveListener {
                override fun onMoveBegin(detector: MoveGestureDetector) {
                    postRerouteCameraGuard.cancel()
                    cameraDetachedByGesture = true
                    followVehicle = false
                    navigationCamera.requestNavigationCameraToIdle()
                    channel.invokeMethod("cameraDetached", null)
                }

                override fun onMove(detector: MoveGestureDetector): Boolean = false
                override fun onMoveEnd(detector: MoveGestureDetector) = Unit
            }
        )

        mapView.gestures.addOnMapClickListener { point ->
            officialRouteRenderer.selectClosestRoute(point)
            channel.invokeMethod(
                "mapTap",
                mapOf("lat" to point.latitude(), "lng" to point.longitude()),
            )
            true
        }

        loadStyle()
    }

    private fun applyLocationPuck() {
        mapView.location.apply {
            setLocationProvider(navigationLocationProvider)
            // A mesma seta nativa é usada no modo clássico e no Live Nav.
            // Ela permanece plana em relação à tela, acompanha COURSE e não
            // sofre inversão dos eixos X/Y/Z de modelos GLB personalizados.
            locationPuck = LocationPuck2D(
                bearingImage = ImageHolder.from(
                    com.mapbox.navigation.ui.components.R.drawable.mapbox_navigation_puck_icon
                ),
                scaleExpression =
                    "[\"interpolate\",[\"linear\"],[\"zoom\"]," +
                        "10,0.88,14,1.00,18,1.14,22,1.25]",
            )
            puckBearing = PuckBearing.COURSE
            puckBearingEnabled = true
            enabled = true
        }
    }

    private fun configureStandardStyle(style: Style, forceDayFallback: Boolean) {
        val lightPreset = if (forceDayFallback || !darkTheme) "day" else "night"
        runCatching {
            style.setStyleImportConfigProperty(
                STANDARD_BASEMAP_IMPORT_ID,
                "lightPreset",
                Value.valueOf(lightPreset),
            )
            style.setStyleImportConfigProperty(
                STANDARD_BASEMAP_IMPORT_ID,
                "show3dObjects",
                Value.valueOf(is3D),
            )
            style.setStyleImportConfigProperty(
                STANDARD_BASEMAP_IMPORT_ID,
                "showRoadLabels",
                Value.valueOf(true),
            )
            style.setStyleImportConfigProperty(
                STANDARD_BASEMAP_IMPORT_ID,
                "showPlaceLabels",
                Value.valueOf(true),
            )
            style.setStyleImportConfigProperty(
                STANDARD_BASEMAP_IMPORT_ID,
                "showPointOfInterestLabels",
                Value.valueOf(true),
            )
        }
    }

    private fun followingPitch(): Double = when {
        !is3D -> 0.0
        liveNavigation && navigationMode -> LIVE_NAV_FOLLOWING_PITCH_DEGREES
        liveNavigation -> 46.0
        navigationMode -> NAV_FOLLOWING_PITCH_DEGREES
        else -> 38.0
    }

    /**
     * Mantém a localização do veículo como referência visual principal.
     *
     * O comportamento padrão do SDK tenta maximizar a geometria visível da
     * manobra atual, acrescenta parte da via após a curva e suaviza o bearing
     * na direção dessa geometria. Em curvas fechadas isso fazia a câmera virar
     * antes do carro e deslocava o puck. Aqui desativamos apenas essas
     * antecipações, preservando route progress, reroute e FOLLOWING nativos.
     */
    private fun configureFollowingCameraFraming() {
        val followingOptions = viewportDataSource.options.followingFrameOptions
        val landscape = activity.resources.configuration.orientation ==
            Configuration.ORIENTATION_LANDSCAPE

        followingOptions.defaultPitch = followingPitch()
        followingOptions.focalPoint = FollowingFrameOptions.FocalPoint(
            x = 0.5,
            y = if (landscape) {
                LANDSCAPE_FOLLOWING_FOCAL_Y
            } else {
                PORTRAIT_FOLLOWING_FOCAL_Y
            },
        )

        // Não inclua geometria depois da próxima manobra no frame FOLLOWING.
        followingOptions.frameGeometryAfterManeuver.enabled = false

        // O bearing deve acompanhar o heading casado do veículo, e não apontar
        // antecipadamente para a direção da curva que ainda será executada.
        followingOptions.bearingSmoothing.enabled = false

        // Impede a troca automática para pitch zero ao se aproximar de curvas.
        // O pitch continua controlado por followingPitchPropertyOverride.
        followingOptions.pitchNearManeuvers.enabled = false

        // A densidade de interseções não deve produzir saltos de zoom perto de
        // cruzamentos; o zoom NAV segue o override já usado pelo RiderX.
        followingOptions.intersectionDensityCalculation.enabled = false
        followingOptions.maximizeViewableGeometryWhenPitchZero = false
    }

    private fun overviewPitch(): Double = when {
        !is3D -> 0.0
        liveNavigation -> 34.0
        else -> 28.0
    }

    private fun loadStyle(forceDayFallback: Boolean = false) {
        if (!mapConfigured || disposed) return
        styleReady = false
        lastStyleError = null
        val generation = ++styleLoadGeneration
        channel.invokeMethod("mapLoading", null)

        val styleUri = when {
            liveNavigation -> Style.STANDARD
            forceDayFallback -> RiderXMapStyles.LIGHT
            else -> RiderXMapStyles.forTheme(darkTheme)
        }
        mapView.setBackgroundColor(
            if (forceDayFallback || !darkTheme) Color.rgb(239, 243, 248)
            else Color.rgb(18, 22, 28)
        )

        mapView.mapboxMap.loadStyle(styleUri) { style ->
            if (disposed || generation != styleLoadGeneration) return@loadStyle
            if (liveNavigation) {
                buildings3DController?.detach()
                configureStandardStyle(style, forceDayFallback)
            } else {
                buildings3DController?.bind(style, enabled = is3D)
            }
            applyLocationPuck()
            style.styleLayers
                .map { it.id }
                .filter { layerId ->
                    layerId.contains("traffic", ignoreCase = true) ||
                        layerId.contains("congestion", ignoreCase = true) ||
                        layerId.contains("road-speed", ignoreCase = true)
                }
                .forEach { layerId ->
                    runCatching {
                        style.setStyleLayerProperty(layerId, "visibility", Value("none"))
                    }
                }
            styleReady = true
            lastStyleError = null
            renderedRouteSignature = null
            officialRouteRenderer.bindStyle(style, darkTheme || (liveNavigation && !forceDayFallback && darkTheme))
            renderRoutes(force = true)
            renderEndpoints()
            renderInitialCamera()
            if (firstEnhancedLocationReceived && followVehicle) {
                applyCameraMode(animate = false)
            }
            channel.invokeMethod(
                "mapReady",
                mapOf("fallbackDayStyle" to forceDayFallback),
            )
        }

        // Se o estilo noturno não concluir, tentamos o mesmo estilo diurno do
        // Free Drive. Nunca deixamos uma superfície preta sem feedback.
        mapView.postDelayed({
            if (disposed || generation != styleLoadGeneration || styleReady) return@postDelayed
            if (!forceDayFallback) {
                loadStyle(forceDayFallback = true)
            } else {
                lastStyleError = "Não foi possível carregar o mapa Mapbox."
                channel.invokeMethod("mapError", lastStyleError)
            }
        }, 7_000L)
    }

    /** Atualiza apenas os valores primitivos recebidos do Flutter. */
    private fun readArgumentState(next: Map<*, *>) {
        arguments = next
        navigationMode = next["navigationMode"] as? Boolean ?: navigationMode
        followVehicle = next["followVehicle"] as? Boolean ?: followVehicle
        is3D = next["is3D"] as? Boolean ?: is3D
        liveNavigation = next["liveNavigation"] as? Boolean ?: liveNavigation
        darkTheme = next["darkTheme"] as? Boolean ?: darkTheme
        bottomPaddingDp = (next["bottomPadding"] as? Number)?.toDouble() ?: bottomPaddingDp
        navigationZoom = (next["navigationZoom"] as? Number)?.toDouble() ?: navigationZoom
    }

    private fun applyArguments(next: Map<*, *>, reloadStyle: Boolean) {
        val previousNavigationMode = navigationMode
        val previousFollowVehicle = followVehicle
        val previousIs3D = is3D
        val previousLiveNavigation = liveNavigation
        val previousBottomPadding = bottomPaddingDp
        val previousNavigationZoom = navigationZoom
        val previousDestinationKey = destinationKey(arguments)

        readArgumentState(next)
        val nextDestinationKey = destinationKey(arguments)

        val cameraConfigurationChanged =
            previousNavigationMode != navigationMode ||
                previousFollowVehicle != followVehicle ||
                previousIs3D != is3D ||
                previousLiveNavigation != liveNavigation ||
                previousBottomPadding != bottomPaddingDp ||
                previousNavigationZoom != navigationZoom

        if (reloadStyle && mapConfigured) {
            buildings3DController?.detach()
            buildings3DController = RiderXMap3DBuildingsController(darkTheme)
            loadStyle()
            return
        }

        // Durante a criação inicial o mapa ainda não está anexado. Atualizar
        // padding/câmera antes disso é desnecessário e já provocou corridas de
        // inicialização em alguns aparelhos.
        if (!mapConfigured) return

        if (previousDestinationKey != nextDestinationKey) {
            // Invalida imediatamente qualquer callback/retry da rota anterior.
            // Sem isso, uma request ainda em voo podia bloquear a nova etapa
            // (embarque -> destino) e aplicar uma polyline já obsoleta.
            nativeRouteRequestRevision += 1
            nativeRouteRequestInFlight = false
            requestedDestinationKey = null
            nativeRouteRetryCount = 0
            nativeRouteRequestStartedAtMillis = 0L
            lastNativeRouteSignature = null
            nativePrimaryPoints = emptyList()
            nativeRouteOptions = emptyList()
            renderedRouteSignature = null
            if (nextDestinationKey == null) {
                runCatching { navigation.setNavigationRoutes(emptyList()) }
                nativeNavigationRoutes = emptyList()
                officialRouteRenderer.clear()
                clearFallbackRouteRendering()
                channel.invokeMethod("nativeGuidanceState", false)
            } else {
                ensureNativeRoute(force = true, reason = "destination_changed")
            }
        }

        updateViewportPadding()
        if (liveNavigation) {
            if (styleReady && previousIs3D != is3D) {
                mapView.mapboxMap.style?.let { configureStandardStyle(it, forceDayFallback = false) }
            }
        } else {
            buildings3DController?.setEnabled(is3D)
        }
        if (previousIs3D != is3D || previousLiveNavigation != liveNavigation) {
            applyLocationPuck()
        }
        if (styleReady) {
            renderRoutes(force = false)
            renderEndpoints()
        }
        // Atualizações da geometria/ETA não reiniciam a transição da câmera.
        // Antes, cada recorte da polyline solicitava FOLLOWING por mais 320 ms,
        // mantendo a câmera visualmente atrás do puck.
        if (cameraConfigurationChanged) {
            if (followVehicle) {
                cameraDetachedByGesture = false
                applyCameraMode(animate = previousFollowVehicle != followVehicle)
            } else if (previousFollowVehicle) {
                navigationCamera.requestNavigationCameraToIdle()
            }
        }
    }

    private fun updateViewportPadding() {
        val density = activity.resources.displayMetrics.density.toDouble()
        val landscape = activity.resources.configuration.orientation ==
            Configuration.ORIENTATION_LANDSCAPE
        val top = if (landscape) 94.0 else 132.0
        val horizontal = if (landscape) 62.0 else 30.0
        val minimumBottom = if (landscape) 92.0 else 108.0
        val bottom = max(
            minimumBottom,
            bottomPaddingDp + CAMERA_BOTTOM_SAFE_GAP_DP,
        )

        configureFollowingCameraFraming()
        viewportDataSource.followingPadding = EdgeInsets(
            top * density,
            horizontal * density,
            bottom * density,
            horizontal * density,
        )
        viewportDataSource.overviewPadding = EdgeInsets(
            (top + 18.0) * density,
            (horizontal + 10.0) * density,
            (bottom + 18.0) * density,
            (horizontal + 10.0) * density,
        )
        viewportDataSource.evaluate()
    }

    private fun ensureFollowingCamera() {
        if (disposed || !mapConfigured || !firstEnhancedLocationReceived) return
        if (!followVehicle || cameraDetachedByGesture) return
        if (navigationCameraState == NavigationCameraState.FOLLOWING ||
            navigationCameraState == NavigationCameraState.TRANSITION_TO_FOLLOWING
        ) {
            return
        }
        if (followingRecoveryScheduled) return

        val now = SystemClock.elapsedRealtime()
        val delay = (220L - (now - lastFollowingRecoveryAtMillis)).coerceAtLeast(40L)
        followingRecoveryScheduled = true
        mapView.postDelayed({
            followingRecoveryScheduled = false
            if (disposed || !followVehicle || cameraDetachedByGesture) return@postDelayed
            if (navigationCameraState == NavigationCameraState.FOLLOWING ||
                navigationCameraState == NavigationCameraState.TRANSITION_TO_FOLLOWING
            ) {
                return@postDelayed
            }
            lastFollowingRecoveryAtMillis = SystemClock.elapsedRealtime()
            applyCameraMode(animate = false)
        }, delay)
    }

    private fun armPostRerouteCameraRecovery() {
        postRerouteCameraGuard.arm(
            postDelayed = { delayMs, callback ->
                mapView.postDelayed({ callback() }, delayMs)
            },
            shouldRecover = {
                !disposed &&
                    mapConfigured &&
                    firstEnhancedLocationReceived &&
                    followVehicle &&
                    !cameraDetachedByGesture &&
                    navigationCameraState != NavigationCameraState.FOLLOWING &&
                    navigationCameraState != NavigationCameraState.TRANSITION_TO_FOLLOWING
            },
            recover = {
                postRerouteCameraRecoveries += 1
                applyCameraMode(animate = false)
                android.util.Log.d(
                    "RiderXNavStability",
                    "Câmera recuperada após reroute sem sobrescrever gesto do motorista.",
                )
                channel.invokeMethod(
                    "cameraRecovery",
                    mapOf("reason" to "post_reroute_stuck", "source" to "stage_10_44"),
                )
            },
        )
    }

    private fun applyCameraMode(animate: Boolean) {
        if (!followVehicle || cameraDetachedByGesture) {
            navigationCamera.requestNavigationCameraToIdle()
            return
        }

        configureFollowingCameraFraming()
        if (navigationMode) {
            viewportDataSource.followingBearingPropertyOverride(null)
            viewportDataSource.followingZoomPropertyOverride(navigationZoom)
        } else {
            viewportDataSource.followingBearingPropertyOverride(0.0)
            viewportDataSource.followingZoomPropertyOverride(navigationZoom)
        }
        viewportDataSource.followingPitchPropertyOverride(followingPitch())
        viewportDataSource.overviewPitchPropertyOverride(overviewPitch())
        viewportDataSource.overviewBearingPropertyOverride(0.0)
        viewportDataSource.evaluate()
        navigationCamera.requestNavigationCameraToFollowing(
            stateTransitionOptions = NavigationCameraTransitionOptions.Builder()
                .maxDuration(if (animate) if (liveNavigation) 420L else 320L else 0L)
                .build()
        )
    }

    private fun renderInitialCamera() {
        if (firstEnhancedLocationReceived) return
        val initial = pointFrom(arguments["vehiclePosition"])
            ?: pointFrom(arguments["currentPosition"])
            ?: return
        val bearing = (arguments["bearing"] as? Number)?.toDouble() ?: 0.0
        mapView.mapboxMap.setCamera(
            CameraOptions.Builder()
                .center(initial)
                .zoom(navigationZoom)
                .pitch(followingPitch())
                .bearing(if (navigationMode) bearing else 0.0)
                .build()
        )
    }

    private fun renderRoutes(force: Boolean) {
        if (!styleReady || disposed) return
        val currentNativeRoutes = navigation.getNavigationRoutes()
        if (currentNativeRoutes.isNotEmpty()) {
            clearFallbackRouteRendering()
            officialRouteRenderer.renderRoutes(currentNativeRoutes, force)
            renderedRouteSignature = buildRouteSignature(arguments)
            return
        }
        // Fallback visual temporário para uma geometria vinda do Flutter quando
        // ainda não existe NavigationRoute nativa. Nunca é o renderer principal
        // durante active guidance e não possui rastro percorrido.
        val signature = buildRouteSignature(arguments)
        if (!force && signature == renderedRouteSignature) return
        val startedNanos = System.nanoTime()

        val alternatives = if (nativeRouteOptions.isNotEmpty()) {
            nativeRouteOptions
        } else {
            routeOptions(arguments["alternativeRoutes"])
        }
        val selectedRouteId = nativeNavigationRoutes.firstOrNull()?.id
            ?: arguments["selectedRouteId"]?.toString()
        val primary = if (nativePrimaryPoints.size >= 2) {
            nativePrimaryPoints
        } else {
            pointsFrom(arguments["routePoints"])
        }
        val showRoute = arguments["showRoute"] as? Boolean ?: false
        val palette = routePalette()
        val manager = ensureRoutePolylineManager()
        val specs = ArrayList<PolylineRenderSpec>()

        alternatives.forEachIndexed { index, route ->
            if (route.id == selectedRouteId || route.points.size < 2) return@forEachIndexed
            specs += PolylineRenderSpec(
                key = "alternative:${route.id}:casing",
                points = route.points,
                color = palette.alternativeCasing,
                width = if (navigationMode) 6.0 else 5.0,
                opacity = 0.90,
                sortKey = (index * 2).toDouble(),
            )
            specs += PolylineRenderSpec(
                key = "alternative:${route.id}:line",
                points = route.points,
                color = palette.alternativeLine,
                width = if (navigationMode) 3.1 else 2.6,
                opacity = 0.96,
                sortKey = (index * 2 + 1).toDouble(),
                routeId = route.id,
            )
        }

        syncManagedPolylines(
            manager = manager,
            managed = routePolylines,
            specs = specs,
        )
        keepLayerBelowNativePuck("riderx-native-route-base")
        renderedRouteSignature = signature
        renderRemainingRoute(primary, showRoute, palette)

        val elapsed = System.nanoTime() - startedNanos
        routeUpdateCount += 1
        routeUpdateTotalNanos += elapsed
        routeUpdateMaxNanos = maxOf(routeUpdateMaxNanos, elapsed)
    }

    private fun clearFallbackRouteRendering() {
        routeManager?.let { manager ->
            syncManagedPolylines(manager, routePolylines, emptyList())
        }
        remainingRouteManager?.let { manager ->
            syncManagedPolylines(manager, remainingPolylines, emptyList())
        }
        routeIdByAnnotationId.clear()
    }

    private fun ensureRoutePolylineManager(): PolylineAnnotationManager {
        val existing = routeManager
        if (existing != null) return existing

        val manager = mapView.annotations.createPolylineAnnotationManager(
            AnnotationConfig(
                layerId = "riderx-native-route-base",
                belowLayerId = LocationComponentConstants.LOCATION_INDICATOR_LAYER,
            )
        )
        routeManager = manager
        if (!routeClickListenerRegistered) {
            manager.addClickListener(
                OnPolylineAnnotationClickListener { annotation ->
                    val routeId = routeIdByAnnotationId[annotation.id.toString()]
                    if (routeId == null) {
                        false
                    } else {
                        if (!selectNativeRoute(routeId)) {
                            channel.invokeMethod("routeSelected", routeId)
                        }
                        true
                    }
                }
            )
            routeClickListenerRegistered = true
        }
        return manager
    }

    private fun ensureRemainingPolylineManager(): PolylineAnnotationManager {
        val existing = remainingRouteManager
        if (existing != null) return existing

        return mapView.annotations.createPolylineAnnotationManager(
            AnnotationConfig(
                layerId = "riderx-native-route-remaining",
                belowLayerId = LocationComponentConstants.LOCATION_INDICATOR_LAYER,
            )
        ).also { remainingRouteManager = it }
    }

    private fun syncManagedPolylines(
        manager: PolylineAnnotationManager,
        managed: LinkedHashMap<String, ManagedPolyline>,
        specs: List<PolylineRenderSpec>,
    ) {
        val expectedKeys = HashSet<String>(specs.size)
        specs.forEach { spec ->
            if (spec.points.size < 2) return@forEach
            expectedKeys += spec.key
            val pointsHash = spec.points.hashCode()
            val current = managed[spec.key]
            if (current == null) {
                val annotation = manager.create(
                    PolylineAnnotationOptions()
                        .withPoints(spec.points)
                        .withLineColor(spec.color)
                        .withLineWidth(spec.width)
                        .withLineOpacity(spec.opacity)
                        .withLineSortKey(spec.sortKey)
                )
                managed[spec.key] = ManagedPolyline(
                    annotation = annotation,
                    pointsHash = pointsHash,
                    color = spec.color,
                    width = spec.width,
                    opacity = spec.opacity,
                    sortKey = spec.sortKey,
                )
                spec.routeId?.let {
                    routeIdByAnnotationId[annotation.id.toString()] = it
                }
                return@forEach
            }

            spec.routeId?.let {
                routeIdByAnnotationId[current.annotation.id.toString()] = it
            } ?: routeIdByAnnotationId.remove(current.annotation.id.toString())

            val changed = current.pointsHash != pointsHash ||
                current.color != spec.color ||
                current.width != spec.width ||
                current.opacity != spec.opacity ||
                current.sortKey != spec.sortKey
            if (!changed) return@forEach

            current.annotation.points = spec.points
            current.annotation.lineColorInt = spec.color
            current.annotation.lineWidth = spec.width
            current.annotation.lineOpacity = spec.opacity
            current.annotation.lineSortKey = spec.sortKey
            manager.update(current.annotation)
            current.pointsHash = pointsHash
            current.color = spec.color
            current.width = spec.width
            current.opacity = spec.opacity
            current.sortKey = spec.sortKey
        }

        val obsoleteKeys = managed.keys.filterNot { it in expectedKeys }
        obsoleteKeys.forEach { key ->
            val removed = managed.remove(key) ?: return@forEach
            routeIdByAnnotationId.remove(removed.annotation.id.toString())
            manager.delete(removed.annotation)
        }
    }

    private fun renderRemainingRoute(
        primary: List<Point>,
        showRoute: Boolean,
        palette: RoutePalette,
    ) {
        if (!styleReady || disposed) return
        val manager = ensureRemainingPolylineManager()
        if (!showRoute || primary.size < 2) {
            syncManagedPolylines(manager, remainingPolylines, emptyList())
            return
        }

        val specs = ArrayList<PolylineRenderSpec>()
        specs += PolylineRenderSpec(
            key = "fallback-primary:casing",
            points = primary,
            color = palette.primaryCasing,
            width = if (navigationMode) 7.0 else 5.9,
            opacity = palette.primaryCasingOpacity,
            sortKey = 2000.0,
        )
        val segments = splitRouteForGradient(primary, 12)
        segments.forEachIndexed { index, points ->
            val progress = if (segments.size <= 1) 0.0 else {
                index.toDouble() / (segments.size - 1)
            }
            specs += PolylineRenderSpec(
                key = "fallback-primary:gradient:$index",
                points = points,
                color = interpolateColor(
                    palette.primaryStart,
                    palette.primaryEnd,
                    progress,
                ),
                width = if (navigationMode) 4.7 else 3.9,
                opacity = 1.0,
                sortKey = 2001.0 + index / 100.0,
            )
        }
        syncManagedPolylines(manager, remainingPolylines, specs)
        keepLayerBelowNativePuck("riderx-native-route-remaining")
    }

    private fun renderEndpoints() {
        if (!styleReady || disposed) return
        val route = if (nativePrimaryPoints.size >= 2) {
            nativePrimaryPoints
        } else {
            pointsFrom(arguments["routePoints"])
        }
        val showRoute = arguments["showRoute"] as? Boolean ?: false
        val origin = if (showRoute && route.isNotEmpty()) {
            route.first()
        } else {
            pointFrom(arguments["currentPosition"])
        }
        val destination = pointFrom(arguments["destination"])
        val accent = if (darkTheme) Color.rgb(249, 133, 24) else Color.rgb(124, 58, 237)

        val previousOrigin = endpointManager
        val nextOrigin = if (origin != null) {
            val originLayerId = "riderx-native-origin-${++originLayerGeneration}"
            mapView.annotations.createCircleAnnotationManager(
                AnnotationConfig(
                    layerId = originLayerId,
                    belowLayerId = LocationComponentConstants.LOCATION_INDICATOR_LAYER,
                )
            ).also { manager ->
                manager.create(
                    CircleAnnotationOptions()
                        .withPoint(origin)
                        .withCircleColor(accent)
                        .withCircleRadius(7.0)
                        .withCircleStrokeColor(Color.WHITE)
                        .withCircleStrokeWidth(3.0)
                        .withCircleSortKey(2000.0)
                )
                keepLayerBelowNativePuck(originLayerId)
            }
        } else {
            null
        }
        endpointManager = nextOrigin
        previousOrigin?.let { old ->
            mapView.post {
                if (!disposed) runCatching { mapView.annotations.removeAnnotationManager(old) }
            }
        }

        val previousDestination = destinationManager
        val nextDestination = if (destination != null) {
            mapView.annotations.createPointAnnotationManager().also { manager ->
                manager.create(
                    PointAnnotationOptions()
                        .withPoint(destination)
                        .withIconImage(createDestinationPinBitmap(accent))
                        .withIconAnchor(IconAnchor.BOTTOM)
                        .withIconSize(0.72)
                        .withSymbolSortKey(2001.0)
                )
            }
        } else {
            null
        }
        destinationManager = nextDestination
        previousDestination?.let { old ->
            mapView.post {
                if (!disposed) runCatching { mapView.annotations.removeAnnotationManager(old) }
            }
        }
    }

    private fun keepLayerBelowNativePuck(layerId: String, attempt: Int = 0) {
        if (disposed || !styleReady) return
        val style = mapView.mapboxMap.style ?: return
        val puckLayerId = LocationComponentConstants.LOCATION_INDICATOR_LAYER
        val routeExists = style.styleLayerExists(layerId)
        val puckExists = style.styleLayerExists(puckLayerId)

        if (routeExists && puckExists) {
            runCatching {
                mapView.mapboxMap.moveStyleLayer(
                    layerId,
                    LayerPosition(null, puckLayerId, null),
                )
            }
            return
        }

        // O Location Component pode publicar a camada do puck alguns frames
        // depois do callback de estilo. Tentativas curtas evitam que a rota
        // permaneça acima da seta em aparelhos mais lentos.
        if (attempt < 12) {
            mapView.postDelayed(
                { keepLayerBelowNativePuck(layerId, attempt + 1) },
                40L,
            )
        }
    }

    private fun splitRouteForGradient(points: List<Point>, requestedSegments: Int): List<List<Point>> {
        if (points.size < 2) return emptyList()
        val segmentCount = min(requestedSegments, points.size - 1).coerceAtLeast(1)
        return (0 until segmentCount).mapNotNull { segment ->
            val start = floor(segment * (points.size - 1).toDouble() / segmentCount).toInt()
            val end = ceil((segment + 1) * (points.size - 1).toDouble() / segmentCount)
                .toInt()
                .coerceAtMost(points.lastIndex)
            if (end <= start) null else points.subList(start, end + 1)
        }
    }

    private fun interpolateColor(start: Int, end: Int, progress: Double): Int {
        val t = progress.coerceIn(0.0, 1.0)
        fun channel(valueStart: Int, valueEnd: Int): Int =
            (valueStart + (valueEnd - valueStart) * t).toInt().coerceIn(0, 255)
        return Color.argb(
            channel(Color.alpha(start), Color.alpha(end)),
            channel(Color.red(start), Color.red(end)),
            channel(Color.green(start), Color.green(end)),
            channel(Color.blue(start), Color.blue(end)),
        )
    }

    private fun createDestinationPinBitmap(color: Int): Bitmap {
        val width = 72
        val height = 88
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = color }
        val path = Path().apply {
            moveTo(width / 2f, height.toFloat())
            cubicTo(width * 0.42f, height * 0.78f, width * 0.12f, height * 0.60f, width * 0.12f, height * 0.35f)
            cubicTo(width * 0.12f, height * 0.13f, width * 0.29f, 2f, width / 2f, 2f)
            cubicTo(width * 0.71f, 2f, width * 0.88f, height * 0.13f, width * 0.88f, height * 0.35f)
            cubicTo(width * 0.88f, height * 0.60f, width * 0.58f, height * 0.78f, width / 2f, height.toFloat())
            close()
        }
        canvas.drawPath(path, paint)
        paint.color = Color.WHITE
        canvas.drawCircle(width / 2f, height * 0.35f, width * 0.145f, paint)
        return bitmap
    }

    private data class RoutePalette(
        val primaryStart: Int,
        val primaryEnd: Int,
        val primaryCasing: Int,
        val primaryCasingOpacity: Double,
        val alternativeLine: Int,
        val alternativeCasing: Int,
    )

    private fun routePalette(): RoutePalette =
        if (darkTheme) {
            RoutePalette(
                primaryStart = Color.rgb(242, 112, 22),
                primaryEnd = Color.rgb(255, 176, 32),
                primaryCasing = Color.rgb(51, 35, 21),
                primaryCasingOpacity = 0.82,
                alternativeLine = Color.rgb(210, 216, 224),
                alternativeCasing = Color.rgb(27, 31, 38),
            )
        } else {
            RoutePalette(
                primaryStart = Color.rgb(96, 58, 243),
                primaryEnd = Color.rgb(163, 44, 230),
                primaryCasing = Color.argb(235, 255, 255, 255),
                primaryCasingOpacity = 0.92,
                alternativeLine = Color.rgb(80, 88, 102),
                alternativeCasing = Color.WHITE,
            )
        }

    private fun destinationKey(source: Map<*, *>): String? {
        val destination = pointFrom(source["destination"]) ?: return null
        return "%.6f,%.6f".format(destination.latitude(), destination.longitude())
    }

    private fun ensureNativeRoute(force: Boolean = false, reason: String) {
        if (disposed) return
        val now = SystemClock.elapsedRealtime()
        if (nativeRouteRequestInFlight) {
            val requestAge = now - nativeRouteRequestStartedAtMillis
            if (!force || requestAge < 4_500L) return

            // Uma request antiga não pode impedir um reroute novo. O callback
            // anterior será ignorado pela revisão, mesmo que chegue depois.
            nativeRouteRequestRevision += 1
            nativeRouteRequestInFlight = false
            nativeRouteRequestStartedAtMillis = 0L
            requestedDestinationKey = null
        }
        val destination = pointFrom(arguments["destination"]) ?: return
        val enhancedLocation = latestEnhancedLocation ?: return
        // Solicitações iniciais e mudança de destino usam a mesma posição
        // aprimorada que alimenta o puck. Saída de rota e reroute são tratados
        // internamente pelo Mapbox Navigation SDK.
        val location = enhancedLocation
        val key = destinationKey(arguments) ?: return
        if (!force && requestedDestinationKey == key && navigation.getNavigationRoutes().isNotEmpty()) {
            return
        }

        requestedDestinationKey = key
        nativeRouteReason = reason
        nativeRouteRequestInFlight = true
        nativeRouteRequestStartedAtMillis = now
        val revision = ++nativeRouteRequestRevision
        val origin = Point.fromLngLat(location.longitude, location.latitude)
        val useDepartureBearing = reason == "initial" || reason == "destination_changed"
        val bearing = location.bearing
            ?.takeIf { useDepartureBearing && it.isFinite() }
        channel.invokeMethod(
            "rerouteState",
            mapOf(
                "offRoute" to offRoute,
                "recalculating" to true,
                "reason" to reason,
                "state" to rerouteState.name.lowercase(),
            ),
        )

        val routeOptions = RouteOptions.builder()
            .applyDefaultNavigationOptions()
            .applyLanguageAndVoiceUnitOptions(activity)
            .coordinatesList(listOf(origin, destination))
            .geometries(DirectionsCriteria.GEOMETRY_POLYLINE6)
            .alternatives(true)
            .layersList(listOf(navigation.getZLevel(), null))
            .apply {
                bearing?.let { angle ->
                    val normalized = ((angle % 360.0) + 360.0) % 360.0
                    bearingsList(
                        listOf(
                            Bearing.builder()
                                .angle(normalized)
                                .degrees(55.0)
                                .build(),
                            null,
                        )
                    )
                }
            }
            .build()

        navigation.requestRoutes(
            routeOptions,
            object : NavigationRouterCallback {
                override fun onRoutesReady(
                    routes: List<NavigationRoute>,
                    @RouterOrigin routerOrigin: String,
                ) {
                    if (disposed || revision != nativeRouteRequestRevision) return
                    nativeRouteRequestInFlight = false
                    nativeRouteRequestStartedAtMillis = 0L
                    if (routes.isEmpty()) {
                        scheduleNativeRouteRetry(reason)
                        return
                    }
                    nativeRouteRetryCount = 0
                    navigation.setNavigationRoutes(routes)
                }

                override fun onFailure(
                    reasons: List<RouterFailure>,
                    routeOptions: RouteOptions,
                ) {
                    if (revision != nativeRouteRequestRevision) return
                    nativeRouteRequestInFlight = false
                    nativeRouteRequestStartedAtMillis = 0L
                    requestedDestinationKey = null
                    scheduleNativeRouteRetry(reason)
                }

                override fun onCanceled(
                    routeOptions: RouteOptions,
                    @RouterOrigin routerOrigin: String,
                ) {
                    if (revision == nativeRouteRequestRevision) {
                        nativeRouteRequestInFlight = false
                        nativeRouteRequestStartedAtMillis = 0L
                    }
                }
            }
        )

        // O router pode ficar aguardando conectividade sem devolver callback.
        // Após 6 s a request é invalidada e uma nova tentativa usa a posição
        // mais recente, sem congelar a navegação local.
        mapView.postDelayed({
            if (
                disposed ||
                revision != nativeRouteRequestRevision ||
                !nativeRouteRequestInFlight
            ) {
                return@postDelayed
            }
            nativeRouteRequestRevision += 1
            nativeRouteRequestInFlight = false
            nativeRouteRequestStartedAtMillis = 0L
            requestedDestinationKey = null
            nativeRouteReason = "request_timeout"
            scheduleNativeRouteRetry(reason)
        }, 6_000L)
    }

    private fun scheduleNativeRouteRetry(reason: String) {
        if (nativeRouteRetryCount >= 5) {
            rerouteState = RiderXRerouteState.IDLE
            channel.invokeMethod(
                "rerouteState",
                mapOf(
                    "offRoute" to offRoute,
                    "recalculating" to false,
                    "failed" to true,
                    "state" to rerouteState.name.lowercase(),
                ),
            )
            // Libera o fallback Flutter somente depois de todas as tentativas
            // nativas falharem; enquanto isso o puck continua local.
            channel.invokeMethod("nativeGuidanceState", false)
            return
        }
        nativeRouteRetryCount += 1
        val revision = nativeRouteRequestRevision
        val delay = min(15_000L, 2_000L * nativeRouteRetryCount * nativeRouteRetryCount)
        mapView.postDelayed({
            if (disposed || revision != nativeRouteRequestRevision) return@postDelayed
            ensureNativeRoute(force = true, reason = reason)
        }, delay)
    }

    private fun applyNativeRoutes(routes: List<NavigationRoute>, rerouted: Boolean) {
        val primary = routes.firstOrNull() ?: return
        val parsed = routes.mapNotNull { route ->
            val geometry = route.directionsRoute.geometry()?.takeIf { it.isNotBlank() }
                ?: return@mapNotNull null
            val points = runCatching { PolylineUtils.decode(geometry, 6) }
                .getOrDefault(emptyList())
            if (points.size < 2) return@mapNotNull null
            route to points
        }
        if (parsed.isEmpty()) return

        nativeNavigationRoutes = routes
        nativePrimaryPoints = parsed.first().second
        nativeRouteOptions = parsed.map { (route, points) ->
            NativeRouteOption(route.id, points)
        }
        val geometry = primary.directionsRoute.geometry().orEmpty()
        lastNativeRouteSignature = "${primary.id}:${geometry.hashCode()}:${geometry.length}"
        renderedRouteSignature = null
        offRoute = false
        if (rerouted) rerouteCompletedCount += 1
        rerouteState = RiderXRerouteState.IDLE

        viewportDataSource.onRouteChanged(primary)
        viewportDataSource.evaluate()
        if (rerouted) {
            armPostRerouteCameraRecovery()
        }
        renderRoutes(force = true)
        renderEndpoints()
        channel.invokeMethod("nativeGuidanceState", true)
        channel.invokeMethod(
            "rerouteState",
            mapOf(
                "offRoute" to false,
                "recalculating" to false,
                "state" to rerouteState.name.lowercase(),
            ),
        )
        val bridgePoints = routePointsForFlutter(nativePrimaryPoints)
        channel.invokeMethod(
            "nativeRouteUpdated",
            mapOf(
                "routeId" to primary.id,
                "points" to bridgePoints.map {
                    mapOf("lat" to it.latitude(), "lng" to it.longitude())
                },
                "distanceMeters" to primary.directionsRoute.distance(),
                "durationSeconds" to primary.directionsRoute.duration(),
                "rerouted" to rerouted,
                "navigationSteps" to routeStepsForFlutter(primary),
            ),
        )
        syncNativeRouteToClient(primary)
        nativeRouteReason = "active"
    }

    private fun routeStepsForFlutter(route: NavigationRoute): List<Map<String, Any>> =
        route.directionsRoute.legs().orEmpty().flatMap { leg ->
            leg.steps().orEmpty().map { step ->
                val maneuver = step.maneuver()
                val location = maneuver.location()
                mapOf(
                    "name" to step.name().orEmpty(),
                    "reference" to step.ref().orEmpty(),
                    "destinations" to step.destinations().orEmpty(),
                    "maneuverType" to maneuver.type().orEmpty(),
                    "maneuverModifier" to maneuver.modifier().orEmpty(),
                    "instruction" to maneuver.instruction().orEmpty(),
                    "distanceMeters" to step.distance(),
                    "durationSeconds" to step.duration(),
                    "bearingBefore" to (maneuver.bearingBefore() ?: 0.0),
                    "bearingAfter" to (maneuver.bearingAfter() ?: 0.0),
                    "location" to mapOf(
                        "lat" to location.latitude(),
                        "lng" to location.longitude(),
                    ),
                )
            }
        }

    private fun routePointsForFlutter(points: List<Point>, maxPoints: Int = 240): List<Point> {
        if (points.size <= maxPoints || maxPoints < 3) return points
        val result = ArrayList<Point>(maxPoints)
        result += points.first()
        val interiorCount = maxPoints - 2
        for (index in 1..interiorCount) {
            val sourceIndex = ((index.toDouble() / (interiorCount + 1)) * (points.size - 1))
                .toInt()
                .coerceIn(1, points.lastIndex - 1)
            val candidate = points[sourceIndex]
            if (candidate != result.last()) result += candidate
        }
        if (result.last() != points.last()) result += points.last()
        return result
    }

    private fun selectNativeRoute(routeId: String): Boolean {
        val selected = nativeNavigationRoutes.firstOrNull { it.id == routeId } ?: return false
        if (nativeNavigationRoutes.firstOrNull()?.id == routeId) return true
        val reordered = nativeNavigationRoutes
            .filterNot { it.id == routeId }
            .toMutableList()
            .apply { add(0, selected) }
        nativeRouteReason = "alternative_selected"
        navigation.setNavigationRoutes(reordered)
        return true
    }

    private fun syncNativeRouteToClient(route: NavigationRoute) {
        val rideId = arguments["rideId"]?.toString()?.takeIf { it.isNotBlank() } ?: return
        val urlBase = arguments["supabaseUrl"]?.toString()?.takeIf { it.startsWith("http") } ?: return
        val anonKey = arguments["supabaseAnonKey"]?.toString()?.takeIf { it.isNotBlank() } ?: return
        val accessToken = arguments["supabaseAccessToken"]?.toString()?.takeIf { it.isNotBlank() } ?: return
        val geometry = route.directionsRoute.geometry()?.takeIf { it.isNotBlank() } ?: return
        val headingToPickup = arguments["headingToPickup"] as? Boolean ?: false
        val signature = "${route.id}:${geometry.hashCode()}:$headingToPickup"
        if (signature == lastSyncedRouteSignature) return
        lastSyncedRouteSignature = signature

        val payload = JSONObject().apply {
            put("p_ride_id", rideId)
            put("p_route_id", route.id)
            put("p_encoded_polyline", geometry)
            put("p_geometry_format", "polyline6")
            put("p_distance_m", route.directionsRoute.distance())
            put("p_duration_s", route.directionsRoute.duration())
            put("p_heading_to_pickup", headingToPickup)
        }

        routeSyncExecutor.execute {
            runCatching {
                val connection = URL(
                    "$urlBase/rest/v1/rpc/upsert_ride_navigation_route_rpc"
                ).openConnection() as HttpURLConnection
                try {
                    connection.requestMethod = "POST"
                    connection.connectTimeout = 8_000
                    connection.readTimeout = 8_000
                    connection.doOutput = true
                    connection.setRequestProperty("apikey", anonKey)
                    connection.setRequestProperty("Authorization", "Bearer $accessToken")
                    connection.setRequestProperty("Content-Type", "application/json")
                    connection.setRequestProperty("Accept", "application/json")
                    connection.outputStream.use { stream ->
                        stream.write(payload.toString().toByteArray(Charsets.UTF_8))
                    }
                    if (connection.responseCode in 200..299) {
                        connection.inputStream?.close()
                    } else {
                        connection.errorStream?.close()
                    }
                } finally {
                    connection.disconnect()
                }
            }.onFailure {
                if (lastSyncedRouteSignature == signature) {
                    lastSyncedRouteSignature = null
                }
            }
        }
    }

    private data class NativeRouteOption(
        val id: String,
        val points: List<Point>,
    )

    private fun routeOptions(value: Any?): List<NativeRouteOption> =
        (value as? List<*>)?.mapNotNull { raw ->
            val map = raw as? Map<*, *> ?: return@mapNotNull null
            val id = map["id"]?.toString()?.takeIf { it.isNotBlank() }
                ?: return@mapNotNull null
            NativeRouteOption(id, pointsFrom(map["points"]))
        }.orEmpty()

    private fun pointsFrom(value: Any?): List<Point> =
        (value as? List<*>)?.mapNotNull(::pointFrom).orEmpty()

    private fun pointFrom(value: Any?): Point? {
        val map = value as? Map<*, *> ?: return null
        val lat = (map["lat"] as? Number)?.toDouble() ?: return null
        val lng = (map["lng"] as? Number)?.toDouble() ?: return null
        if (!lat.isFinite() || !lng.isFinite() || lat !in -90.0..90.0 || lng !in -180.0..180.0) {
            return null
        }
        return Point.fromLngLat(lng, lat)
    }

    private fun buildRouteSignature(value: Map<*, *>): String {
        lastNativeRouteSignature?.let {
            return "native|$it|$darkTheme|$navigationMode|$liveNavigation"
        }
        val builder = StringBuilder()
            .append(value["navigationMode"])
            .append('|')
            .append(value["showRoute"])
            .append('|')
            .append(value["selectedRouteId"])
            .append('|')
        fun appendPoints(points: List<Point>) {
            builder.append(points.size).append(':')
            points.forEach { point ->
                builder
                    .append("%.5f".format(point.latitude()))
                    .append(',')
                    .append("%.5f".format(point.longitude()))
                    .append(';')
            }
        }
        appendPoints(pointsFrom(value["routePoints"]))
        routeOptions(value["alternativeRoutes"]).forEach { route ->
            builder.append('|').append(route.id).append('=')
            appendPoints(route.points)
        }
        return builder.toString()
    }
}
