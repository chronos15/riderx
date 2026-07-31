package com.insiders.riderx

import android.app.Activity
import android.content.Context
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.os.SystemClock
import android.view.View
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.setViewTreeLifecycleOwner
import com.mapbox.bindgen.Value
import com.mapbox.common.location.Location
import com.mapbox.geojson.Point
import com.mapbox.maps.CameraOptions
import com.mapbox.maps.EdgeInsets
import com.mapbox.maps.ImageHolder
import com.mapbox.maps.LayerPosition
import com.mapbox.maps.MapInitOptions
import com.mapbox.maps.MapView
import com.mapbox.maps.MapboxExperimental
import com.mapbox.maps.extension.style.layers.properties.generated.IconAnchor
import com.mapbox.maps.plugin.LocationPuck2D
import com.mapbox.maps.plugin.PuckBearing
import com.mapbox.maps.plugin.annotation.AnnotationConfig
import com.mapbox.maps.plugin.annotation.annotations
import com.mapbox.maps.plugin.annotation.generated.CircleAnnotationManager
import com.mapbox.maps.plugin.annotation.generated.CircleAnnotationOptions
import com.mapbox.maps.plugin.annotation.generated.PointAnnotationManager
import com.mapbox.maps.plugin.annotation.generated.PointAnnotationOptions
import com.mapbox.maps.plugin.annotation.generated.PolylineAnnotationManager
import com.mapbox.maps.plugin.annotation.generated.PolylineAnnotationOptions
import com.mapbox.maps.plugin.annotation.generated.createCircleAnnotationManager
import com.mapbox.maps.plugin.annotation.generated.createPointAnnotationManager
import com.mapbox.maps.plugin.annotation.generated.createPolylineAnnotationManager
import com.mapbox.maps.plugin.gestures.OnMoveListener
import com.mapbox.maps.plugin.gestures.gestures
import com.mapbox.maps.plugin.locationcomponent.LocationComponentConstants
import com.mapbox.maps.plugin.locationcomponent.location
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

class RiderXClientRideMapFactory(
    private val messenger: BinaryMessenger,
    private val activity: Activity,
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(
        context: Context,
        viewId: Int,
        args: Any?,
    ): PlatformView = RiderXClientRideMap(
        activity = activity,
        viewId = viewId,
        messenger = messenger,
        initialArguments = args as? Map<*, *> ?: emptyMap<Any, Any>(),
    )
}

/**
 * Mapa nativo usado pelo cliente durante toda a fase ativa da corrida.
 *
 * A posição recebida pelo Realtime é injetada no NavigationLocationProvider,
 * portanto o cliente vê o mesmo puck nativo do motorista sem usar um asset.
 * A câmera é sempre TOP (norte para cima) e nunca acompanha automaticamente:
 * apenas o método `recenter` altera o centro para a posição do motorista.
 */
@OptIn(MapboxExperimental::class)
private class RiderXClientRideMap(
    private val activity: Activity,
    viewId: Int,
    messenger: BinaryMessenger,
    initialArguments: Map<*, *>,
) : PlatformView {
    private val mapView = MapView(
        activity,
        MapInitOptions(
            context = activity,
            textureView = true,
            styleUri = null,
            mapName = "riderx-client-driver-topview",
        ),
    )
    private val channel = MethodChannel(
        messenger,
        "riderx/client_driver_tracking_map_$viewId",
    )
    private val navigationLocationProvider = NavigationLocationProvider()
    private val motionSmoother = RiderXClientDriverMotionSmoother()

    private var arguments: Map<*, *> = initialArguments
    private var latestDriverLocationArguments: Map<*, *> = initialArguments
    private var styleReady = false
    private var mapConfigured = false
    private var styleLoadGeneration = 0
    private var lastStyleError: String? = null
    private var disposed = false
    private var is3D = true
    private var darkTheme = false
    private var bottomPaddingDp = 185.0
    private var navigationZoom = 16.65
    private var initialCameraApplied = false
    private var renderedRouteSignature: String? = null
    private var renderedLocationSignature: String? = null
    private var routeManager: PolylineAnnotationManager? = null
    private var routeLayerGeneration = 0
    private var endpointManager: CircleAnnotationManager? = null
    private var originLayerGeneration = 0
    private var destinationManager: PointAnnotationManager? = null
    private var intermediateManager: PointAnnotationManager? = null
    private var buildings3DController: RiderXClientMap3DBuildingsController? = null

    init {
        val lifecycleOwner = activity as? LifecycleOwner
            ?: error("A MainActivity precisa implementar LifecycleOwner para hospedar o Mapbox.")
        mapView.setViewTreeLifecycleOwner(lifecycleOwner)

        readArgumentState(initialArguments)
        buildings3DController = RiderXClientMap3DBuildingsController(darkTheme)
        mapView.setBackgroundColor(backgroundColor())
        configureChannel()
        configureMapWhenAttached()
    }

    override fun getView(): View = mapView

    override fun dispose() {
        if (disposed) return
        disposed = true
        channel.setMethodCallHandler(null)
        routeManager?.let { manager ->
            runCatching { mapView.annotations.removeAnnotationManager(manager) }
        }
        endpointManager?.let { manager ->
            runCatching { mapView.annotations.removeAnnotationManager(manager) }
        }
        destinationManager?.let { manager ->
            runCatching { mapView.annotations.removeAnnotationManager(manager) }
        }
        intermediateManager?.let { manager ->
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
            },
        )
    }

    private fun configureMapOnce() {
        if (mapConfigured || disposed) return
        mapConfigured = true
        mapView.setMaximumFps(60)
        mapView.location.apply {
            setLocationProvider(navigationLocationProvider)
            locationPuck = LocationPuck2D(
                bearingImage = ImageHolder.from(
                    com.mapbox.navigation.ui.components.R.drawable.mapbox_navigation_puck_icon,
                ),
                scaleExpression =
                    "[\"interpolate\",[\"linear\"],[\"zoom\"]," +
                        "10,0.72,14,0.82,18,0.94,22,1.04]",
            )
            puckBearing = PuckBearing.COURSE
            puckBearingEnabled = true
            enabled = true
        }

        // Qualquer gesto deixa a câmera exatamente onde o passageiro escolheu.
        // Atualizações Realtime continuam movendo apenas o puck.
        mapView.gestures.addOnMoveListener(
            object : OnMoveListener {
                override fun onMoveBegin(detector: MoveGestureDetector) {
                    channel.invokeMethod("cameraDetached", null)
                }

                override fun onMove(detector: MoveGestureDetector): Boolean = false
                override fun onMoveEnd(detector: MoveGestureDetector) = Unit
            },
        )

        loadStyle()
    }

    private fun configureChannel() {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "updateConfiguration" -> {
                    val next = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
                    applyMapConfiguration(next)
                    result.success(true)
                }
                "updateDriverLocation" -> {
                    val next = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
                    latestDriverLocationArguments = next
                    val diagnostics = if (styleReady) {
                        updateRemoteDriverPuck(next, force = false)
                    } else {
                        mapOf("accepted" to true, "deferredUntilStyleReady" to true)
                    }
                    result.success(diagnostics)
                }
                // Compatibilidade com builds Flutter anteriores ao Hotfix 10.40.34.
                "update" -> {
                    val next = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
                    applyMapConfiguration(next)
                    if (next["vehiclePosition"] != null) {
                        latestDriverLocationArguments = next
                        if (styleReady) updateRemoteDriverPuck(next, force = false)
                    }
                    result.success(true)
                }
                "recenter" -> {
                    recenterOnDriver(animate = true)
                    result.success(true)
                }
                "getState" -> result.success(
                    mapOf(
                        "ready" to styleReady,
                        "error" to lastStyleError,
                        "automaticRecentering" to false,
                        "topView" to true,
                        "nativePuck" to true,
                        "adaptiveRemoteMotion" to true,
                        "routeProjectedMotion" to true,
                    ),
                )
                else -> result.notImplemented()
            }
        }
    }

    private fun applyMapConfiguration(next: Map<*, *>) {
        val shouldReloadStyle = (next["darkTheme"] as? Boolean) != darkTheme
        val previous3D = is3D
        applyArguments(next, reloadStyle = shouldReloadStyle)
        if (!shouldReloadStyle && previous3D != is3D && mapConfigured) {
            applyDimensionMode(animate = true)
        }
    }

    private fun loadStyle(forceLightFallback: Boolean = false) {
        if (!mapConfigured || disposed) return
        styleReady = false
        lastStyleError = null
        val generation = ++styleLoadGeneration
        channel.invokeMethod("mapLoading", null)

        val styleUri = if (forceLightFallback) {
            RiderXClientMapStyles.LIGHT
        } else {
            RiderXClientMapStyles.forTheme(darkTheme)
        }
        mapView.setBackgroundColor(
            if (forceLightFallback || !darkTheme) Color.rgb(239, 243, 248)
            else Color.rgb(18, 22, 28),
        )

        mapView.mapboxMap.loadStyle(styleUri) { style ->
            if (disposed || generation != styleLoadGeneration) return@loadStyle
            buildings3DController?.bind(style, enabled = is3D)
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
            renderedLocationSignature = null
            motionSmoother.updateRoute(
                pointsFrom(arguments["routePoints"]).map { it.toClientGeoPoint() },
            )
            renderRoutes(force = true)
            renderEndpoints()
            updateRemoteDriverPuck(latestDriverLocationArguments, force = true)
            renderInitialCameraOnce()
            channel.invokeMethod(
                "mapReady",
                mapOf(
                    "fallbackLightStyle" to forceLightFallback,
                    "automaticRecentering" to false,
                ),
            )
        }

        mapView.postDelayed({
            if (disposed || generation != styleLoadGeneration || styleReady) return@postDelayed
            if (!forceLightFallback) {
                loadStyle(forceLightFallback = true)
            } else {
                lastStyleError = "Não foi possível carregar o mapa Mapbox."
                channel.invokeMethod("mapError", lastStyleError)
            }
        }, 7_000L)
    }

    private fun readArgumentState(next: Map<*, *>) {
        arguments = next
        is3D = next["is3D"] as? Boolean ?: is3D
        darkTheme = next["darkTheme"] as? Boolean ?: darkTheme
        bottomPaddingDp = (next["bottomPadding"] as? Number)?.toDouble() ?: bottomPaddingDp
        navigationZoom = (next["navigationZoom"] as? Number)?.toDouble() ?: navigationZoom
        if (next["vehiclePosition"] != null) {
            latestDriverLocationArguments = next
        }
        motionSmoother.updateRoute(
            pointsFrom(next["routePoints"]).map { it.toClientGeoPoint() },
        )
    }

    private fun applyArguments(next: Map<*, *>, reloadStyle: Boolean) {
        readArgumentState(next)
        if (!mapConfigured) return

        if (reloadStyle) {
            buildings3DController?.detach()
            buildings3DController = RiderXClientMap3DBuildingsController(darkTheme)
            loadStyle()
            return
        }

        buildings3DController?.setEnabled(is3D)
        if (styleReady) {
            renderRoutes(force = false)
            renderEndpoints()
        }
        // Deliberadamente não altera centro, zoom ou bearing aqui.
        // Mudanças de status e localização nunca recentralizam o cliente.
    }

    private fun renderInitialCameraOnce() {
        if (initialCameraApplied) return
        val initial = pointFrom(arguments["vehiclePosition"])
            ?: pointFrom(arguments["currentPosition"])
            ?: return
        initialCameraApplied = true
        mapView.mapboxMap.setCamera(
            CameraOptions.Builder()
                .center(initial)
                .zoom(navigationZoom)
                .bearing(0.0)
                .pitch(if (is3D) 38.0 else 0.0)
                .padding(cameraPadding())
                .build(),
        )
    }

    private fun recenterOnDriver(animate: Boolean) {
        val driver = navigationLocationProvider.lastLocation?.let {
            Point.fromLngLat(it.longitude, it.latitude)
        } ?: pointFrom(latestDriverLocationArguments["vehiclePosition"])
            ?: pointFrom(arguments["vehiclePosition"])
            ?: return
        val camera = CameraOptions.Builder()
            .center(driver)
            .zoom(navigationZoom)
            .bearing(0.0)
            .pitch(if (is3D) 38.0 else 0.0)
            .padding(cameraPadding())
            .build()
        mapView.mapboxMap.setCamera(camera)
    }

    private fun applyDimensionMode(animate: Boolean) {
        if (!mapConfigured) return
        buildings3DController?.setEnabled(is3D)
        val state = mapView.mapboxMap.cameraState
        val camera = CameraOptions.Builder()
            .center(state.center)
            .zoom(state.zoom)
            .bearing(0.0)
            .pitch(if (is3D) 38.0 else 0.0)
            .padding(cameraPadding())
            .build()
        mapView.mapboxMap.setCamera(camera)
    }

    private fun cameraPadding(): EdgeInsets {
        val density = activity.resources.displayMetrics.density.toDouble()
        val landscape = activity.resources.configuration.orientation ==
            Configuration.ORIENTATION_LANDSCAPE
        val top = if (landscape) 78.0 else 94.0
        val horizontal = if (landscape) 54.0 else 28.0
        val bottom = max(if (landscape) 86.0 else 104.0, bottomPaddingDp)
        return EdgeInsets(
            top * density,
            horizontal * density,
            bottom * density,
            horizontal * density,
        )
    }

    private fun updateRemoteDriverPuck(
        source: Map<*, *>,
        force: Boolean,
    ): Map<String, Any> {
        val point = pointFrom(source["vehiclePosition"])
            ?: return mapOf("accepted" to false, "reason" to "missing-position")
        val bearing = (source["bearing"] as? Number)?.toDouble()
        val speed = (source["speedMps"] as? Number)
            ?.toDouble()
            ?.coerceAtLeast(0.0)
            ?: 0.0
        val accuracy = (source["accuracyMeters"] as? Number)
            ?.toDouble()
            ?.takeIf { it.isFinite() && it > 0.0 }
            ?.coerceIn(1.0, 150.0)
            ?: 25.0
        val timestamp = (source["locationTimestampMs"] as? Number)?.toLong()
            ?: System.currentTimeMillis()
        val signature = buildString {
            append(point.latitude())
            append('|')
            append(point.longitude())
            append('|')
            append(bearing)
            append('|')
            append(speed)
            append('|')
            append(accuracy)
            append('|')
            append(timestamp)
        }
        if (!force && signature == renderedLocationSignature) {
            return mapOf("accepted" to false, "reason" to "duplicate")
        }
        renderedLocationSignature = signature

        if (force) motionSmoother.reset()
        val decision = motionSmoother.accept(
            RiderXClientMotionTarget(
                point = point.toClientGeoPoint(),
                sourceTimestampMs = timestamp,
                arrivalElapsedMs = SystemClock.elapsedRealtime(),
                reportedBearing = bearing,
                speedMps = speed,
                accuracyMeters = accuracy,
            ),
        ) ?: return mapOf("accepted" to false, "reason" to "noise-or-backward-sample")

        val targetPoint = decision.path.last()
        val remoteLocation = buildRemoteLocation(
            point = targetPoint,
            bearing = decision.targetBearing,
            speed = speed,
            accuracy = decision.accuracyMeters,
            timestamp = timestamp,
            source = "riderx-driver-realtime-target",
        )
        val keyPath = if (decision.durationMs > 0L) decision.path.drop(1) else emptyList()
        val keyPoints = keyPath.mapIndexed { index, keyPoint ->
            val fraction = (index + 1).toDouble() / keyPath.size.coerceAtLeast(1)
            val keyTimestamp = timestamp - decision.durationMs +
                (decision.durationMs * fraction).toLong()
            val keyBearing = if (index < keyPath.lastIndex) {
                riderXClientBearing(keyPoint, keyPath[index + 1])
            } else {
                decision.targetBearing
            }
            buildRemoteLocation(
                point = keyPoint,
                bearing = keyBearing,
                speed = speed,
                accuracy = decision.accuracyMeters,
                timestamp = keyTimestamp,
                source = "riderx-driver-realtime-route-keypoint",
            )
        }

        navigationLocationProvider.changePosition(
            location = remoteLocation,
            keyPoints = keyPoints,
            latLngTransitionOptions = { duration = decision.durationMs },
            bearingTransitionOptions = { duration = decision.bearingDurationMs },
        )
        return mapOf(
            "accepted" to true,
            "durationMs" to decision.durationMs,
            "bearingDurationMs" to decision.bearingDurationMs,
            "routeKeyPoints" to keyPoints.size,
            "longGap" to decision.longGap,
            "accuracyMeters" to decision.accuracyMeters,
        )
    }

    private fun buildRemoteLocation(
        point: RiderXClientGeoPoint,
        bearing: Double,
        speed: Double,
        accuracy: Double,
        timestamp: Long,
        source: String,
    ): Location = Location.Builder()
        .latitude(point.latitude)
        .longitude(point.longitude)
        .bearing(bearing)
        .speed(speed)
        .horizontalAccuracy(accuracy)
        .timestamp(timestamp)
        .source(source)
        .build()

    private fun renderRoutes(force: Boolean) {
        if (!styleReady || disposed) return
        val signature = buildRouteSignature(arguments)
        if (!force && signature == renderedRouteSignature) return

        val primary = pointsFrom(arguments["routePoints"])
        val showRoute = arguments["showRoute"] as? Boolean ?: false
        val dark = darkTheme
        val routeLayerId = "riderx-client-route-${++routeLayerGeneration}"
        val nextManager = mapView.annotations.createPolylineAnnotationManager(
            AnnotationConfig(
                layerId = routeLayerId,
                belowLayerId = LocationComponentConstants.LOCATION_INDICATOR_LAYER,
            ),
        )

        if (showRoute && primary.size >= 2) {
            nextManager.create(
                PolylineAnnotationOptions()
                    .withPoints(primary)
                    .withLineColor(
                        if (dark) Color.rgb(51, 35, 21)
                        else Color.argb(235, 255, 255, 255),
                    )
                    .withLineWidth(5.9)
                    .withLineOpacity(if (dark) 0.82 else 0.92)
                    .withLineSortKey(1000.0),
            )
            val startColor = if (dark) Color.rgb(242, 112, 22) else Color.rgb(96, 58, 243)
            val endColor = if (dark) Color.rgb(255, 176, 32) else Color.rgb(163, 44, 230)
            val segments = splitRouteForGradient(primary, 18)
            segments.forEachIndexed { index, points ->
                val progress = if (segments.size <= 1) 0.0 else index.toDouble() / (segments.size - 1)
                nextManager.create(
                    PolylineAnnotationOptions()
                        .withPoints(points)
                        .withLineColor(interpolateColor(startColor, endColor, progress))
                        .withLineWidth(3.9)
                        .withLineOpacity(1.0)
                        .withLineSortKey(1001.0 + index / 100.0),
                )
            }
        }

        keepLayerBelowNativePuck(routeLayerId)
        val previous = routeManager
        routeManager = nextManager
        renderedRouteSignature = signature
        previous?.let { old ->
            mapView.post {
                if (!disposed) runCatching { mapView.annotations.removeAnnotationManager(old) }
            }
        }
    }

    private fun renderEndpoints() {
        if (!styleReady || disposed) return
        val route = pointsFrom(arguments["routePoints"])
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
            val originLayerId = "riderx-client-origin-${++originLayerGeneration}"
            mapView.annotations.createCircleAnnotationManager(
                AnnotationConfig(
                    layerId = originLayerId,
                    belowLayerId = LocationComponentConstants.LOCATION_INDICATOR_LAYER,
                ),
            ).also { manager ->
                manager.create(
                    CircleAnnotationOptions()
                        .withPoint(origin)
                        .withCircleColor(accent)
                        .withCircleRadius(7.0)
                        .withCircleStrokeColor(Color.WHITE)
                        .withCircleStrokeWidth(3.0)
                        .withCircleSortKey(2000.0),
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

        val intermediate = pointFrom(arguments["intermediateStop"])
        val previousIntermediate = intermediateManager
        val nextIntermediate = if (intermediate != null) {
            mapView.annotations.createPointAnnotationManager().also { manager ->
                manager.create(
                    PointAnnotationOptions()
                        .withPoint(intermediate)
                        .withIconImage(createIntermediateSquareBitmap(accent))
                        .withIconAnchor(IconAnchor.CENTER)
                        .withIconSize(0.74)
                        .withSymbolSortKey(2001.0),
                )
            }
        } else {
            null
        }
        intermediateManager = nextIntermediate
        previousIntermediate?.let { old ->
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
                        .withSymbolSortKey(2002.0),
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
        if (attempt < 12) {
            mapView.postDelayed(
                { keepLayerBelowNativePuck(layerId, attempt + 1) },
                40L,
            )
        }
    }

    private fun backgroundColor(): Int =
        if (darkTheme) Color.rgb(18, 22, 28) else Color.rgb(239, 243, 248)

    private fun buildRouteSignature(source: Map<*, *>): String {
        val points = pointsFrom(source["routePoints"])
        return buildString {
            append(if (darkTheme) "dark" else "light")
            append('|')
            append(source["showRoute"] as? Boolean ?: false)
            append('|')
            points.forEach { point ->
                append(point.latitude())
                append(',')
                append(point.longitude())
                append(';')
            }
        }
    }

    private fun pointsFrom(value: Any?): List<Point> =
        (value as? List<*>)
            ?.mapNotNull(::pointFrom)
            .orEmpty()

    private fun pointFrom(value: Any?): Point? {
        val map = value as? Map<*, *> ?: return null
        val lat = (map["lat"] as? Number)?.toDouble() ?: return null
        val lng = (map["lng"] as? Number)?.toDouble() ?: return null
        return Point.fromLngLat(lng, lat)
    }

    private fun Point.toClientGeoPoint(): RiderXClientGeoPoint =
        RiderXClientGeoPoint(latitude(), longitude())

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

    private fun createIntermediateSquareBitmap(color: Int): Bitmap {
        val density = activity.resources.displayMetrics.density
        val size = (28 * density).toInt().coerceAtLeast(28)
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            this.color = Color.WHITE
            style = Paint.Style.FILL
        }
        canvas.drawRoundRect(0f, 0f, size.toFloat(), size.toFloat(), size * .18f, size * .18f, stroke)
        val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            this.color = color
            style = Paint.Style.FILL
        }
        val inset = size * .14f
        canvas.drawRoundRect(inset, inset, size - inset, size - inset, size * .11f, size * .11f, fill)
        return bitmap
    }

    private fun createDestinationPinBitmap(color: Int): Bitmap {
        val density = activity.resources.displayMetrics.density
        val width = (34 * density).toInt().coerceAtLeast(34)
        val height = (42 * density).toInt().coerceAtLeast(42)
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = color }
        val path = Path().apply {
            moveTo(width / 2f, height.toFloat())
            cubicTo(width * .42f, height * .78f, width * .12f, height * .60f, width * .12f, height * .35f)
            cubicTo(width * .12f, height * .13f, width * .29f, 2f, width / 2f, 2f)
            cubicTo(width * .71f, 2f, width * .88f, height * .13f, width * .88f, height * .35f)
            cubicTo(width * .88f, height * .60f, width * .58f, height * .78f, width / 2f, height.toFloat())
            close()
        }
        canvas.drawPath(path, paint)
        paint.color = Color.WHITE
        canvas.drawCircle(width / 2f, height * .35f, width * .145f, paint)
        return bitmap
    }
}
