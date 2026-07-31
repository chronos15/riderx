package com.insiders.riderx

private fun point(lat: Double, lng: Double) = RiderXClientGeoPoint(lat, lng)

private fun target(
    point: RiderXClientGeoPoint,
    sourceMs: Long,
    arrivalMs: Long,
    bearing: Double = 90.0,
    speed: Double = 10.0,
    accuracy: Double = 6.0,
) = RiderXClientMotionTarget(
    point = point,
    sourceTimestampMs = sourceMs,
    arrivalElapsedMs = arrivalMs,
    reportedBearing = bearing,
    speedMps = speed,
    accuracyMeters = accuracy,
)

fun main() {
    val origin = point(-20.300000, -40.300000)
    val east10m = point(-20.300000, -40.299904)
    val east20m = point(-20.300000, -40.299808)
    val northAfterCorner = point(-20.299910, -40.299808)

    fun decisionForInterval(intervalMs: Long): RiderXClientMotionDecision {
        val smoother = RiderXClientDriverMotionSmoother()
        smoother.updateRoute(listOf(origin, east20m))
        check(smoother.accept(target(origin, 10_000, 1_000))?.durationMs == 0L)
        return checkNotNull(
            smoother.accept(
                target(east10m, 10_000 + intervalMs, 1_000 + intervalMs),
            ),
        )
    }

    check(decisionForInterval(800).durationMs in 650L..720L)
    check(decisionForInterval(1_000).durationMs in 800L..900L)
    check(decisionForInterval(1_500).durationMs in 1_000L..1_100L)

    val corner = RiderXClientDriverMotionSmoother()
    corner.updateRoute(listOf(origin, east20m, northAfterCorner))
    corner.accept(target(origin, 20_000, 2_000))
    val cornerDecision = checkNotNull(
        corner.accept(
            target(
                northAfterCorner,
                sourceMs = 21_500,
                arrivalMs = 3_500,
                bearing = 0.0,
                speed = 9.0,
            ),
        ),
    )
    check(cornerDecision.path.size >= 3) {
        "A esquina precisa preservar keypoints da polyline."
    }
    check(cornerDecision.bearingDurationMs <= 380L)

    val stopped = RiderXClientDriverMotionSmoother()
    stopped.updateRoute(listOf(origin, east20m))
    stopped.accept(target(origin, 30_000, 3_000, speed = 0.0))
    val noise = point(-20.300001, -40.299999)
    check(stopped.accept(target(noise, 31_000, 4_000, speed = 0.0, accuracy = 12.0)) == null)

    val backwards = RiderXClientDriverMotionSmoother()
    backwards.updateRoute(listOf(origin, east20m))
    backwards.accept(target(east10m, 40_000, 4_000))
    val smallBackward = point(-20.300000, -40.299923)
    check(backwards.accept(target(smallBackward, 41_000, 5_000, bearing = 90.0)) == null)

    val longGap = RiderXClientDriverMotionSmoother()
    longGap.updateRoute(listOf(origin, east20m, northAfterCorner))
    longGap.accept(target(origin, 50_000, 5_000))
    val longGapDecision = checkNotNull(
        longGap.accept(target(northAfterCorner, 55_000, 10_000, bearing = 0.0)),
    )
    check(longGapDecision.longGap)
    check(longGapDecision.durationMs in 620L..1_350L)

    val roundabout = RiderXClientDriverMotionSmoother()
    val roundaboutRoute = listOf(
        origin,
        point(-20.299990, -40.299950),
        point(-20.299960, -40.299920),
        point(-20.299920, -40.299930),
        point(-20.299900, -40.299970),
        point(-20.299920, -40.300010),
        point(-20.299960, -40.300020),
    )
    roundabout.updateRoute(roundaboutRoute)
    roundabout.accept(target(origin, 60_000, 11_000))
    val roundaboutDecision = checkNotNull(
        roundabout.accept(
            target(roundaboutRoute.last(), 61_500, 12_500, bearing = 190.0),
        ),
    )
    check(roundaboutDecision.path.size >= 4)

    val startAndBrake = RiderXClientDriverMotionSmoother()
    startAndBrake.updateRoute(listOf(origin, east10m, east20m))
    startAndBrake.accept(target(origin, 70_000, 13_000, speed = 0.0))
    val startDecision = checkNotNull(
        startAndBrake.accept(target(east10m, 71_000, 14_000, speed = 8.0)),
    )
    check(startDecision.durationMs in 800L..900L)
    val brakeDecision = checkNotNull(
        startAndBrake.accept(target(east20m, 72_000, 15_000, speed = 0.0)),
    )
    check(brakeDecision.durationMs in 800L..900L)

    val reroute = RiderXClientDriverMotionSmoother()
    val north10m = point(-20.299910, -40.300000)
    val north20m = point(-20.299820, -40.300000)
    reroute.updateRoute(listOf(origin, east20m))
    reroute.accept(target(origin, 80_000, 16_000, speed = 0.0))
    reroute.updateRoute(listOf(origin, north10m, north20m))
    val rerouteDecision = checkNotNull(
        reroute.accept(
            target(north10m, 81_000, 17_000, bearing = 0.0, speed = 8.0),
        ),
    )
    check(distanceMeters(rerouteDecision.path.last(), north10m) < 1.0)

    // Após o fim da duração, não existe previsão: o visual permanece no último alvo.
    val heldAtTarget = reroute.currentVisualPoint(25_000)
    check(heldAtTarget != null && distanceMeters(heldAtTarget, north10m) < 1.0)

    println("OK: 800ms, 1000ms, 1500ms, reta, curva 90 graus, rotatoria, parado, arranque, frenagem, recuo, gap/background e reroute")
}
