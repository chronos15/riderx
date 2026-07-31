package com.insiders.riderxdriver

import android.content.Context
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.View
import android.widget.TextView
import com.mapbox.maps.ViewAnnotationAnchor
import com.mapbox.maps.ViewAnnotationAnchorConfig
import com.mapbox.maps.viewannotation.annotationAnchors
import com.mapbox.maps.viewannotation.viewAnnotationOptions
import com.mapbox.navigation.base.ExperimentalPreviewMapboxNavigationAPI
import com.mapbox.navigation.base.route.NavigationRoute
import com.mapbox.navigation.ui.maps.route.callout.api.MapboxRouteCalloutAdapter
import com.mapbox.navigation.ui.maps.route.callout.model.CalloutViewHolder
import com.mapbox.navigation.ui.maps.route.callout.model.RouteCallout
import kotlin.math.roundToInt

/**
 * Etiquetas clicáveis posicionadas sobre as rotas. O clique reorganiza as
 * NavigationRoutes, fazendo a alternativa escolhida virar a rota principal.
 */
@OptIn(ExperimentalPreviewMapboxNavigationAPI::class)
class RiderXRouteCalloutAdapter(
    private val context: Context,
    private val onRouteClick: (NavigationRoute) -> Unit,
) : MapboxRouteCalloutAdapter() {

    override fun onCreateViewHolder(callout: RouteCallout): CalloutViewHolder {
        val minutes = (callout.route.directionsRoute.duration() / 60.0)
            .roundToInt()
            .coerceAtLeast(1)
        val textView = TextView(context).apply {
            text = if (callout.isPrimary) {
                "Rota atual · $minutes min"
            } else {
                "Alternativa · $minutes min"
            }
            setTextColor(Color.WHITE)
            textSize = 12f
            gravity = Gravity.CENTER
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            setPadding(14.dp, 9.dp, 14.dp, 9.dp)
            elevation = 8.dp.toFloat()
            background = GradientDrawable().apply {
                cornerRadius = 999.dp.toFloat()
                setColor(if (callout.isPrimary) Color.parseColor("#3568F4") else Color.parseColor("#E8171A1F"))
                setStroke(1.dp, if (callout.isPrimary) Color.WHITE else Color.parseColor("#66717F"))
            }
            setOnClickListener { onRouteClick(callout.route) }
        }

        return CalloutViewHolder.Builder(textView)
            .options(
                viewAnnotationOptions {
                    ignoreCameraPadding(true)
                    priority(if (callout.isPrimary) 0 else 1)
                    minZoom(8.0f)
                    maxZoom(18.0f)
                    annotationAnchors(
                        { anchor(ViewAnnotationAnchor.TOP_RIGHT) },
                        { anchor(ViewAnnotationAnchor.TOP_LEFT) },
                        { anchor(ViewAnnotationAnchor.BOTTOM_RIGHT) },
                        { anchor(ViewAnnotationAnchor.BOTTOM_LEFT) },
                    )
                }
            )
            .build()
    }

    override fun onUpdateAnchor(view: View, anchor: ViewAnnotationAnchorConfig) {
        // O fundo é simétrico e não precisa ser redesenhado quando a âncora muda.
    }

    private val Int.dp: Int
        get() = (this * context.resources.displayMetrics.density).roundToInt()
}
