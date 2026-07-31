package com.insiders.riderxdriver

import android.content.Context
import android.graphics.Color
import com.mapbox.geojson.Point
import com.mapbox.maps.LayerPosition
import com.mapbox.maps.MapView
import com.mapbox.maps.Style
import com.mapbox.maps.plugin.locationcomponent.LocationComponentConstants
import com.mapbox.maps.plugin.locationcomponent.OnIndicatorPositionChangedListener
import com.mapbox.maps.plugin.locationcomponent.location
import com.mapbox.navigation.base.ExperimentalPreviewMapboxNavigationAPI
import com.mapbox.navigation.base.route.NavigationRoute
import com.mapbox.navigation.core.MapboxNavigation
import com.mapbox.navigation.base.trip.model.RouteProgress
import com.mapbox.navigation.ui.maps.route.line.api.MapboxRouteLineApi
import com.mapbox.navigation.ui.maps.route.line.api.MapboxRouteLineView
import com.mapbox.navigation.ui.maps.route.line.model.MapboxRouteLineApiOptions
import com.mapbox.navigation.ui.maps.route.line.model.MapboxRouteLineViewOptions
import com.mapbox.navigation.ui.maps.route.line.model.RouteLineColorResources
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/**
 * Renderer oficial da rota navegável do RiderX.
 *
 * A classe não conhece Flutter, Supabase, corrida ou telemetria. Ela apenas
 * mantém MapboxNavigation, MapboxRouteLineApi e MapboxRouteLineView em sincronia.
 * Assim, o caminho crítico de localização/progresso permanece inteiramente
 * nativo e compatível com o fluxo recomendado pelo Navigation SDK 3.27.0.
 */
@OptIn(ExperimentalPreviewMapboxNavigationAPI::class)
internal class RiderXOfficialRouteRenderer(
    context: Context,
    private val mapView: MapView,
    private val navigation: MapboxNavigation,
    private val onAlternativeSelected: (String) -> Unit,
    private val onRouteLineUpdateMeasured: (Long) -> Unit = {},
) {
    private val mainScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val routeClickPadding = 30f * context.resources.displayMetrics.density
    private val routeLineApi = MapboxRouteLineApi(
        MapboxRouteLineApiOptions.Builder()
            .vanishingRouteLineEnabled(true)
            .isRouteCalloutsEnabled(false)
            .build()
    )

    private var routeLineView: MapboxRouteLineView? = null
    private var boundStyle: Style? = null
    private var attached = false
    private var disposed = false
    private var renderRevision = 0
    private var renderedSignature: String? = null

    private val positionChangedListener = OnIndicatorPositionChangedListener { point ->
        if (disposed) return@OnIndicatorPositionChangedListener
        val startedNanos = System.nanoTime()
        val update = routeLineApi.updateTraveledRouteLine(point)
        val style = boundStyle ?: return@OnIndicatorPositionChangedListener
        routeLineView?.renderRouteLineUpdate(style, update)
        onRouteLineUpdateMeasured(System.nanoTime() - startedNanos)
    }

    fun attach() {
        if (attached || disposed) return
        attached = true
        mapView.location.addOnIndicatorPositionChangedListener(positionChangedListener)
    }

    fun bindStyle(style: Style, darkTheme: Boolean) {
        if (disposed) return
        boundStyle = style
        routeLineView?.cancel()
        routeLineView = MapboxRouteLineView(
            MapboxRouteLineViewOptions.Builder(mapView.context)
                .routeLineBelowLayerId(LocationComponentConstants.LOCATION_INDICATOR_LAYER)
                .routeLineColorResources(routeColors(darkTheme))
                .lineDepthOcclusionFactor(0.0)
                .displaySoftGradientForTraffic(false)
                .build()
        ).also { view ->
            view.initializeLayers(style)
            view.hideTraffic(style)
            keepRouteLayersBelowPuck(style)
        }
        renderedSignature = null
    }

    fun renderRoutes(routes: List<NavigationRoute>, force: Boolean = false) {
        if (disposed) return
        val style = boundStyle ?: return
        val view = routeLineView ?: return
        if (routes.isEmpty()) {
            clear()
            return
        }

        val signature = routeSignature(routes)
        if (!force && signature == renderedSignature) return
        val revision = ++renderRevision
        val startedNanos = System.nanoTime()
        val alternativesMetadata = navigation.getAlternativeMetadataFor(routes)
        routeLineApi.setNavigationRoutes(routes, alternativesMetadata) { drawData ->
            if (disposed || revision != renderRevision || boundStyle !== style) return@setNavigationRoutes
            view.renderRouteDrawData(style, drawData)
            view.hideTraffic(style)
            keepRouteLayersBelowPuck(style)
            renderedSignature = signature
            onRouteLineUpdateMeasured(System.nanoTime() - startedNanos)
        }
    }

    fun updateWithRouteProgress(routeProgress: RouteProgress) {
        if (disposed) return
        val style = boundStyle ?: return
        val view = routeLineView ?: return
        val startedNanos = System.nanoTime()
        routeLineApi.updateWithRouteProgress(routeProgress) { update ->
            if (!disposed && boundStyle === style) {
                view.renderRouteLineUpdate(style, update)
                onRouteLineUpdateMeasured(System.nanoTime() - startedNanos)
            }
        }
    }

    fun selectClosestRoute(point: Point) {
        if (disposed || navigation.getNavigationRoutes().size < 2) return
        mainScope.launch {
            routeLineApi.findClosestRoute(
                point,
                mapView.mapboxMap,
                routeClickPadding,
            ) { result ->
                if (disposed) return@findClosestRoute
                val selected = result.value?.navigationRoute ?: return@findClosestRoute
                val primary = routeLineApi.getPrimaryNavigationRoute()
                if (selected == primary) return@findClosestRoute

                val reordered = routeLineApi.getNavigationRoutes()
                    .filterNot { it == selected }
                    .toMutableList()
                    .apply { add(0, selected) }
                navigation.setNavigationRoutes(reordered)
                onAlternativeSelected(selected.id)
            }
        }
    }

    fun clear() {
        if (disposed) return
        val style = boundStyle ?: return
        val view = routeLineView ?: return
        ++renderRevision
        renderedSignature = null
        routeLineApi.clearRouteLine { clearValue ->
            if (!disposed && boundStyle === style) {
                view.renderClearRouteLineValue(style, clearValue)
            }
        }
    }

    fun cancel() {
        if (disposed) return
        disposed = true
        ++renderRevision
        if (attached) {
            mapView.location.removeOnIndicatorPositionChangedListener(positionChangedListener)
            attached = false
        }
        mainScope.cancel()
        routeLineApi.cancel()
        routeLineView?.cancel()
        routeLineView = null
        boundStyle = null
    }

    private fun keepRouteLayersBelowPuck(style: Style, attempt: Int = 0) {
        if (disposed || boundStyle !== style) return
        val puckLayerId = LocationComponentConstants.LOCATION_INDICATOR_LAYER
        val routeLayerIds = style.styleLayers
            .map { it.id }
            .filter { id ->
                val normalized = id.lowercase()
                normalized.contains("mapbox-navigation-route") ||
                    normalized.contains("navigation-route-line")
            }

        if (style.styleLayerExists(puckLayerId) && routeLayerIds.isNotEmpty()) {
            routeLayerIds.forEach { layerId ->
                runCatching {
                    mapView.mapboxMap.moveStyleLayer(
                        layerId,
                        LayerPosition(null, puckLayerId, null),
                    )
                }
            }
            return
        }

        // O Location Component e as camadas oficiais da RouteLine podem surgir
        // alguns frames depois do callback de estilo. Reforça a ordem sem
        // recriar a rota ou interromper o progresso da navegação.
        if (attempt < 15) {
            mapView.postDelayed(
                { keepRouteLayersBelowPuck(style, attempt + 1) },
                40L,
            )
        }
    }

    private fun routeSignature(routes: List<NavigationRoute>): String = routes.joinToString("|") { route ->
        val geometry = route.directionsRoute.geometry().orEmpty()
        "${route.id}:${geometry.length}:${geometry.hashCode()}"
    }

    private fun routeColors(darkTheme: Boolean): RouteLineColorResources {
        val primary = if (darkTheme) Color.rgb(242, 112, 22) else Color.rgb(96, 58, 243)
        val casing = if (darkTheme) Color.rgb(51, 35, 21) else Color.argb(235, 255, 255, 255)
        val alternative = if (darkTheme) Color.rgb(210, 216, 224) else Color.rgb(80, 88, 102)
        val alternativeCasing = if (darkTheme) Color.rgb(27, 31, 38) else Color.WHITE
        return RouteLineColorResources.Builder()
            .routeDefaultColor(primary)
            .routeCasingColor(casing)
            .alternativeRouteDefaultColor(alternative)
            .alternativeRouteCasingColor(alternativeCasing)
            .build()
    }
}
