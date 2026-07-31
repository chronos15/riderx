package com.insiders.riderxdriver

import android.content.Context
import com.mapbox.common.location.AccuracyLevel
import com.mapbox.common.location.IntervalSettings
import com.mapbox.common.location.LocationProviderRequest
import com.mapbox.navigation.base.options.LocationOptions
import com.mapbox.navigation.base.options.NavigationOptions
import com.mapbox.navigation.base.route.RouteAlternativesOptions

/**
 * Configuração única do Navigation SDK para todo o processo RiderX.
 *
 * O padrão do SDK solicita localização em cadência conservadora. Para navegação urbana,
 * principalmente em esquinas, isso deixa o puck visualmente atrasado. O RiderX
 * usa alta precisão e uma janela menor, sem criar um segundo LocationProvider.
 * A previsão do Navigator compensa a latência natural do pipeline e os
 * sensores mantêm o movimento fluido em perdas curtas de sinal.
 */
object RiderXNavigationOptions {
    fun build(context: Context): NavigationOptions {
        val locationRequest = LocationProviderRequest.Builder()
            .interval(
                IntervalSettings.Builder()
                    .minimumInterval(250L)
                    .interval(400L)
                    .build()
            )
            .accuracy(AccuracyLevel.HIGH)
            .build()

        return NavigationOptions.Builder(context)
            // Projeta levemente a posição para compensar o tempo de captura,
            // map matching, animação e composição da PlatformView. O valor
            // fica próximo do padrão oficial (1 s), sem antecipar curvas.
            .navigatorPredictionMillis(700L)
            // Usa sensores inerciais quando o sinal GNSS oscila. O Mapbox
            // continua sendo o único provedor visual do puck.
            .enableSensors(true)
            .locationOptions(
                LocationOptions.Builder()
                    .request(locationRequest)
                    .build()
            )
            .routeAlternativesOptions(
                RouteAlternativesOptions.Builder()
                    .intervalMillis(300_000L)
                    .build()
            )
            .build()
    }
}
