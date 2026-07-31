package com.insiders.riderxdriver

/**
 * Estilos visuais padrão do RiderX.
 *
 * O projeto usa deliberadamente os estilos Mapbox Light e Dark em vez dos
 * estilos Navigation Day/Night. Isso mantém o mapa da corrida, o Free Drive
 * e a navegação nativa com a mesma identidade visual em todo o app.
 */
internal object RiderXMapStyles {
    const val LIGHT = "mapbox://styles/mapbox/light-v11"
    const val DARK = "mapbox://styles/mapbox/dark-v11"

    fun forTheme(darkTheme: Boolean): String = if (darkTheme) DARK else LIGHT
}
