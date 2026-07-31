package com.insiders.riderx

import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

class RiderXClientDriverMotionSmootherTest {
    private fun target(
        latitude: Double,
        longitude: Double,
        sourceTimestampMs: Long,
        arrivalElapsedMs: Long,
    ) = RiderXClientMotionTarget(
        point = RiderXClientGeoPoint(latitude, longitude),
        sourceTimestampMs = sourceTimestampMs,
        arrivalElapsedMs = arrivalElapsedMs,
        reportedBearing = 90.0,
        speedMps = 8.0,
        accuracyMeters = 8.0,
    )

    @Test
    fun `duplicate source timestamp does not restart animation`() {
        val smoother = RiderXClientDriverMotionSmoother()
        assertNotNull(smoother.accept(target(-16.6800, -49.2500, 10_000L, 1_000L)))
        assertNull(smoother.accept(target(-16.6799, -49.2499, 10_000L, 1_900L)))
    }

    @Test
    fun `older source timestamp is discarded`() {
        val smoother = RiderXClientDriverMotionSmoother()
        assertNotNull(smoother.accept(target(-16.6800, -49.2500, 20_000L, 1_000L)))
        assertNull(smoother.accept(target(-16.6799, -49.2499, 19_000L, 1_900L)))
    }

    @Test
    fun `source clock can rebase after a long interruption`() {
        val smoother = RiderXClientDriverMotionSmoother()
        assertNotNull(smoother.accept(target(-16.6800, -49.2500, 120_000L, 1_000L)))
        assertNotNull(smoother.accept(target(-16.6799, -49.2499, 10_000L, 17_000L)))
    }
}
