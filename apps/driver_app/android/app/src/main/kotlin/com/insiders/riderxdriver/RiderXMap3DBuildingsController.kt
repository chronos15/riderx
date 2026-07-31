package com.insiders.riderxdriver

import android.graphics.Color
import android.util.Log
import com.mapbox.maps.MapboxExperimental
import com.mapbox.maps.Style
import com.mapbox.maps.extension.style.expressions.generated.Expression.Companion.eq
import com.mapbox.maps.extension.style.expressions.generated.Expression.Companion.get
import com.mapbox.maps.extension.style.expressions.generated.Expression.Companion.literal
import com.mapbox.maps.extension.style.layers.addLayer
import com.mapbox.maps.extension.style.layers.addLayerBelow
import com.mapbox.maps.extension.style.layers.generated.FillExtrusionLayer
import com.mapbox.maps.extension.style.layers.properties.generated.Visibility

/**
 * Controla as extrusões 3D reais dos edifícios nas Activities nativas.
 *
 * Inclinar a câmera altera apenas a perspectiva. O modo 3D precisa também de
 * uma FillExtrusionLayer ligada à source-layer `building`; por isso este
 * controlador é compartilhado pelo Free Drive e pela navegação com corrida.
 */
@OptIn(MapboxExperimental::class)
internal class RiderXMap3DBuildingsController(
    private val darkTheme: Boolean,
) {
    private var layer: FillExtrusionLayer? = null
    private var boundStyle: Style? = null

    fun bind(style: Style, enabled: Boolean) {
        if (boundStyle !== style) {
            layer = null
            boundStyle = style
        }
        if (layer != null) {
            setEnabled(enabled)
            return
        }

        runCatching {
            val extrusion = FillExtrusionLayer(LAYER_ID, SOURCE_ID).apply {
                sourceLayer(SOURCE_LAYER)
                filter(eq(get("extrude"), literal("true")))
                minZoom(14.0)
                fillExtrusionColor(
                    Color.parseColor(if (darkTheme) "#202631" else "#D5DAE3")
                )
                fillExtrusionHeight(get("height"))
                fillExtrusionBase(get("min_height"))
                fillExtrusionOpacity(if (darkTheme) 0.82 else 0.90)
                fillExtrusionAmbientOcclusionIntensity(0.32)
                fillExtrusionAmbientOcclusionRadius(3.0)
                fillExtrusionEdgeRadius(0.65)
                fillExtrusionVerticalGradient(true)
                visibility(if (enabled) Visibility.VISIBLE else Visibility.NONE)
            }

            // Mantém edifícios acima do mapa-base e abaixo das etiquetas e da
            // route line, que é inicializada depois deste controlador.
            runCatching {
                style.addLayerBelow(extrusion, ROAD_LABEL_LAYER_ID)
            }.getOrElse {
                // Alguns estilos customizados não expõem `road-label`. Nesses
                // casos ainda renderizamos os edifícios no topo do mapa-base.
                style.addLayer(extrusion)
            }
            layer = extrusion
            boundStyle = style
        }.onFailure { error ->
            Log.w(TAG, "O estilo não expõe a camada de edifícios 3D", error)
        }
    }

    fun setEnabled(enabled: Boolean) {
        runCatching {
            layer?.visibility(if (enabled) Visibility.VISIBLE else Visibility.NONE)
        }.onFailure { error ->
            Log.w(TAG, "Falha ao alternar os edifícios 3D", error)
        }
    }

    fun detach() {
        layer = null
        boundStyle = null
    }

    private companion object {
        const val TAG = "RiderXMap3D"
        const val LAYER_ID = "riderx-native-3d-buildings"
        const val SOURCE_ID = "composite"
        const val SOURCE_LAYER = "building"
        const val ROAD_LABEL_LAYER_ID = "road-label"
    }
}
