package com.insiders.riderxdriver

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.ColorStateList
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.view.View
import android.view.WindowManager
import androidx.appcompat.app.AppCompatDelegate
import androidx.activity.addCallback
import androidx.activity.result.contract.ActivityResultContracts
import androidx.appcompat.app.AppCompatActivity
import androidx.lifecycle.lifecycleScope
import com.mapbox.android.gestures.MoveGestureDetector
import androidx.core.content.ContextCompat
import androidx.core.view.ViewCompat
import com.insiders.riderxdriver.databinding.ActivityRiderxNavigationBinding
import com.mapbox.api.directions.v5.DirectionsCriteria
import com.mapbox.api.directions.v5.models.Bearing
import com.mapbox.api.directions.v5.models.RouteOptions
import com.mapbox.bindgen.Expected
import com.mapbox.bindgen.Value
import com.mapbox.common.location.Location
import com.mapbox.geojson.Point
import com.mapbox.maps.CameraOptions
import com.mapbox.maps.EdgeInsets
import com.mapbox.maps.ImageHolder
import com.mapbox.maps.MapboxExperimental
import com.mapbox.maps.extension.style.expressions.generated.Expression
import com.mapbox.maps.plugin.LocationPuck2D
import com.mapbox.maps.plugin.PuckBearing
import com.mapbox.maps.plugin.animation.camera
import com.mapbox.maps.plugin.gestures.OnMoveListener
import com.mapbox.maps.plugin.gestures.gestures
import com.mapbox.maps.plugin.locationcomponent.OnIndicatorPositionChangedListener
import com.mapbox.maps.plugin.locationcomponent.location
import com.mapbox.navigation.base.ExperimentalPreviewMapboxNavigationAPI
import com.mapbox.navigation.base.TimeFormat
import com.mapbox.navigation.base.extensions.applyDefaultNavigationOptions
import com.mapbox.navigation.base.extensions.applyLanguageAndVoiceUnitOptions
import com.mapbox.navigation.base.formatter.DistanceFormatterOptions
import com.mapbox.navigation.base.route.NavigationRoute
import com.mapbox.navigation.base.route.NavigationRouterCallback
import com.mapbox.navigation.base.route.RouteAlternativesOptions
import com.mapbox.navigation.base.route.RouterFailure
import com.mapbox.navigation.base.route.RouterOrigin
import com.mapbox.navigation.core.MapboxNavigation
import com.mapbox.navigation.core.directions.session.RoutesObserver
import com.mapbox.navigation.core.formatter.MapboxDistanceFormatter
import com.mapbox.navigation.core.lifecycle.MapboxNavigationApp
import com.mapbox.navigation.core.lifecycle.MapboxNavigationObserver
import com.mapbox.navigation.core.lifecycle.requireMapboxNavigation
import com.mapbox.navigation.core.trip.session.LocationMatcherResult
import com.mapbox.navigation.core.trip.session.LocationObserver
import com.mapbox.navigation.core.trip.session.OffRouteObserver
import com.mapbox.navigation.core.trip.session.RouteProgressObserver
import com.mapbox.navigation.core.trip.session.VoiceInstructionsObserver
import com.mapbox.navigation.tripdata.maneuver.api.MapboxManeuverApi
import com.mapbox.navigation.tripdata.progress.api.MapboxTripProgressApi
import com.mapbox.navigation.tripdata.speedlimit.api.MapboxSpeedInfoApi
import com.mapbox.navigation.tripdata.progress.model.DistanceRemainingFormatter
import com.mapbox.navigation.tripdata.progress.model.EstimatedTimeToArrivalFormatter
import com.mapbox.navigation.tripdata.progress.model.PercentDistanceTraveledFormatter
import com.mapbox.navigation.tripdata.progress.model.TimeRemainingFormatter
import com.mapbox.navigation.tripdata.progress.model.TripProgressUpdateFormatter
import com.mapbox.navigation.ui.base.util.MapboxNavigationConsumer
import com.mapbox.navigation.ui.maps.camera.NavigationCamera
import com.mapbox.navigation.ui.maps.camera.data.MapboxNavigationViewportDataSource
import com.mapbox.navigation.ui.maps.camera.lifecycle.NavigationBasicGesturesHandler
import com.mapbox.navigation.ui.maps.camera.state.NavigationCameraState
import com.mapbox.navigation.ui.maps.camera.transition.NavigationCameraTransitionOptions
import com.mapbox.navigation.ui.maps.location.NavigationLocationProvider
import com.mapbox.navigation.ui.maps.route.line.MapboxRouteLineApiExtensions.setNavigationRoutes
import com.mapbox.navigation.ui.maps.route.line.api.MapboxRouteLineApi
import com.mapbox.navigation.ui.maps.route.line.api.MapboxRouteLineView
import com.mapbox.navigation.ui.maps.route.line.model.MapboxRouteLineApiOptions
import com.mapbox.navigation.ui.maps.route.line.model.MapboxRouteLineViewOptions
import com.mapbox.navigation.ui.maps.route.line.model.RouteLineColorResources
import com.mapbox.navigation.ui.maps.route.line.model.RouteLineScaleExpressions
import com.mapbox.navigation.voice.api.MapboxSpeechApi
import com.mapbox.navigation.voice.api.MapboxVoiceInstructionsPlayer
import com.mapbox.navigation.voice.model.SpeechAnnouncement
import com.mapbox.navigation.voice.model.SpeechError
import com.mapbox.navigation.voice.model.SpeechValue
import com.mapbox.navigation.voice.model.SpeechVolume
import java.net.HttpURLConnection
import java.net.URL
import java.util.Locale
import java.util.concurrent.Executors
import org.json.JSONObject
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

/**
 * Navegação turn-by-turn Android totalmente nativa.
 *
 * O Flutter continua responsável por corrida, Supabase e estados de negócio.
 * Esta Activity fica isolada na camada de mapa/navegação e usa o GPS real,
 * map matching, route progress, reroute e navigation camera do Mapbox SDK.
 */
@OptIn(ExperimentalPreviewMapboxNavigationAPI::class, MapboxExperimental::class)
class RiderXNavigationActivity : AppCompatActivity() {

    companion object {
        const val EXTRA_RIDE_ID = "rideId"
        const val EXTRA_DESTINATION_NAME = "destinationName"
        const val EXTRA_DESTINATION_LAT = "destinationLat"
        const val EXTRA_DESTINATION_LNG = "destinationLng"
        const val EXTRA_ORIGIN_LAT = "originLat"
        const val EXTRA_ORIGIN_LNG = "originLng"
        const val EXTRA_ORIGIN_BEARING = "originBearing"
        const val EXTRA_DARK_THEME = "darkTheme"
        const val EXTRA_HEADING_TO_PICKUP = "headingToPickup"
        const val EXTRA_FREE_DRIVE = "freeDrive"
        const val EXTRA_SUPABASE_URL = "supabaseUrl"
        const val EXTRA_SUPABASE_ANON_KEY = "supabaseAnonKey"
        const val EXTRA_SUPABASE_ACCESS_TOKEN = "supabaseAccessToken"
        const val EXTRA_RESULT_REASON = "navigationResultReason"

        private const val STATUS_HIDE_DELAY_MS = 2200L
        private const val ALTERNATIVE_HINT_HIDE_DELAY_MS = 5000L
    }

    private lateinit var binding: ActivityRiderxNavigationBinding
    private lateinit var viewportDataSource: MapboxNavigationViewportDataSource
    private lateinit var navigationCamera: NavigationCamera
    private lateinit var maneuverApi: MapboxManeuverApi
    private lateinit var distanceFormatterOptions: DistanceFormatterOptions
    private lateinit var tripProgressApi: MapboxTripProgressApi
    private lateinit var routeLineApi: MapboxRouteLineApi
    private lateinit var routeLineView: MapboxRouteLineView
    private lateinit var buildings3DController: RiderXMap3DBuildingsController
    private lateinit var speechApi: MapboxSpeechApi
    private lateinit var voiceInstructionsPlayer: MapboxVoiceInstructionsPlayer

    private val speedInfoApi = MapboxSpeedInfoApi()
    private val navigationLocationProvider = NavigationLocationProvider()

    private val routeLinePositionChangedListener = OnIndicatorPositionChangedListener { point ->
        if (!::routeLineApi.isInitialized || !::routeLineView.isInitialized) return@OnIndicatorPositionChangedListener
        val update = routeLineApi.updateTraveledRouteLine(point)
        binding.mapView.mapboxMap.style?.let { style ->
            routeLineView.renderRouteLineUpdate(style, update)
        }
    }

    private var destination: Point? = null
    private var destinationName: String = "Destino"
    private var rideId: String? = null
    private var initialOrigin: Point? = null
    private var initialBearing: Double? = null
    private var darkTheme = false
    private var freeDrive = false
    private var headingToPickup = false
    private var supabaseUrl: String? = null
    private var supabaseAnonKey: String? = null
    private var supabaseAccessToken: String? = null

    private var routeRequestInFlight = false
    private var firstEnhancedLocationReceived = false
    private var navigationCameraMode = true
    private var is3D = true
    private var voiceMuted = false
    private var lastPrimaryRouteId: String? = null
    private var statusRevision = 0
    private var alternativeHintRevision = 0
    private var forceNextRouteRender = false
    private var lastSharedRouteSignature: String? = null
    private var closedExplicitly = false
    private var originFallbackScheduled = false
    private var tripSessionStarted = false
    private var cameraDetachedByGesture = false

    // A linha é redesenhada somente quando a geometria efetivamente muda.
    // Atualizações de progresso, trânsito ou alternativas com a mesma geometria
    // não recriam as camadas, eliminando o efeito de polyline piscando.
    private var routeRenderRevision = 0L
    private var routeRenderJob: Job? = null
    private var routeRenderDebounceJob: Job? = null
    private var routeRenderInFlight = false
    private var renderedRouteSignature: String? = null
    private var pendingRouteSignature: String? = null
    private var queuedRoutes: List<NavigationRoute>? = null
    private var queuedRouteForce = false
    private var mapStyleReady = false
    private var routesWaitingForStyle: List<NavigationRoute>? = null
    private var routesWaitingForStyleForce = false
    private val routeSyncExecutor = Executors.newSingleThreadExecutor()


    private val locationPermissionLauncher = registerForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions()
    ) { result ->
        val granted = result[Manifest.permission.ACCESS_FINE_LOCATION] == true ||
            result[Manifest.permission.ACCESS_COARSE_LOCATION] == true ||
            hasLocationPermission()
        if (granted) {
            startTripSession()
        } else {
            showStatus(getString(R.string.native_navigation_permission_error), persistent = true)
        }
    }

    private val locationObserver = object : LocationObserver {
        override fun onNewRawLocation(rawLocation: Location) = Unit

        override fun onNewLocationMatcherResult(locationMatcherResult: LocationMatcherResult) {
            val enhancedLocation = locationMatcherResult.enhancedLocation
            navigationLocationProvider.changePosition(
                location = enhancedLocation,
                keyPoints = locationMatcherResult.keyPoints,
            )

            viewportDataSource.onLocationChanged(enhancedLocation)
            viewportDataSource.evaluate()

            val speedInfo = speedInfoApi.updatePostedAndCurrentSpeed(
                locationMatcherResult,
                distanceFormatterOptions,
            )
            if (speedInfo != null) {
                binding.speedLimitView.render(speedInfo)
                binding.speedLimitCard.visibility = View.VISIBLE
            } else {
                binding.speedLimitCard.visibility = View.INVISIBLE
            }

            if (!firstEnhancedLocationReceived) {
                firstEnhancedLocationReceived = true
                applyCameraMode(animate = false)
            }

            if (
                destination != null &&
                mapboxNavigation.getNavigationRoutes().isEmpty() &&
                !routeRequestInFlight
            ) {
                requestRoute(
                    origin = Point.fromLngLat(
                        enhancedLocation.longitude,
                        enhancedLocation.latitude,
                    ),
                    bearing = enhancedLocation.bearing,
                )
            }
        }
    }

    private val offRouteObserver = object : OffRouteObserver {
        override fun onOffRouteStateChanged(offRoute: Boolean) {
            if (offRoute) {
                showStatus("Fora da rota · recalculando…", persistent = true)
            }
        }
    }

    private val routeProgressObserver = RouteProgressObserver { routeProgress ->
        viewportDataSource.onRouteProgressChanged(routeProgress)
        viewportDataSource.evaluate()
        routeLineApi.updateWithRouteProgress(routeProgress) { update ->
            binding.mapView.mapboxMap.style?.let { style ->
                routeLineView.renderRouteLineUpdate(style, update)
            }
        }

        // Não renderizamos MapboxRouteArrow a cada atualização. O puck nativo
        // continua apontando pelo COURSE e a route line fica totalmente estável.

        val maneuvers = maneuverApi.getManeuvers(routeProgress)
        maneuvers.fold(
            { /* O progresso inferior continua disponível em caso de banner inválido. */ },
            {
                binding.maneuverView.visibility = View.VISIBLE
                binding.maneuverView.renderManeuvers(maneuvers)
            }
        )

        binding.tripProgressView.render(
            tripProgressApi.getTripProgress(routeProgress)
        )
    }

    private val routesObserver = RoutesObserver { result ->
        val routes = result.navigationRoutes
        if (routes.isEmpty()) {
            // Durante inicialização, refresh de alternativas e reroute o SDK pode
            // publicar transições vazias. Mantemos a última linha visível até a
            // próxima rota estar pronta; só limpamos ao encerrar explicitamente.
            if (closedExplicitly) clearRouteRendering()
            return@RoutesObserver
        }

        scheduleRouteRender(routes, force = forceNextRouteRender)
        forceNextRouteRender = false
        syncPrimaryRouteToClient(routes.first())

        viewportDataSource.onRouteChanged(routes.first())
        viewportDataSource.evaluate()

        val newPrimaryId = routes.first().id
        if (lastPrimaryRouteId != null && lastPrimaryRouteId != newPrimaryId) {
            showStatus("Rota atualizada pelo Mapbox")
        }
        lastPrimaryRouteId = newPrimaryId
    }

    private val voiceInstructionsObserver = VoiceInstructionsObserver { instruction ->
        speechApi.generate(instruction, speechCallback)
    }

    private val speechCallback =
        MapboxNavigationConsumer<Expected<SpeechError, SpeechValue>> { expected ->
            expected.fold(
                { error ->
                    voiceInstructionsPlayer.play(error.fallback, voicePlayerCallback)
                },
                { value ->
                    voiceInstructionsPlayer.play(value.announcement, voicePlayerCallback)
                }
            )
        }

    private val voicePlayerCallback = MapboxNavigationConsumer<SpeechAnnouncement> { announcement ->
        speechApi.clean(announcement)
    }

    private val mapboxNavigation: MapboxNavigation by requireMapboxNavigation(
        onResumedObserver = object : MapboxNavigationObserver {
            @SuppressLint("MissingPermission")
            override fun onAttached(mapboxNavigation: MapboxNavigation) {
                mapboxNavigation.registerLocationObserver(locationObserver)
                mapboxNavigation.registerRouteProgressObserver(routeProgressObserver)
                mapboxNavigation.registerRoutesObserver(routesObserver)
                mapboxNavigation.registerOffRouteObserver(offRouteObserver)
                mapboxNavigation.registerVoiceInstructionsObserver(voiceInstructionsObserver)
                mapboxNavigation.setRerouteEnabled(true)

                if (hasLocationPermission()) {
                    startTripSession()
                }
            }

            override fun onDetached(mapboxNavigation: MapboxNavigation) {
                mapboxNavigation.unregisterLocationObserver(locationObserver)
                mapboxNavigation.unregisterRouteProgressObserver(routeProgressObserver)
                mapboxNavigation.unregisterRoutesObserver(routesObserver)
                mapboxNavigation.unregisterOffRouteObserver(offRouteObserver)
                mapboxNavigation.unregisterVoiceInstructionsObserver(voiceInstructionsObserver)
            }
        },
        onInitialize = this::initializeNavigation,
    )

    override fun onCreate(savedInstanceState: Bundle?) {
        darkTheme = intent.getBooleanExtra(EXTRA_DARK_THEME, false)
        delegate.localNightMode = if (darkTheme) {
            AppCompatDelegate.MODE_NIGHT_YES
        } else {
            AppCompatDelegate.MODE_NIGHT_NO
        }
        setTheme(
            if (darkTheme) R.style.RiderXNavigationThemeDark
            else R.style.RiderXNavigationThemeLight
        )
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)

        if (!readNavigationArguments()) {
            setResult(Activity.RESULT_CANCELED, Intent().putExtra(EXTRA_RESULT_REASON, "invalid_arguments"))
            finish()
            return
        }

        binding = ActivityRiderxNavigationBinding.inflate(layoutInflater)
        setContentView(binding.root)
        applyNavigationChromeTheme()
        binding.root.post { if (!isFinishing) applyNavigationChromeTheme() }
        configureMapAndNavigationUi()
        configureInteractions()
        requestRuntimePermissions()

        onBackPressedDispatcher.addCallback(this) {
            closeNavigation("system_back")
        }
    }

    private fun readNavigationArguments(): Boolean {
        freeDrive = intent.getBooleanExtra(EXTRA_FREE_DRIVE, false)
        headingToPickup = intent.getBooleanExtra(EXTRA_HEADING_TO_PICKUP, false)
        supabaseUrl = intent.getStringExtra(EXTRA_SUPABASE_URL)?.trimEnd('/')
        supabaseAnonKey = intent.getStringExtra(EXTRA_SUPABASE_ANON_KEY)
        supabaseAccessToken = intent.getStringExtra(EXTRA_SUPABASE_ACCESS_TOKEN)

        if (!freeDrive) {
            if (!intent.hasExtra(EXTRA_DESTINATION_LAT) || !intent.hasExtra(EXTRA_DESTINATION_LNG)) {
                return false
            }
            val destinationLat = intent.getDoubleExtra(EXTRA_DESTINATION_LAT, Double.NaN)
            val destinationLng = intent.getDoubleExtra(EXTRA_DESTINATION_LNG, Double.NaN)
            if (
                !destinationLat.isFinite() ||
                !destinationLng.isFinite() ||
                destinationLat !in -90.0..90.0 ||
                destinationLng !in -180.0..180.0
            ) return false
            destination = Point.fromLngLat(destinationLng, destinationLat)
        }

        destinationName = intent.getStringExtra(EXTRA_DESTINATION_NAME)
            ?.takeIf { it.isNotBlank() }
            ?: if (freeDrive) "Free Drive" else "Destino"
        rideId = intent.getStringExtra(EXTRA_RIDE_ID)

        val originLat = intent.getDoubleExtra(EXTRA_ORIGIN_LAT, Double.NaN)
        val originLng = intent.getDoubleExtra(EXTRA_ORIGIN_LNG, Double.NaN)
        if (
            originLat.isFinite() &&
            originLng.isFinite() &&
            originLat in -90.0..90.0 &&
            originLng in -180.0..180.0
        ) {
            initialOrigin = Point.fromLngLat(originLng, originLat)
        }
        initialBearing = intent.getDoubleExtra(EXTRA_ORIGIN_BEARING, Double.NaN)
            .takeIf { it.isFinite() }
        return true
    }

    /**
     * Aplica a paleta recebida do Flutter diretamente nas superfícies nativas.
     *
     * Os componentes Mapbox são inflados fora da árvore Flutter e alguns aparelhos
     * mantêm o night mode do sistema durante os primeiros frames. Definir as cores
     * aqui evita cards escuros quando o Rider X está explicitamente no tema claro.
     */
    private fun applyNavigationChromeTheme() {
        val surface = Color.parseColor(if (darkTheme) "#F21A1D22" else "#FAFFFFFF")
        val surfaceText = Color.parseColor(if (darkTheme) "#FFFFFF" else "#111827")
        val controlSurface = Color.parseColor(if (darkTheme) "#F2292D34" else "#F5FFFFFF")
        val controlBorder = Color.parseColor(if (darkTheme) "#553B4350" else "#220F172A")
        val statusSurface = Color.parseColor(if (darkTheme) "#F2292D34" else "#FAFFFFFF")
        val statusBorder = Color.parseColor(if (darkTheme) "#553B4350" else "#220F172A")

        window.navigationBarColor = surface
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            window.decorView.systemUiVisibility = if (darkTheme) 0 else {
                View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR or
                    View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR
            }
        }
        binding.tripProgressCard.setCardBackgroundColor(surface)
        binding.speedLimitCard.setCardBackgroundColor(surface)
        binding.speedLimitCard.strokeColor = controlBorder
        binding.tripProgressView.setBackgroundColor(Color.TRANSPARENT)
        binding.freeDriveLabel.setTextColor(surfaceText)
        binding.statusText.setTextColor(surfaceText)
        binding.routeAlternativeHint.setTextColor(surfaceText)
        binding.cameraModeButton.setTextColor(surfaceText)
        binding.dimensionButton.setTextColor(surfaceText)
        binding.soundButton.imageTintList = ColorStateList.valueOf(surfaceText)
        binding.routeOverview.imageTintList = ColorStateList.valueOf(surfaceText)
        binding.recenter.imageTintList = ColorStateList.valueOf(surfaceText)
        binding.closeButton.imageTintList = ColorStateList.valueOf(Color.parseColor("#FF4655"))

        val controlViews = listOf<View>(
            binding.cameraModeButton,
            binding.dimensionButton,
            binding.soundButton,
            binding.routeOverview,
            binding.recenter,
            binding.closeButton,
        )
        controlViews.forEach { view ->
            // Impede o AppCompat/MIUI de reaplicar um backgroundTint escuro
            // sobre os controles quando o Rider X está no tema claro.
            ViewCompat.setBackgroundTintList(view, null)
            view.background = roundedSurface(
                fillColor = controlSurface,
                borderColor = controlBorder,
                radiusDp = 20f,
            )
        }

        binding.speedLimitView.setBackgroundColor(Color.TRANSPARENT)

        binding.statusText.background = roundedSurface(
            fillColor = statusSurface,
            borderColor = statusBorder,
            radiusDp = 999f,
        )
        binding.routeAlternativeHint.background = roundedSurface(
            fillColor = statusSurface,
            borderColor = statusBorder,
            radiusDp = 999f,
        )

        val horizontalPadding = (16f * resources.displayMetrics.density).toInt()
        val verticalPadding = (9f * resources.displayMetrics.density).toInt()
        binding.statusText.setPadding(
            horizontalPadding,
            verticalPadding,
            horizontalPadding,
            verticalPadding,
        )
        binding.routeAlternativeHint.setPadding(
            horizontalPadding,
            verticalPadding,
            horizontalPadding,
            verticalPadding,
        )
    }

    private fun roundedSurface(
        fillColor: Int,
        borderColor: Int,
        radiusDp: Float,
    ): GradientDrawable = GradientDrawable().apply {
        shape = GradientDrawable.RECTANGLE
        setColor(fillColor)
        cornerRadius = radiusDp * resources.displayMetrics.density
        setStroke(resources.displayMetrics.density.coerceAtLeast(1f).toInt(), borderColor)
    }

    private fun configureMapAndNavigationUi() {
        val density = resources.displayMetrics.density
        val landscape = resources.configuration.orientation ==
            Configuration.ORIENTATION_LANDSCAPE
        viewportDataSource = MapboxNavigationViewportDataSource(binding.mapView.mapboxMap).apply {
            followingPadding = if (landscape) {
                EdgeInsets(
                    112.0 * density,
                    74.0 * density,
                    92.0 * density,
                    76.0 * density,
                )
            } else {
                EdgeInsets(
                    154.0 * density,
                    30.0 * density,
                    118.0 * density,
                    30.0 * density,
                )
            }
            overviewPadding = if (landscape) {
                EdgeInsets(
                    118.0 * density,
                    62.0 * density,
                    98.0 * density,
                    70.0 * density,
                )
            } else {
                EdgeInsets(
                    168.0 * density,
                    42.0 * density,
                    132.0 * density,
                    42.0 * density,
                )
            }
        }
        navigationCamera = NavigationCamera(
            binding.mapView.mapboxMap,
            binding.mapView.camera,
            viewportDataSource,
        )
        binding.mapView.camera.addCameraAnimationsLifecycleListener(
            NavigationBasicGesturesHandler(navigationCamera)
        )
        navigationCamera.registerNavigationCameraStateChangeObserver { state ->
            // O SDK ainda pode reportar FOLLOWING durante alguns frames após o
            // gesto. A flag local tem precedência para o botão não desaparecer.
            binding.recenter.visibility = if (cameraDetachedByGesture) {
                View.VISIBLE
            } else {
                when (state) {
                    NavigationCameraState.FOLLOWING,
                    NavigationCameraState.TRANSITION_TO_FOLLOWING -> View.INVISIBLE
                    else -> View.VISIBLE
                }
            }
        }

        distanceFormatterOptions = DistanceFormatterOptions.Builder(this).build()
        maneuverApi = MapboxManeuverApi(MapboxDistanceFormatter(distanceFormatterOptions))
        tripProgressApi = MapboxTripProgressApi(
            TripProgressUpdateFormatter.Builder(this)
                .distanceRemainingFormatter(DistanceRemainingFormatter(distanceFormatterOptions))
                .timeRemainingFormatter(TimeRemainingFormatter(this))
                .percentRouteTraveledFormatter(PercentDistanceTraveledFormatter())
                .estimatedTimeToArrivalFormatter(
                    EstimatedTimeToArrivalFormatter(this, TimeFormat.NONE_SPECIFIED)
                )
                .build()
        )

        val voiceLanguage = Locale("pt", "BR").toLanguageTag()
        speechApi = MapboxSpeechApi(this, voiceLanguage)
        voiceInstructionsPlayer = MapboxVoiceInstructionsPlayer(this, voiceLanguage)
        buildings3DController = RiderXMap3DBuildingsController(darkTheme)

        routeLineApi = MapboxRouteLineApi(
            MapboxRouteLineApiOptions.Builder()
                .vanishingRouteLineEnabled(true)
                .isRouteCalloutsEnabled(false)
                .build()
        )
        // Hotfix 10.40.5: mantém o motor nativo do Navigation SDK, porém
        // aproxima a espessura da rota da UI Flutter antiga. Os valores
        // anteriores (32 px de linha e 42 px de casing no zoom 18) cobriam a
        // rua inteira e escondiam cruzamentos, prédios e alternativas.
        val routeScaleExpressions = RouteLineScaleExpressions.Builder()
            .routeCasingLineScaleExpression(
                Expression.fromRaw(
                    "[\"interpolate\",[\"linear\"],[\"zoom\"],10,6.5,14,9.0,18,13.0,22,16.0]"
                )
            )
            .routeLineScaleExpression(
                Expression.fromRaw(
                    "[\"interpolate\",[\"linear\"],[\"zoom\"],10,4.2,14,6.0,18,9.0,22,11.5]"
                )
            )
            .routeTrafficLineScaleExpression(
                Expression.fromRaw(
                    "[\"interpolate\",[\"linear\"],[\"zoom\"],10,4.2,14,6.0,18,9.0,22,11.5]"
                )
            )
            .alternativeRouteCasingLineScaleExpression(
                Expression.fromRaw(
                    "[\"interpolate\",[\"linear\"],[\"zoom\"],10,4.2,14,5.5,18,7.5,22,9.0]"
                )
            )
            .alternativeRouteLineScaleExpression(
                Expression.fromRaw(
                    "[\"interpolate\",[\"linear\"],[\"zoom\"],10,2.4,14,3.4,18,5.0,22,6.5]"
                )
            )
            .alternativeRouteTrafficLineScaleExpression(
                Expression.fromRaw(
                    "[\"interpolate\",[\"linear\"],[\"zoom\"],10,2.4,14,3.4,18,5.0,22,6.5]"
                )
            )
            .build()
        val alternativeRouteColor = if (darkTheme) {
            Color.parseColor("#E2E8F0")
        } else {
            Color.parseColor("#3F4A58")
        }
        val alternativeRouteCasingColor = if (darkTheme) {
            Color.parseColor("#E6111827")
        } else {
            Color.parseColor("#F2FFFFFF")
        }
        val routeLineColors = RouteLineColorResources.Builder()
            .routeDefaultColor(Color.parseColor("#2679FF"))
            .routeCasingColor(Color.parseColor("#CC111827"))
            .alternativeRouteDefaultColor(alternativeRouteColor)
            .alternativeRouteCasingColor(alternativeRouteCasingColor)
            .build()
        routeLineView = MapboxRouteLineView(
            MapboxRouteLineViewOptions.Builder(this)
                .routeLineBelowLayerId("road-label")
                .routeLineColorResources(routeLineColors)
                .scaleExpressions(routeScaleExpressions)
                .lineDepthOcclusionFactor(0.0)
                .displaySoftGradientForTraffic(false)
                .build()
        )
        binding.mapView.location.apply {
            setLocationProvider(navigationLocationProvider)
            addOnIndicatorPositionChangedListener(routeLinePositionChangedListener)
            locationPuck = LocationPuck2D(
                bearingImage = ImageHolder.from(
                    com.mapbox.navigation.ui.components.R.drawable.mapbox_navigation_puck_icon
                ),
                // Mantém a seta oficial e fluida do SDK nativo, mas no mesmo
                // porte visual da navegação antiga. A escala anterior chegava
                // a 8.7x e ocupava grande parte da rua no zoom padrão.
                scaleExpression =
                    "[\"interpolate\",[\"linear\"],[\"zoom\"]," +
                        "10,0.95,14,1.08,18,1.24,22,1.38]",
            )
            // COURSE usa o rumo real do deslocamento/map matching. O padrão
            // baseado no heading do aparelho pode apontar 180° ao contrário
            // quando o celular está girado dentro do veículo.
            puckBearing = PuckBearing.COURSE
            puckBearingEnabled = true
            enabled = true
        }

        mapStyleReady = false
        binding.mapView.mapboxMap.loadStyle(
            RiderXMapStyles.forTheme(darkTheme)
        ) { style ->
            buildings3DController.bind(style, enabled = is3D)
            routeLineView.initializeLayers(style)
            // O SDK cria uma camada adicional para congestionamento sobre a rota.
            // O RiderX usa apenas a polyline principal azul, sem segmentos verdes,
            // amarelos ou vermelhos misturados na rua.
            routeLineView.hideTraffic(style)
            style.styleLayers
                .map { it.id }
                .filter { layerId ->
                    layerId.contains("traffic", ignoreCase = true) ||
                        layerId.contains("congestion", ignoreCase = true) ||
                        layerId.contains("road-speed", ignoreCase = true)
                }
                .forEach { layerId ->
                    style.setStyleLayerProperty(layerId, "visibility", Value("none"))
                }
            mapStyleReady = true

            // Mostra a câmera correta desde o primeiro frame útil. Antes, o
            // zoom/pitch da corrida só aparecia depois do primeiro GPS casado.
            if (!firstEnhancedLocationReceived) {
                initialOrigin?.let { origin ->
                    binding.mapView.mapboxMap.setCamera(
                        CameraOptions.Builder()
                            .center(origin)
                            .zoom(if (navigationCameraMode) activeFollowingZoom() else 17.20)
                            .pitch(
                                if (is3D) {
                                    if (navigationCameraMode) 60.0 else 38.0
                                } else {
                                    0.0
                                }
                            )
                            .bearing(
                                if (navigationCameraMode) {
                                    initialBearing?.takeIf { it.isFinite() } ?: 0.0
                                } else {
                                    0.0
                                }
                            )
                            .build()
                    )
                }
            }

            // O RoutesObserver pode disparar antes de initializeLayers. A rota
            // mais recente fica em fila e só é desenhada após o estilo existir.
            val currentRoutes = mapboxNavigation.getNavigationRoutes()
            val deferredRoutes = routesWaitingForStyle ?: currentRoutes
            val deferredForce = routesWaitingForStyleForce || currentRoutes.isNotEmpty()
            routesWaitingForStyle = null
            routesWaitingForStyleForce = false
            if (deferredRoutes.isNotEmpty()) {
                renderNavigationRoutes(deferredRoutes, force = deferredForce)
            }
            binding.root.post { if (!isFinishing) applyNavigationChromeTheme() }
        }

        updateSoundButtonIcon()
        updateModeLabels()
        if (freeDrive) {
            binding.maneuverView.visibility = View.GONE
            binding.tripProgressView.visibility = View.GONE
            binding.freeDriveLabel.visibility = View.VISIBLE
            binding.routeAlternativeHint.visibility = View.GONE
            showStatus(getString(R.string.native_navigation_free_drive), persistent = false)
        } else {
            binding.freeDriveLabel.visibility = View.GONE
            showStatus(getString(R.string.native_navigation_loading), persistent = true)
        }
    }

    private fun configureInteractions() {
        binding.cameraModeButton.setOnClickListener {
            navigationCameraMode = !navigationCameraMode
            applyCameraMode()
        }
        binding.dimensionButton.setOnClickListener {
            is3D = !is3D
            buildings3DController.setEnabled(is3D)
            applyCameraMode()
        }
        binding.recenter.setOnClickListener {
            cameraDetachedByGesture = false
            binding.recenter.visibility = View.INVISIBLE
            applyCameraMode()
        }
        binding.routeOverview.setOnClickListener {
            cameraDetachedByGesture = true
            navigationCamera.requestNavigationCameraToOverview()
            binding.recenter.visibility = View.VISIBLE
        }
        binding.soundButton.setOnClickListener {
            voiceMuted = !voiceMuted
            voiceInstructionsPlayer.volume(SpeechVolume(if (voiceMuted) 0f else 1f))
            updateSoundButtonIcon()
        }
        binding.closeButton.setOnClickListener {
            closeNavigation("user_closed")
        }

        binding.mapView.gestures.addOnMoveListener(
            object : OnMoveListener {
                override fun onMoveBegin(detector: MoveGestureDetector) {
                    cameraDetachedByGesture = true
                    // Cancela imediatamente o tracking/transição em curso. Sem
                    // isso, a câmera podia puxar o mapa de volta após o gesto.
                    navigationCamera.requestNavigationCameraToIdle()
                    binding.recenter.visibility = View.VISIBLE
                }

                override fun onMove(detector: MoveGestureDetector): Boolean = false

                override fun onMoveEnd(detector: MoveGestureDetector) = Unit
            }
        )

        // Além das etiquetas de ETA, permite tocar diretamente na linha de
        // uma rota alternativa para torná-la principal.
        val routeTouchPadding = 24f * resources.displayMetrics.density
        binding.mapView.gestures.addOnMapClickListener { point ->
            if (mapboxNavigation.getNavigationRoutes().size > 1) {
                showAlternativeHint()
                routeLineApi.findClosestRoute(
                    point,
                    binding.mapView.mapboxMap,
                    routeTouchPadding,
                    MapboxNavigationConsumer { result ->
                        result.fold(
                            { /* Mantém apenas a dica temporária. */ },
                            { closest -> selectAlternativeRoute(closest.navigationRoute) },
                        )
                    },
                )
            }
            true
        }
    }

    private fun updateSoundButtonIcon() {
        binding.soundButton.setImageResource(
            if (voiceMuted) R.drawable.ic_riderx_volume_off
            else R.drawable.ic_riderx_volume_on
        )
    }

    private fun activeFollowingZoom(): Double =
        if (resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE) {
            19.65
        } else {
            19.45
        }

    private fun applyCameraMode(animate: Boolean = true) {
        if (navigationCameraMode) {
            viewportDataSource.followingBearingPropertyOverride(null)
            viewportDataSource.followingZoomPropertyOverride(activeFollowingZoom())
        } else {
            viewportDataSource.followingBearingPropertyOverride(0.0)
            viewportDataSource.followingZoomPropertyOverride(17.20)
        }
        viewportDataSource.followingPitchPropertyOverride(
            if (is3D) {
                if (navigationCameraMode) 60.0 else 38.0
            } else {
                0.0
            }
        )
        viewportDataSource.overviewPitchPropertyOverride(if (is3D) 28.0 else 0.0)
        viewportDataSource.overviewBearingPropertyOverride(0.0)
        viewportDataSource.evaluate()
        if (!cameraDetachedByGesture) {
            navigationCamera.requestNavigationCameraToFollowing(
                stateTransitionOptions = NavigationCameraTransitionOptions.Builder()
                    .maxDuration(if (animate) 320L else 0L)
                    .build()
            )
        } else {
            binding.recenter.visibility = View.VISIBLE
        }
        updateModeLabels()
    }

    private fun updateModeLabels() {
        binding.cameraModeButton.text = getString(
            if (navigationCameraMode) R.string.native_navigation_follow
            else R.string.native_navigation_top
        )
        binding.dimensionButton.text = getString(
            if (is3D) R.string.native_navigation_3d
            else R.string.native_navigation_2d
        )
    }

    private fun routeGeometrySignature(routes: List<NavigationRoute>): String {
        val primaryGeometry = routes.firstOrNull()?.directionsRoute?.geometry().orEmpty()
        return "${primaryGeometry.hashCode()}:${primaryGeometry.length}"
    }

    private fun scheduleRouteRender(
        routes: List<NavigationRoute>,
        force: Boolean = false,
    ) {
        if (routes.isEmpty()) return
        if (!mapStyleReady || binding.mapView.mapboxMap.style == null) {
            routesWaitingForStyle = routes.toList()
            routesWaitingForStyleForce = routesWaitingForStyleForce || force
            return
        }
        val signature = routeGeometrySignature(routes)
        if (!force && (signature == renderedRouteSignature || signature == pendingRouteSignature)) {
            return
        }

        // Colapsa bursts do RoutesObserver (refresh, alternativas e reroute).
        // A linha anterior permanece desenhada durante a espera.
        routeRenderDebounceJob?.cancel()
        if (renderedRouteSignature == null || force) {
            renderNavigationRoutes(routes, force)
            return
        }
        routeRenderDebounceJob = lifecycleScope.launch {
            kotlinx.coroutines.delay(420L)
            if (!isFinishing) renderNavigationRoutes(routes, force)
        }
    }

    private fun renderNavigationRoutes(
        routes: List<NavigationRoute>,
        force: Boolean = false,
    ) {
        if (routes.isEmpty() || !::routeLineApi.isInitialized) return
        if (!mapStyleReady || binding.mapView.mapboxMap.style == null) {
            routesWaitingForStyle = routes.toList()
            routesWaitingForStyleForce = routesWaitingForStyleForce || force
            return
        }

        val signature = routeGeometrySignature(routes)
        if (!force && (signature == renderedRouteSignature || signature == pendingRouteSignature)) {
            return
        }

        // Nunca cancela um setNavigationRoutes em andamento. Cancelar a operação
        // no meio pode deixar a API interna entre dois estados e produzir um
        // frame sem linha. Enquanto uma renderização termina, guardamos somente
        // a atualização mais recente e a aplicamos em seguida.
        if (routeRenderInFlight) {
            queuedRoutes = routes.toList()
            queuedRouteForce = queuedRouteForce || force
            return
        }

        routeRenderInFlight = true
        val revision = ++routeRenderRevision
        pendingRouteSignature = signature
        val metadata = mapboxNavigation.getAlternativeMetadataFor(routes)
        routeRenderJob = lifecycleScope.launch {
            try {
                val drawData = routeLineApi.setNavigationRoutes(
                    newRoutes = routes,
                    alternativeRoutesMetadata = metadata,
                )

                if (revision != routeRenderRevision || isFinishing) return@launch

                binding.mapView.mapboxMap.style?.let { style ->
                    // A fonte e as camadas existentes são atualizadas em uma única
                    // operação; a linha anterior não é limpa antes do novo desenho.
                    routeLineView.renderRouteDrawData(style, drawData)
                    routeLineView.hideTraffic(style)
                    renderedRouteSignature = signature
                }
            } finally {
                if (pendingRouteSignature == signature) pendingRouteSignature = null
                routeRenderInFlight = false
                routeRenderJob = null

                val nextRoutes = queuedRoutes
                val nextForce = queuedRouteForce
                queuedRoutes = null
                queuedRouteForce = false
                if (nextRoutes != null && !isFinishing) {
                    binding.root.post {
                        if (!isFinishing) {
                            renderNavigationRoutes(nextRoutes, force = nextForce)
                        }
                    }
                }
            }
        }
    }

    private fun selectAlternativeRoute(clickedRoute: NavigationRoute) {
        if (clickedRoute == routeLineApi.getPrimaryNavigationRoute()) return
        val reordered = mapboxNavigation.getNavigationRoutes()
            .filterNot { it.id == clickedRoute.id }
            .toMutableList()
            .apply { add(0, clickedRoute) }
        forceNextRouteRender = true
        mapboxNavigation.setNavigationRoutes(reordered)
        showStatus("Rota alternativa selecionada")
    }

    private fun showAlternativeHint() {
        val revision = ++alternativeHintRevision
        binding.routeAlternativeHint.visibility = View.VISIBLE
        binding.routeAlternativeHint.postDelayed({
            if (revision == alternativeHintRevision && !isFinishing) {
                binding.routeAlternativeHint.visibility = View.GONE
            }
        }, ALTERNATIVE_HINT_HIDE_DELAY_MS)
    }

    private fun syncPrimaryRouteToClient(route: NavigationRoute) {
        val currentRideId = rideId?.takeIf { it.isNotBlank() } ?: return
        val geometry = route.directionsRoute.geometry()?.takeIf { it.isNotBlank() } ?: return
        val urlBase = supabaseUrl?.takeIf { it.startsWith("http") } ?: return
        val anonKey = supabaseAnonKey?.takeIf { it.isNotBlank() } ?: return
        val accessToken = supabaseAccessToken?.takeIf { it.isNotBlank() } ?: return
        val signature = "${route.id}:${geometry.hashCode()}:${headingToPickup}"
        if (signature == lastSharedRouteSignature) return
        lastSharedRouteSignature = signature

        val payload = JSONObject().apply {
            put("p_ride_id", currentRideId)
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
                    val responseCode = connection.responseCode
                    if (responseCode !in 200..299) {
                        connection.errorStream?.close()
                    } else {
                        connection.inputStream?.close()
                    }
                } finally {
                    connection.disconnect()
                }
            }.onFailure {
                // A navegação continua normalmente; o cliente mantém a última rota válida.
                if (lastSharedRouteSignature == signature) {
                    lastSharedRouteSignature = null
                }
            }
        }
    }

    private fun requestRoute(origin: Point, bearing: Double?) {
        val target = destination ?: return
        if (routeRequestInFlight) return
        routeRequestInFlight = true
        showStatus(getString(R.string.native_navigation_route_loading), persistent = true)

        val routeOptions = RouteOptions.builder()
            .applyDefaultNavigationOptions()
            .applyLanguageAndVoiceUnitOptions(this)
            .coordinatesList(listOf(origin, target))
            .geometries(DirectionsCriteria.GEOMETRY_POLYLINE6)
            .alternatives(true)
            .layersList(listOf(mapboxNavigation.getZLevel(), null))
            .apply {
                bearing?.takeIf { it.isFinite() }?.let { angle ->
                    val normalizedBearing = ((angle % 360.0) + 360.0) % 360.0
                    bearingsList(
                        listOf(
                            Bearing.builder()
                                .angle(normalizedBearing)
                                .degrees(45.0)
                                .build(),
                            null,
                        )
                    )
                }
            }
            .build()

        mapboxNavigation.requestRoutes(
            routeOptions,
            object : NavigationRouterCallback {
                override fun onRoutesReady(
                    routes: List<NavigationRoute>,
                    @RouterOrigin routerOrigin: String,
                ) {
                    routeRequestInFlight = false
                    if (routes.isEmpty()) {
                        showStatus(getString(R.string.native_navigation_route_error), persistent = true)
                        return
                    }
                    mapboxNavigation.setNavigationRoutes(routes)
                    showStatus("Navegando para $destinationName")
                    applyCameraMode(animate = false)
                }

                override fun onFailure(
                    reasons: List<RouterFailure>,
                    routeOptions: RouteOptions,
                ) {
                    routeRequestInFlight = false
                    showStatus(getString(R.string.native_navigation_route_error), persistent = true)
                }

                override fun onCanceled(
                    routeOptions: RouteOptions,
                    @RouterOrigin routerOrigin: String,
                ) {
                    routeRequestInFlight = false
                }
            }
        )
    }

    private fun clearRouteRendering() {
        ++routeRenderRevision
        routeRenderDebounceJob?.cancel()
        routeRenderDebounceJob = null
        routeRenderJob?.cancel()
        routeRenderJob = null
        routeRenderInFlight = false
        queuedRoutes = null
        queuedRouteForce = false
        routesWaitingForStyle = null
        routesWaitingForStyleForce = false
        renderedRouteSignature = null
        pendingRouteSignature = null
        binding.mapView.mapboxMap.style?.let { style ->
            routeLineApi.clearRouteLine { clearValue ->
                routeLineView.renderClearRouteLineValue(style, clearValue)
            }
        }
        viewportDataSource.clearRouteData()
        viewportDataSource.evaluate()
        binding.routeAlternativeHint.visibility = View.GONE
        binding.maneuverView.visibility = View.INVISIBLE
        binding.speedLimitCard.visibility = View.INVISIBLE
    }

    private fun initializeNavigation() {
        // O Navigation SDK mantém uma única instância por processo. Isso evita
        // uma segunda inicialização ao voltar do Free Drive para uma corrida.
        if (!MapboxNavigationApp.isSetup()) {
            MapboxNavigationApp.setup(RiderXNavigationOptions.build(this))
        }
    }

    private fun requestRuntimePermissions() {
        if (hasLocationPermission()) {
            startTripSession()
            return
        }

        val permissions = mutableListOf(
            Manifest.permission.ACCESS_FINE_LOCATION,
            Manifest.permission.ACCESS_COARSE_LOCATION,
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            permissions += Manifest.permission.POST_NOTIFICATIONS
        }
        locationPermissionLauncher.launch(permissions.toTypedArray())
    }

    private fun hasLocationPermission(): Boolean =
        ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.ACCESS_FINE_LOCATION,
        ) == PackageManager.PERMISSION_GRANTED ||
            ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.ACCESS_COARSE_LOCATION,
            ) == PackageManager.PERMISSION_GRANTED

    @SuppressLint("MissingPermission")
    private fun startTripSession() {
        if (!hasLocationPermission() || tripSessionStarted) return
        val started = runCatching {
            mapboxNavigation.startTripSession()
            true
        }.getOrElse {
            showStatus(getString(R.string.native_navigation_start_error), persistent = true)
            false
        }
        if (!started) return
        tripSessionStarted = true

        // O Flutter já entrega a última localização válida ao abrir a Activity.
        // Pedimos a rota imediatamente para ela aparecer enquanto o SDK obtém
        // a primeira localização aprimorada/map-matched. O puck continua sendo
        // atualizado somente pelo GPS nativo.
        if (
            destination != null &&
            mapboxNavigation.getNavigationRoutes().isEmpty() &&
            !routeRequestInFlight
        ) {
            initialOrigin?.let { requestRoute(it, initialBearing) }
        }
        scheduleOriginFallback()
    }

    /**
     * Prioriza a primeira posição aprimorada/map-matched do SDK nativo.
     * A posição enviada pelo Flutter só é usada como fallback após alguns
     * segundos, evitando começar a navegação com um ponto antigo e dar salto.
     */
    private fun scheduleOriginFallback() {
        if (originFallbackScheduled) return
        originFallbackScheduled = true
        binding.root.postDelayed({
            if (
                !isFinishing &&
                destination != null &&
                !firstEnhancedLocationReceived &&
                mapboxNavigation.getNavigationRoutes().isEmpty() &&
                !routeRequestInFlight
            ) {
                initialOrigin?.let { requestRoute(it, initialBearing) }
            }
        }, 2_000L)
    }

    private fun showStatus(message: String, persistent: Boolean = false) {
        val revision = ++statusRevision
        binding.statusText.text = message
        binding.statusText.visibility = View.VISIBLE
        if (!persistent) {
            binding.statusText.postDelayed({
                if (revision == statusRevision && !isFinishing) {
                    binding.statusText.visibility = View.GONE
                }
            }, STATUS_HIDE_DELAY_MS)
        }
    }

    private fun closeNavigation(reason: String) {
        if (closedExplicitly) return
        closedExplicitly = true
        runCatching {
            mapboxNavigation.setNavigationRoutes(emptyList())
            mapboxNavigation.stopTripSession()
            tripSessionStarted = false
        }
        setResult(
            Activity.RESULT_OK,
            Intent()
                .putExtra(EXTRA_RESULT_REASON, reason)
                .putExtra(EXTRA_RIDE_ID, rideId)
        )
        finish()
    }

    override fun onPostResume() {
        super.onPostResume()
        if (::binding.isInitialized) {
            binding.root.post { if (!isFinishing) applyNavigationChromeTheme() }
        }
    }

    override fun onDestroy() {
        routeRenderDebounceJob?.cancel()
        routeRenderDebounceJob = null
        routeRenderJob?.cancel()
        routeRenderJob = null
        routeRenderInFlight = false
        queuedRoutes = null
        routesWaitingForStyle = null
        routesWaitingForStyleForce = false
        mapStyleReady = false
        if (::binding.isInitialized) {
            binding.mapView.location.removeOnIndicatorPositionChangedListener(
                routeLinePositionChangedListener
            )
        }
        if (::maneuverApi.isInitialized) maneuverApi.cancel()
        if (::routeLineApi.isInitialized) routeLineApi.cancel()
        if (::routeLineView.isInitialized) routeLineView.cancel()
        if (::speechApi.isInitialized) speechApi.cancel()
        if (::voiceInstructionsPlayer.isInitialized) voiceInstructionsPlayer.shutdown()
        if (::buildings3DController.isInitialized) buildings3DController.detach()
        routeSyncExecutor.shutdownNow()
        if (isFinishing && !closedExplicitly) {
            runCatching { mapboxNavigation.stopTripSession() }
            tripSessionStarted = false
        }
        super.onDestroy()
    }
}
