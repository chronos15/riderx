package com.insiders.riderxdriver

import org.junit.Assert.assertEquals
import org.junit.Test

class RiderXPostRerouteCameraGuardTest {
    @Test
    fun `does not recover when camera already follows`() {
        val callbacks = mutableListOf<() -> Unit>()
        var recoveries = 0
        RiderXPostRerouteCameraGuard().arm(
            postDelayed = { _, callback -> callbacks += callback },
            shouldRecover = { false },
            recover = { recoveries += 1 },
        )

        callbacks.forEach { it() }
        assertEquals(0, recoveries)
    }

    @Test
    fun `recovers stuck camera without changing normal route flow`() {
        val callbacks = mutableListOf<() -> Unit>()
        var stuck = true
        var recoveries = 0
        RiderXPostRerouteCameraGuard().arm(
            postDelayed = { _, callback -> callbacks += callback },
            shouldRecover = { stuck },
            recover = {
                recoveries += 1
                stuck = false
            },
        )

        callbacks.forEach { it() }
        assertEquals(1, recoveries)
    }

    @Test
    fun `cancel protects manual camera gesture`() {
        val callbacks = mutableListOf<() -> Unit>()
        var recoveries = 0
        val guard = RiderXPostRerouteCameraGuard()
        guard.arm(
            postDelayed = { _, callback -> callbacks += callback },
            shouldRecover = { true },
            recover = { recoveries += 1 },
        )
        guard.cancel()

        callbacks.forEach { it() }
        assertEquals(0, recoveries)
    }
}
