package com.insiders.riderxdriver

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.res.ColorStateList
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.Log
import android.view.View
import android.view.WindowManager
import androidx.appcompat.app.AlertDialog
import androidx.appcompat.app.AppCompatDelegate
import androidx.activity.addCallback
import androidx.activity.result.contract.ActivityResultContracts
import androidx.appcompat.app.AppCompatActivity
import androidx.core.content.ContextCompat
import androidx.core.view.ViewCompat
import com.insiders.riderxdriver.databinding.ActivityRiderxFreeDriveBinding
import com.mapbox.common.location.Location
import com.mapbox.geojson.Point
import com.mapbox.maps.CameraOptions
import com.mapbox.maps.EdgeInsets
import com.mapbox.maps.ImageHolder
import com.mapbox.maps.MapboxExperimental
import com.mapbox.maps.plugin.LocationPuck2D
import com.mapbox.maps.plugin.PuckBearing
import com.mapbox.maps.plugin.animation.camera
import com.mapbox.maps.plugin.gestures.gestures
import com.mapbox.maps.plugin.locationcomponent.location
import com.mapbox.navigation.base.ExperimentalPreviewMapboxNavigationAPI
import com.mapbox.navigation.base.formatter.DistanceFormatterOptions
import com.mapbox.navigation.core.MapboxNavigation
import com.mapbox.navigation.core.lifecycle.MapboxNavigationApp
import com.mapbox.navigation.core.lifecycle.MapboxNavigationObserver
import com.mapbox.navigation.core.lifecycle.requireMapboxNavigation
import com.mapbox.navigation.core.trip.session.LocationMatcherResult
import com.mapbox.navigation.core.trip.session.LocationObserver
import com.mapbox.navigation.tripdata.speedlimit.api.MapboxSpeedInfoApi
import com.mapbox.navigation.ui.maps.camera.NavigationCamera
import com.mapbox.navigation.ui.maps.camera.data.MapboxNavigationViewportDataSource
import com.mapbox.navigation.ui.maps.camera.lifecycle.NavigationBasicGesturesHandler
import com.mapbox.navigation.ui.maps.camera.state.NavigationCameraState
import com.mapbox.navigation.ui.maps.camera.transition.NavigationCameraTransitionOptions
import com.mapbox.navigation.ui.maps.location.NavigationLocationProvider

/**
 * Free Drive isolado da Activity de rota.
 *
 * Não cria RouteLine, Maneuver, Voice ou observadores de rota. Isso evita que o
 * modo sem destino atravesse o ciclo de vida da navegação ativa e mantém o mapa
 * leve ao ser aberto pelo botão de expandir da tela inicial.
 */
@OptIn(ExperimentalPreviewMapboxNavigationAPI::class, MapboxExperimental::class)
class RiderXFreeDriveActivity : AppCompatActivity() {

    private lateinit var binding: ActivityRiderxFreeDriveBinding
    private lateinit var viewportDataSource: MapboxNavigationViewportDataSource
    private lateinit var navigationCamera: NavigationCamera
    private lateinit var distanceFormatterOptions: DistanceFormatterOptions
    private lateinit var buildings3DController: RiderXMap3DBuildingsController

    private val navigationLocationProvider = NavigationLocationProvider()
    private val speedInfoApi = MapboxSpeedInfoApi()

    private var darkTheme = false
    private var navigationCameraMode = true
    private var is3D = true
    private var firstEnhancedLocationReceived = false
    private var tripSessionStarted = false
    private var initialOrigin: Point? = null
    private var rideOfferReceiverRegistered = false
    private var permissionRequestInFlight = false
    private var rideOfferDialog: AlertDialog? = null
    private var visibleRideOfferId: String? = null
    private var locationServicesDialog: AlertDialog? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private var rideOfferTimeout: Runnable? = null

    private val rideOfferReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action != RiderXRideOfferNotification.ACTION_FREE_DRIVE_RIDE_OFFER) return
            val data = buildMap<String, String> {
                intent.extras?.keySet()?.forEach { key ->
                    intent.extras?.get(key)?.toString()?.let { value -> put(key, value) }
                }
            }
            showRideOfferOverFreeDrive(data)
        }
    }

    private val locationPermissionLauncher = registerForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions()
    ) { result ->
        permissionRequestInFlight = false
        val granted = result[Manifest.permission.ACCESS_FINE_LOCATION] == true ||
            result[Manifest.permission.ACCESS_COARSE_LOCATION] == true ||
            hasLocationPermission()
        if (granted) {
            ensureLocationServicesOrBlock()
        } else {
            binding.statusText.text = getString(R.string.native_navigation_permission_error)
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
        }
    }

    private val mapboxNavigation: MapboxNavigation by requireMapboxNavigation(
        onResumedObserver = object : MapboxNavigationObserver {
            @SuppressLint("MissingPermission")
            override fun onAttached(mapboxNavigation: MapboxNavigation) {
                mapboxNavigation.registerLocationObserver(locationObserver)
                if (hasLocationPermission()) ensureLocationServicesOrBlock()
            }

            override fun onDetached(mapboxNavigation: MapboxNavigation) {
                mapboxNavigation.unregisterLocationObserver(locationObserver)
            }
        },
        onInitialize = {
            // O Navigation SDK é singleton por processo. Ao alternar entre a
            // navegação ativa e o Free Drive, não configuramos o app novamente.
            if (!MapboxNavigationApp.isSetup()) {
                MapboxNavigationApp.setup(RiderXNavigationOptions.build(this))
            }
        },
    )

    override fun onCreate(savedInstanceState: Bundle?) {
        darkTheme = intent.getBooleanExtra(RiderXNavigationActivity.EXTRA_DARK_THEME, false)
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

        try {
            readInitialOrigin()
            binding = ActivityRiderxFreeDriveBinding.inflate(layoutInflater)
            setContentView(binding.root)
            applyChromeTheme()
            configureMap()
            configureInteractions()
            ensureLocationServicesOrBlock()

            onBackPressedDispatcher.addCallback(this) {
                closeFreeDrive("system_back")
            }
        } catch (error: Throwable) {
            Log.e("RiderXFreeDrive", "Falha ao inicializar o Free Drive", error)
            setResult(
                Activity.RESULT_CANCELED,
                Intent().putExtra(
                    RiderXNavigationActivity.EXTRA_RESULT_REASON,
                    "free_drive_init_failed:${error.javaClass.simpleName}:${error.message.orEmpty()}",
                )
            )
            finish()
        }
    }

    private fun readInitialOrigin() {
        val lat = intent.getDoubleExtra(
            RiderXNavigationActivity.EXTRA_ORIGIN_LAT,
            Double.NaN,
        )
        val lng = intent.getDoubleExtra(
            RiderXNavigationActivity.EXTRA_ORIGIN_LNG,
            Double.NaN,
        )
        if (lat.isFinite() && lng.isFinite() && lat in -90.0..90.0 && lng in -180.0..180.0) {
            initialOrigin = Point.fromLngLat(lng, lat)
        }
    }

    private fun configureMap() {
        val density = resources.displayMetrics.density
        val landscape = resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE

        viewportDataSource = MapboxNavigationViewportDataSource(binding.mapView.mapboxMap).apply {
            followingPadding = if (landscape) {
                EdgeInsets(78.0 * density, 76.0 * density, 62.0 * density, 76.0 * density)
            } else {
                EdgeInsets(116.0 * density, 34.0 * density, 96.0 * density, 34.0 * density)
            }
            overviewPadding = followingPadding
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
            binding.recenter.visibility = when (state) {
                NavigationCameraState.FOLLOWING,
                NavigationCameraState.TRANSITION_TO_FOLLOWING -> View.INVISIBLE
                else -> View.VISIBLE
            }
        }

        distanceFormatterOptions = DistanceFormatterOptions.Builder(this).build()
        buildings3DController = RiderXMap3DBuildingsController(darkTheme)

        binding.mapView.location.apply {
            setLocationProvider(navigationLocationProvider)
            locationPuck = LocationPuck2D(
                bearingImage = ImageHolder.from(
                    com.mapbox.navigation.ui.components.R.drawable.mapbox_navigation_puck_icon
                ),
                // Free Drive usa um puck discreto. O tamanho da navegação
                // ativa é configurado separadamente na Activity de corrida.
                scaleExpression =
                    "[\"interpolate\",[\"linear\"],[\"zoom\"]," +
                        "10,1.05,14,1.20,18,1.42,22,1.62]",
            )
            puckBearing = PuckBearing.COURSE
            puckBearingEnabled = true
            enabled = true
        }

        binding.mapView.mapboxMap.loadStyle(
            RiderXMapStyles.forTheme(darkTheme)
        ) { style ->
            buildings3DController.bind(style, enabled = is3D)
            initialOrigin?.let { point ->
                binding.mapView.mapboxMap.setCamera(
                    CameraOptions.Builder()
                        .center(point)
                        .zoom(if (landscape) 18.85 else 18.65)
                        .pitch(60.0)
                        .build()
                )
            }
        }
        updateModeLabels()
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
            applyCameraMode()
        }
        binding.closeButton.setOnClickListener {
            closeFreeDrive("user_closed")
        }
    }

    private fun applyCameraMode(animate: Boolean = true) {
        if (navigationCameraMode) {
            viewportDataSource.followingBearingPropertyOverride(null)
            viewportDataSource.followingZoomPropertyOverride(
                if (resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE) {
                    18.85
                } else {
                    18.65
                }
            )
        } else {
            viewportDataSource.followingBearingPropertyOverride(0.0)
            viewportDataSource.followingZoomPropertyOverride(16.65)
        }
        viewportDataSource.followingPitchPropertyOverride(
            if (is3D) {
                if (navigationCameraMode) 60.0 else 38.0
            } else {
                0.0
            }
        )
        viewportDataSource.evaluate()
        navigationCamera.requestNavigationCameraToFollowing(
            stateTransitionOptions = NavigationCameraTransitionOptions.Builder()
                .maxDuration(if (animate) 320L else 0L)
                .build()
        )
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

    private fun applyChromeTheme() {
        val surface = Color.parseColor(if (darkTheme) "#F21A1D22" else "#FFFFFFFF")
        val text = Color.parseColor(if (darkTheme) "#FFFFFFFF" else "#FF111827")
        val border = Color.parseColor(if (darkTheme) "#553B4350" else "#220F172A")

        window.navigationBarColor = surface
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            window.decorView.systemUiVisibility = if (darkTheme) 0 else {
                View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR or View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR
            }
        }

        binding.speedLimitCard.setCardBackgroundColor(surface)
        binding.speedLimitCard.strokeColor = border
        binding.statusText.setTextColor(text)
        binding.cameraModeButton.setTextColor(text)
        binding.dimensionButton.setTextColor(text)

        val controls = listOf<View>(
            binding.cameraModeButton,
            binding.dimensionButton,
            binding.recenter,
            binding.closeButton,
        )
        controls.forEach { view ->
            // AppCompat pode reaplicar o tint padrão do tema sobre drawables
            // definidos em runtime. Limpamos o tint antes de aplicar a paleta.
            ViewCompat.setBackgroundTintList(view, null)
            view.background = roundedSurface(surface, border, 20f)
        }
        binding.speedLimitView.setBackgroundColor(Color.TRANSPARENT)
        binding.recenter.imageTintList = ColorStateList.valueOf(text)
        binding.statusText.background = roundedSurface(surface, border, 999f)
    }

    private fun roundedSurface(fillColor: Int, borderColor: Int, radiusDp: Float) =
        GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            setColor(fillColor)
            cornerRadius = radiusDp * resources.displayMetrics.density
            setStroke(resources.displayMetrics.density.coerceAtLeast(1f).toInt(), borderColor)
        }

    private fun ensureLocationServicesOrBlock() {
        if (!isLocationServiceEnabled()) {
            if (tripSessionStarted) {
                runCatching { mapboxNavigation.stopTripSession() }
                tripSessionStarted = false
            }
            if (::binding.isInitialized) {
                binding.statusText.text = "Ative a localização para continuar"
            }
            showLocationServicesRequiredDialog()
            return
        }

        locationServicesDialog?.dismiss()
        locationServicesDialog = null
        requestRuntimePermissions()
    }

    private fun isLocationServiceEnabled(): Boolean {
        val manager = getSystemService(Context.LOCATION_SERVICE) as LocationManager
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            manager.isLocationEnabled
        } else {
            runCatching {
                manager.isProviderEnabled(LocationManager.GPS_PROVIDER) ||
                    manager.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
            }.getOrDefault(false)
        }
    }

    private fun showLocationServicesRequiredDialog() {
        if (isFinishing || isDestroyed || locationServicesDialog?.isShowing == true) return
        locationServicesDialog = AlertDialog.Builder(this)
            .setTitle("Localização obrigatória")
            .setMessage(
                "O Free Drive e as chamadas dependem do GPS ativo. " +
                    "A tela permanecerá bloqueada até a localização do aparelho ser ligada."
            )
            .setCancelable(false)
            .setPositiveButton("Ativar localização") { _, _ ->
                startActivity(Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS))
            }
            .create()
            .also { it.show() }
    }

    private fun requestRuntimePermissions() {
        if (!isLocationServiceEnabled()) {
            showLocationServicesRequiredDialog()
            return
        }
        if (hasLocationPermission()) {
            startTripSession()
            return
        }
        if (permissionRequestInFlight) return
        permissionRequestInFlight = true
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
        ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED ||
            ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_COARSE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED

    @SuppressLint("MissingPermission")
    private fun startTripSession() {
        if (!hasLocationPermission() || !isLocationServiceEnabled() || tripSessionStarted) return
        runCatching {
            mapboxNavigation.startTripSession()
        }.onSuccess {
            tripSessionStarted = true
        }.onFailure { error ->
            Log.e("RiderXFreeDrive", "Falha ao iniciar a sessão de viagem", error)
            if (::binding.isInitialized) {
                binding.statusText.text = getString(R.string.native_navigation_start_error)
            }
        }
    }

    private fun showRideOfferOverFreeDrive(data: Map<String, String>) {
        val offerId = data["ride_offer_id"]?.trim().orEmpty()
        if (offerId.isEmpty() || isFinishing || isDestroyed) return
        if (visibleRideOfferId == offerId && rideOfferDialog?.isShowing == true) return

        rideOfferTimeout?.let(mainHandler::removeCallbacks)
        rideOfferDialog?.dismiss()
        visibleRideOfferId = offerId

        val passenger = data["passenger_name"]?.takeIf { it.isNotBlank() }
        val pickup = data["pickup_address"]?.takeIf { it.isNotBlank() }
        val destination = data["destination_address"]?.takeIf { it.isNotBlank() }
        val price = data["estimated_price"]?.toDoubleOrNull()
        val distance = data["distance_to_pickup_km"]?.toDoubleOrNull()
        val message = buildString {
            if (!passenger.isNullOrBlank()) {
                append("Passageiro: ").append(passenger)
            }
            if (price != null) {
                if (isNotEmpty()) append("\n")
                append("R$ ")
                append(String.format(java.util.Locale("pt", "BR"), "%.2f", price))
            }
            if (distance != null) {
                if (isNotEmpty()) append(" • ")
                append(String.format(java.util.Locale("pt", "BR"), "%.1f km até o embarque", distance))
            }
            if (!pickup.isNullOrBlank()) {
                if (isNotEmpty()) append("\n\n")
                append("Embarque: ").append(pickup)
            }
            if (!destination.isNullOrBlank()) {
                if (isNotEmpty()) append("\n")
                append("Destino: ").append(destination)
            }
            if (isEmpty()) append(data["body"] ?: "Nova corrida próxima.")
        }

        rideOfferDialog = AlertDialog.Builder(this)
            .setTitle(data["title"]?.takeIf { it.isNotBlank() } ?: "Nova corrida próxima")
            .setMessage(message)
            .setCancelable(false)
            .setNegativeButton("Recusar") { _, _ ->
                forwardRideOfferToFlutter(data, RiderXRideOfferNotification.ACTION_REJECT)
            }
            .setNeutralButton("Ver rota") { _, _ ->
                forwardRideOfferToFlutter(data, RiderXRideOfferNotification.ACTION_OPEN)
            }
            .setPositiveButton("Aceitar") { _, _ ->
                forwardRideOfferToFlutter(data, RiderXRideOfferNotification.ACTION_ACCEPT)
            }
            .create()
            .also { dialog ->
                dialog.setOnDismissListener {
                    rideOfferTimeout?.let(mainHandler::removeCallbacks)
                    rideOfferTimeout = null
                    if (rideOfferDialog === dialog) {
                        rideOfferDialog = null
                        visibleRideOfferId = null
                    }
                }
                dialog.show()
            }

        val durationMillis = (data["visible_duration_seconds"]
            ?.toLongOrNull()
            ?.coerceIn(5L, 120L)
            ?: 15L) * 1_000L
        rideOfferTimeout = Runnable {
            rideOfferDialog?.dismiss()
            rideOfferDialog = null
            visibleRideOfferId = null
        }.also { mainHandler.postDelayed(it, durationMillis) }
    }

    private fun forwardRideOfferToFlutter(data: Map<String, String>, action: String) {
        val offerId = data["ride_offer_id"]?.trim().orEmpty()
        if (offerId.isEmpty()) return
        visibleRideOfferId = null
        val requestId = data["ride_request_id"]?.trim().orEmpty()
        val notificationId = RiderXRideOfferNotification.notificationId(offerId)
        RiderXRideOfferNotification.cancel(this, offerId)

        runCatching { mapboxNavigation.stopTripSession() }
        tripSessionStarted = false
        setResult(
            Activity.RESULT_OK,
            Intent().putExtra(
                RiderXNavigationActivity.EXTRA_RESULT_REASON,
                "ride_offer_$action",
            ),
        )

        val mainIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(RiderXRideOfferNotification.EXTRA_IS_RIDE_OFFER, true)
            putExtra(RiderXRideOfferNotification.EXTRA_RIDE_OFFER_ID, offerId)
            putExtra(RiderXRideOfferNotification.EXTRA_RIDE_REQUEST_ID, requestId)
            putExtra(RiderXRideOfferNotification.EXTRA_ACTION, action)
            putExtra(RiderXRideOfferNotification.EXTRA_NOTIFICATION_ID, notificationId)
        }
        startActivity(mainIntent)
        finish()
    }

    private fun closeFreeDrive(reason: String) {
        runCatching {
            mapboxNavigation.stopTripSession()
            tripSessionStarted = false
        }
        setResult(
            Activity.RESULT_OK,
            Intent().putExtra(RiderXNavigationActivity.EXTRA_RESULT_REASON, reason)
        )
        finish()
    }

    override fun onStart() {
        super.onStart()
        if (!rideOfferReceiverRegistered) {
            val filter = IntentFilter(RiderXRideOfferNotification.ACTION_FREE_DRIVE_RIDE_OFFER)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                registerReceiver(rideOfferReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                @Suppress("DEPRECATION")
                registerReceiver(rideOfferReceiver, filter)
            }
            rideOfferReceiverRegistered = true
        }
    }

    override fun onStop() {
        if (rideOfferReceiverRegistered) {
            runCatching { unregisterReceiver(rideOfferReceiver) }
            rideOfferReceiverRegistered = false
        }
        super.onStop()
    }

    override fun onResume() {
        super.onResume()
        if (::binding.isInitialized) ensureLocationServicesOrBlock()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus && ::binding.isInitialized) ensureLocationServicesOrBlock()
    }

    override fun onPostResume() {
        super.onPostResume()
        if (::binding.isInitialized) {
            binding.root.post { if (!isFinishing) applyChromeTheme() }
        }
    }

    override fun onDestroy() {
        rideOfferTimeout?.let(mainHandler::removeCallbacks)
        rideOfferTimeout = null
        rideOfferDialog?.dismiss()
        rideOfferDialog = null
        visibleRideOfferId = null
        locationServicesDialog?.dismiss()
        locationServicesDialog = null
        if (::buildings3DController.isInitialized) buildings3DController.detach()
        if (isFinishing && tripSessionStarted) {
            runCatching { mapboxNavigation.stopTripSession() }
            tripSessionStarted = false
        }
        super.onDestroy()
    }
}
