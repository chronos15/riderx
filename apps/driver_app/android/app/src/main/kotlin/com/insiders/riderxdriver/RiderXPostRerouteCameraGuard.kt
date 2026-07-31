package com.insiders.riderxdriver

/**
 * Backup conservador para a câmera após um reroute.
 *
 * O NavigationCamera continua sendo a fonte principal. Este guard apenas faz
 * duas verificações tardias e solicita FOLLOWING quando o SDK permaneceu em
 * IDLE/OVERVIEW sem gesto do motorista. Cancelar invalida callbacks antigos.
 */
internal class RiderXPostRerouteCameraGuard {
    private var generation = 0

    fun arm(
        postDelayed: (delayMs: Long, callback: () -> Unit) -> Unit,
        shouldRecover: () -> Boolean,
        recover: () -> Unit,
    ) {
        val currentGeneration = ++generation
        listOf(700L, 1_600L).forEach { delayMs ->
            postDelayed(delayMs) callback@{
                if (currentGeneration != generation) return@callback
                if (shouldRecover()) recover()
            }
        }
    }

    fun cancel() {
        generation += 1
    }
}
