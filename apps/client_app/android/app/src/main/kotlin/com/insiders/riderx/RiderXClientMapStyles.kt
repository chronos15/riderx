package com.insiders.riderx

internal object RiderXClientMapStyles {
    const val LIGHT = "mapbox://styles/mapbox/light-v11"
    const val DARK = "mapbox://styles/mapbox/dark-v11"

    fun forTheme(darkTheme: Boolean): String = if (darkTheme) DARK else LIGHT
}
