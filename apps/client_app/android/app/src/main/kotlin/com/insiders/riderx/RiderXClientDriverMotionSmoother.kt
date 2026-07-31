package com.insiders.riderx

import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToLong
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Planejador leve do movimento remoto exibido no app do passageiro.
 *
 * Não prevê posições futuras. Cada chamada recebe apenas o novo ponto confirmado,
 * calcula a duração pelo intervalo real e cria um caminho curto sobre a polyline
 * atual para o LocationComponent animar internamente no Android.
 */
internal class RiderXClientDriverMotionSmoother {
    private var route = RouteGeometry.EMPTY
    private var activePlan: MotionPlan? = null
    private var lastSourceTimestampMs: Long? = null
    private var lastArrivalElapsedMs: Long? = null
    private var lastRouteProgressMeters: Double? = null
    private var lastBearing: Double? = null
    private var routeRevision = 0
    private var planRouteRevision = 0

    fun updateRoute(points: List<RiderXClientGeoPoint>) {
        val normalized = points
            .filter { it.isValid() }
            .fold(mutableListOf<RiderXClientGeoPoint>()) { result, point ->
                if (result.isEmpty() || distanceMeters(result.last(), point) >= 0.35) {
                    result.add(point)
                }
                result
            }
        val next = RouteGeometry(normalized)
        if (next.signature == route.signature) return
        route = next
        routeRevision++
        lastRouteProgressMeters = null
    }

    fun reset() {
        activePlan = null
        lastSourceTimestampMs = null
        lastArrivalElapsedMs = null
        lastRouteProgressMeters = null
        lastBearing = null
        planRouteRevision = routeRevision
    }

    fun currentVisualPoint(nowElapsedMs: Long): RiderXClientGeoPoint? =
        activePlan?.sample(nowElapsedMs)?.point

    fun accept(target: RiderXClientMotionTarget): RiderXClientMotionDecision? {
        if (!target.point.isValid()) return null

        val now = target.arrivalElapsedMs
        val rawArrivalDelta = lastArrivalElapsedMs?.let { now - it }
        val previousSourceTimestampMs = lastSourceTimestampMs
        if (target.sourceTimestampMs > 0L && previousSourceTimestampMs != null &&
            target.sourceTimestampMs <= previousSourceTimestampMs
        ) {
            val backwardsByMs = previousSourceTimestampMs - target.sourceTimestampMs
            val canRebaseSourceClock = rawArrivalDelta != null &&
                rawArrivalDelta >= SOURCE_CLOCK_REBASE_AFTER_MS &&
                backwardsByMs >= SOURCE_CLOCK_REBASE_MIN_BACKWARD_MS
            if (!canRebaseSourceClock) return null
            // Após uma longa interrupção, uma correção de relógio no aparelho do
            // motorista não pode bloquear o acompanhamento até o app reiniciar.
            lastSourceTimestampMs = null
        }

        val sourceDelta = lastSourceTimestampMs
            ?.let { target.sourceTimestampMs - it }
            ?.takeIf { it in 150L..10_000L }
        val arrivalDelta = rawArrivalDelta?.takeIf { it in 1L..60_000L }
        val observedIntervalMs = when {
            sourceDelta != null -> sourceDelta
            arrivalDelta != null -> arrivalDelta
            else -> 0L
        }
        val longGap = (arrivalDelta ?: 0L) > LONG_GAP_MS ||
            (sourceDelta ?: 0L) > LONG_GAP_MS

        val previousPlan = activePlan
        val visualSample = previousPlan?.sample(now)
        val visualPoint = visualSample?.point
        val isFirst = visualPoint == null
        val accuracy = target.accuracyMeters
            .takeIf { it.isFinite() && it > 0.0 }
            ?.coerceIn(1.0, 150.0)
            ?: DEFAULT_ACCURACY_METERS

        lastSourceTimestampMs = target.sourceTimestampMs
        lastArrivalElapsedMs = now

        if (isFirst) {
            val initialBearing = normalizeBearing(
                target.reportedBearing?.takeIf { it.isFinite() } ?: 0.0,
            )
            lastBearing = initialBearing
            planRouteRevision = routeRevision
            activePlan = MotionPlan.stationary(
                point = target.point,
                bearing = initialBearing,
                startedAtElapsedMs = now,
                routeRevision = routeRevision,
            )
            val projection = route.project(target.point, null, target.reportedBearing)
            if (projection != null && projection.distanceToRouteMeters <= snapThreshold(accuracy)) {
                lastRouteProgressMeters = projection.distanceAlongRouteMeters
            }
            return RiderXClientMotionDecision(
                path = listOf(target.point),
                durationMs = 0L,
                bearingDurationMs = 0L,
                targetBearing = initialBearing,
                accuracyMeters = accuracy,
                sourceTimestampMs = target.sourceTimestampMs,
                longGap = false,
            )
        }

        val directDistance = distanceMeters(visualPoint!!, target.point)
        val stationaryNoiseRadius = max(1.2, min(3.8, accuracy * 0.16))
        if (directDistance <= stationaryNoiseRadius && target.speedMps < 0.8) {
            return null
        }

        val snapThreshold = snapThreshold(accuracy)
        val routeWasChangedDuringPlan = planRouteRevision != routeRevision
        val visualProjection = route.project(
            point = visualPoint,
            referenceProgressMeters = lastRouteProgressMeters,
            movementBearing = visualSample.bearing,
        )
        val targetProjection = route.project(
            point = target.point,
            referenceProgressMeters = visualProjection?.distanceAlongRouteMeters
                ?: lastRouteProgressMeters,
            movementBearing = target.reportedBearing,
        )

        var path: List<RiderXClientGeoPoint>
        var resolvedTarget = target.point
        var resolvedProgress: Double? = null

        val canUseRoute = route.hasSegments &&
            visualProjection != null &&
            targetProjection != null &&
            visualProjection.distanceToRouteMeters <= snapThreshold * 1.25 &&
            targetProjection.distanceToRouteMeters <= snapThreshold

        if (canUseRoute) {
            val startProgress = visualProjection!!.distanceAlongRouteMeters
            var endProgress = targetProjection!!.distanceAlongRouteMeters
            val backwardMeters = startProgress - endProgress
            val backwardNoiseTolerance = max(4.0, min(15.0, accuracy * 0.60))

            if (!routeWasChangedDuringPlan && backwardMeters > 0.0) {
                if (backwardMeters <= backwardNoiseTolerance ||
                    (backwardMeters <= 32.0 && !longGap)
                ) {
                    // Não deixa o veículo recuar por pequenas inversões do GPS.
                    // O timestamp é consumido, mas o visual permanece no ponto atual.
                    return null
                }
                // Em correções maiores, limita o recuo visual a poucos metros.
                endProgress = max(0.0, startProgress - min(2.0, backwardMeters * 0.12))
            }

            resolvedProgress = endProgress
            resolvedTarget = route.pointAt(endProgress)
            path = if (endProgress >= startProgress) {
                route.subpath(startProgress, endProgress)
            } else {
                listOf(visualPoint, resolvedTarget)
            }

            val routedDistance = polylineLengthMeters(path)
            val routeReasonable = routedDistance <= max(directDistance * 3.2 + 35.0, 140.0) ||
                longGap
            if (!routeReasonable) {
                path = listOf(visualPoint, target.point)
                resolvedTarget = target.point
                resolvedProgress = null
            }
        } else {
            path = listOf(visualPoint, target.point)
        }

        path = normalizeMotionPath(path, resolvedTarget)
        val motionDistance = polylineLengthMeters(path)
        if (motionDistance <= stationaryNoiseRadius && target.speedMps < 1.0) {
            return null
        }

        val plausibleDistance = if (observedIntervalMs > 0L) {
            (observedIntervalMs / 1000.0) * MAX_PLAUSIBLE_SPEED_MPS + accuracy * 2.0
        } else {
            Double.POSITIVE_INFINITY
        }
        if (!longGap && motionDistance > max(120.0, plausibleDistance)) {
            // Ponto impossível dentro de um intervalo curto: evita teletransporte.
            return null
        }

        val durationMs = adaptiveDurationMs(
            intervalMs = observedIntervalMs,
            distanceMeters = motionDistance,
            speedMps = target.speedMps,
            longGap = longGap,
        )
        val geometryBearing = pathBearing(path)
        val targetBearing = resolveBearing(
            previous = visualSample.bearing,
            geometry = geometryBearing,
            reported = target.reportedBearing,
            speedMps = target.speedMps,
            path = path,
        )
        val bearingDelta = bearingDistance(visualSample.bearing, targetBearing)
        val bearingDurationMs = when {
            durationMs <= 0L -> 0L
            bearingDelta >= 42.0 || pathHasSharpTurn(path) -> min(durationMs, 380L)
            else -> min(durationMs, max(280L, (durationMs * 0.68).roundToLong()))
        }

        lastBearing = targetBearing
        lastRouteProgressMeters = resolvedProgress ?: targetProjection
            ?.takeIf { it.distanceToRouteMeters <= snapThreshold }
            ?.distanceAlongRouteMeters
        planRouteRevision = routeRevision
        activePlan = MotionPlan(
            points = path,
            startedAtElapsedMs = now,
            durationMs = max(1L, durationMs),
            startBearing = visualSample.bearing,
            endBearing = targetBearing,
            routeRevision = routeRevision,
        )

        return RiderXClientMotionDecision(
            path = path,
            durationMs = durationMs,
            bearingDurationMs = bearingDurationMs,
            targetBearing = targetBearing,
            accuracyMeters = accuracy,
            sourceTimestampMs = target.sourceTimestampMs,
            longGap = longGap,
        )
    }

    private fun resolveBearing(
        previous: Double,
        geometry: Double?,
        reported: Double?,
        speedMps: Double,
        path: List<RiderXClientGeoPoint>,
    ): Double {
        val validReported = reported
            ?.takeIf { it.isFinite() && speedMps >= 0.75 }
            ?.let(::normalizeBearing)
        val validGeometry = geometry?.let(::normalizeBearing)

        val raw = when {
            validGeometry != null && validReported != null -> {
                val difference = bearingDistance(validGeometry, validReported)
                if (difference <= 55.0) {
                    interpolateBearing(validGeometry, validReported, 0.24)
                } else {
                    validGeometry
                }
            }
            validGeometry != null -> validGeometry
            validReported != null -> validReported
            else -> previous
        }
        val delta = bearingDistance(previous, raw)
        val amount = when {
            pathHasSharpTurn(path) || delta >= 50.0 -> 0.80
            delta >= 25.0 -> 0.62
            speedMps < 0.6 -> 0.22
            else -> 0.44
        }
        return interpolateBearing(previous, raw, amount)
    }

    private fun adaptiveDurationMs(
        intervalMs: Long,
        distanceMeters: Double,
        speedMps: Double,
        longGap: Boolean,
    ): Long {
        if (distanceMeters < 0.5) return 0L
        if (longGap) {
            return when {
                distanceMeters <= 6.0 -> 620L
                distanceMeters <= 35.0 -> (820.0 + distanceMeters * 11.0)
                    .roundToLong()
                    .coerceIn(820L, 1_250L)
                else -> 1_350L
            }
        }

        val safeInterval = intervalMs.takeIf { it > 0L } ?: 900L
        var duration = if (safeInterval <= 1_000L) {
            (safeInterval * 0.86).roundToLong()
        } else {
            (safeInterval * 0.78).roundToLong()
        }.coerceIn(420L, 1_100L)

        if (distanceMeters <= 3.0 && speedMps >= 0.8) {
            duration = min(duration, 620L)
        }
        return duration
    }

    private fun normalizeMotionPath(
        original: List<RiderXClientGeoPoint>,
        target: RiderXClientGeoPoint,
    ): List<RiderXClientGeoPoint> {
        if (original.isEmpty()) return listOf(target)
        val deduplicated = mutableListOf<RiderXClientGeoPoint>()
        original.forEach { point ->
            if (deduplicated.isEmpty() || distanceMeters(deduplicated.last(), point) >= 0.30) {
                deduplicated.add(point)
            }
        }
        if (deduplicated.isEmpty()) deduplicated.add(target)
        if (distanceMeters(deduplicated.last(), target) >= 0.30) {
            deduplicated.add(target)
        } else {
            deduplicated[deduplicated.lastIndex] = target
        }

        val densified = mutableListOf<RiderXClientGeoPoint>()
        densified.add(deduplicated.first())
        for (index in 0 until deduplicated.lastIndex) {
            val start = deduplicated[index]
            val end = deduplicated[index + 1]
            val distance = distanceMeters(start, end)
            val parts = max(1, (distance / MAX_KEY_POINT_SPACING_METERS).toInt())
            for (part in 1..parts) {
                val fraction = part.toDouble() / parts
                densified.add(interpolatePoint(start, end, fraction))
            }
        }
        if (densified.size <= MAX_KEY_POINTS + 1) return densified

        val result = mutableListOf<RiderXClientGeoPoint>()
        result.add(densified.first())
        val step = (densified.size - 1).toDouble() / MAX_KEY_POINTS
        for (index in 1 until MAX_KEY_POINTS) {
            result.add(densified[(index * step).toInt().coerceAtMost(densified.lastIndex)])
        }
        result.add(densified.last())
        return result
    }

    companion object {
        private const val DEFAULT_ACCURACY_METERS = 25.0
        private const val LONG_GAP_MS = 3_000L
        private const val MAX_PLAUSIBLE_SPEED_MPS = 65.0
        private const val MAX_KEY_POINT_SPACING_METERS = 7.5
        private const val MAX_KEY_POINTS = 48
        private const val SOURCE_CLOCK_REBASE_AFTER_MS = 15_000L
        private const val SOURCE_CLOCK_REBASE_MIN_BACKWARD_MS = 60_000L

        private fun snapThreshold(accuracyMeters: Double): Double =
            max(22.0, min(60.0, accuracyMeters * 1.8))
    }
}

internal data class RiderXClientGeoPoint(
    val latitude: Double,
    val longitude: Double,
) {
    fun isValid(): Boolean =
        latitude.isFinite() && longitude.isFinite() &&
            latitude in -90.0..90.0 && longitude in -180.0..180.0
}

internal data class RiderXClientMotionTarget(
    val point: RiderXClientGeoPoint,
    val sourceTimestampMs: Long,
    val arrivalElapsedMs: Long,
    val reportedBearing: Double?,
    val speedMps: Double,
    val accuracyMeters: Double,
)

internal data class RiderXClientMotionDecision(
    val path: List<RiderXClientGeoPoint>,
    val durationMs: Long,
    val bearingDurationMs: Long,
    val targetBearing: Double,
    val accuracyMeters: Double,
    val sourceTimestampMs: Long,
    val longGap: Boolean,
)

private data class MotionSample(
    val point: RiderXClientGeoPoint,
    val bearing: Double,
)

private data class MotionPlan(
    val points: List<RiderXClientGeoPoint>,
    val startedAtElapsedMs: Long,
    val durationMs: Long,
    val startBearing: Double,
    val endBearing: Double,
    val routeRevision: Int,
) {
    private val cumulative = cumulativeDistances(points)
    private val lengthMeters = cumulative.lastOrNull() ?: 0.0

    fun sample(nowElapsedMs: Long): MotionSample {
        if (points.isEmpty()) {
            return MotionSample(RiderXClientGeoPoint(0.0, 0.0), endBearing)
        }
        val fraction = if (durationMs <= 0L) {
            1.0
        } else {
            ((nowElapsedMs - startedAtElapsedMs).toDouble() / durationMs)
                .coerceIn(0.0, 1.0)
        }
        val point = pointAtDistance(points, cumulative, lengthMeters * fraction)
        return MotionSample(
            point = point,
            bearing = interpolateBearing(startBearing, endBearing, fraction),
        )
    }

    companion object {
        fun stationary(
            point: RiderXClientGeoPoint,
            bearing: Double,
            startedAtElapsedMs: Long,
            routeRevision: Int,
        ): MotionPlan = MotionPlan(
            points = listOf(point),
            startedAtElapsedMs = startedAtElapsedMs,
            durationMs = 1L,
            startBearing = bearing,
            endBearing = bearing,
            routeRevision = routeRevision,
        )
    }
}

private data class RouteProjection(
    val point: RiderXClientGeoPoint,
    val segmentIndex: Int,
    val segmentFraction: Double,
    val distanceToRouteMeters: Double,
    val distanceAlongRouteMeters: Double,
)

private class RouteGeometry(points: List<RiderXClientGeoPoint>) {
    val points: List<RiderXClientGeoPoint> = points.toList()
    private val cumulative = cumulativeDistances(this.points)
    val hasSegments: Boolean get() = points.size >= 2
    val signature: String = buildString {
        append(points.size)
        append(':')
        points.forEach {
            append((it.latitude * 1e6).roundToLong())
            append(',')
            append((it.longitude * 1e6).roundToLong())
            append(';')
        }
    }

    fun project(
        point: RiderXClientGeoPoint,
        referenceProgressMeters: Double?,
        movementBearing: Double?,
    ): RouteProjection? {
        if (!hasSegments) return null
        var best: RouteProjection? = null
        var bestScore = Double.POSITIVE_INFINITY

        for (index in 0 until points.lastIndex) {
            val segmentStart = points[index]
            val segmentEnd = points[index + 1]
            val projection = projectOnSegment(point, segmentStart, segmentEnd)
            val segmentLength = distanceMeters(segmentStart, segmentEnd)
            val along = cumulative[index] + segmentLength * projection.fraction
            var score = projection.distanceMeters

            if (referenceProgressMeters != null) {
                val backward = referenceProgressMeters - along
                if (backward > 4.0) score += min(300.0, backward * 2.1)
                val excessiveForward = along - referenceProgressMeters - 650.0
                if (excessiveForward > 0.0) score += excessiveForward * 0.10
            }
            if (movementBearing != null && movementBearing.isFinite() && segmentLength >= 4.0) {
                val difference = bearingDistance(
                    normalizeBearing(movementBearing),
                    bearing(segmentStart, segmentEnd),
                )
                if (difference > 50.0) {
                    score += ((difference - 50.0) / 130.0).coerceIn(0.0, 1.0) * 28.0
                }
            }
            if (score < bestScore) {
                bestScore = score
                best = RouteProjection(
                    point = projection.point,
                    segmentIndex = index,
                    segmentFraction = projection.fraction,
                    distanceToRouteMeters = projection.distanceMeters,
                    distanceAlongRouteMeters = along,
                )
            }
        }
        return best
    }

    fun pointAt(distanceAlongMeters: Double): RiderXClientGeoPoint =
        pointAtDistance(points, cumulative, distanceAlongMeters)

    fun subpath(startMeters: Double, endMeters: Double): List<RiderXClientGeoPoint> {
        if (!hasSegments) return points
        val start = startMeters.coerceIn(0.0, cumulative.last())
        val end = endMeters.coerceIn(start, cumulative.last())
        val result = mutableListOf(pointAt(start))
        for (index in 1 until points.lastIndex) {
            if (cumulative[index] > start && cumulative[index] < end) {
                result.add(points[index])
            }
        }
        val endPoint = pointAt(end)
        if (distanceMeters(result.last(), endPoint) >= 0.30) result.add(endPoint)
        return result
    }

    companion object {
        val EMPTY = RouteGeometry(emptyList())
    }
}

private data class SegmentProjection(
    val point: RiderXClientGeoPoint,
    val fraction: Double,
    val distanceMeters: Double,
)

private fun projectOnSegment(
    point: RiderXClientGeoPoint,
    start: RiderXClientGeoPoint,
    end: RiderXClientGeoPoint,
): SegmentProjection {
    val referenceLatitude = Math.toRadians((start.latitude + end.latitude + point.latitude) / 3.0)
    val metersPerDegreeLatitude = 111_320.0
    val metersPerDegreeLongitude = metersPerDegreeLatitude * cos(referenceLatitude)
    val bx = (end.longitude - start.longitude) * metersPerDegreeLongitude
    val by = (end.latitude - start.latitude) * metersPerDegreeLatitude
    val px = (point.longitude - start.longitude) * metersPerDegreeLongitude
    val py = (point.latitude - start.latitude) * metersPerDegreeLatitude
    val lengthSquared = bx * bx + by * by
    val fraction = if (lengthSquared <= 0.0) {
        0.0
    } else {
        ((px * bx + py * by) / lengthSquared).coerceIn(0.0, 1.0)
    }
    val projected = RiderXClientGeoPoint(
        latitude = start.latitude + (end.latitude - start.latitude) * fraction,
        longitude = start.longitude + (end.longitude - start.longitude) * fraction,
    )
    return SegmentProjection(
        point = projected,
        fraction = fraction,
        distanceMeters = distanceMeters(point, projected),
    )
}

private fun cumulativeDistances(points: List<RiderXClientGeoPoint>): DoubleArray {
    if (points.isEmpty()) return doubleArrayOf()
    val result = DoubleArray(points.size)
    for (index in 1 until points.size) {
        result[index] = result[index - 1] + distanceMeters(points[index - 1], points[index])
    }
    return result
}

private fun pointAtDistance(
    points: List<RiderXClientGeoPoint>,
    cumulative: DoubleArray,
    requestedMeters: Double,
): RiderXClientGeoPoint {
    if (points.isEmpty()) return RiderXClientGeoPoint(0.0, 0.0)
    if (points.size == 1 || cumulative.isEmpty()) return points.first()
    val distance = requestedMeters.coerceIn(0.0, cumulative.last())
    for (index in 0 until points.lastIndex) {
        if (distance <= cumulative[index + 1]) {
            val segmentLength = cumulative[index + 1] - cumulative[index]
            val fraction = if (segmentLength <= 0.0) 0.0
            else (distance - cumulative[index]) / segmentLength
            return interpolatePoint(points[index], points[index + 1], fraction)
        }
    }
    return points.last()
}

private fun interpolatePoint(
    start: RiderXClientGeoPoint,
    end: RiderXClientGeoPoint,
    fraction: Double,
): RiderXClientGeoPoint {
    val t = fraction.coerceIn(0.0, 1.0)
    return RiderXClientGeoPoint(
        latitude = start.latitude + (end.latitude - start.latitude) * t,
        longitude = start.longitude + (end.longitude - start.longitude) * t,
    )
}

private fun polylineLengthMeters(points: List<RiderXClientGeoPoint>): Double {
    var total = 0.0
    for (index in 0 until points.lastIndex) {
        total += distanceMeters(points[index], points[index + 1])
    }
    return total
}

private fun pathBearing(points: List<RiderXClientGeoPoint>): Double? {
    if (points.size < 2) return null
    for (index in points.lastIndex - 1 downTo 0) {
        if (distanceMeters(points[index], points.last()) >= 1.0) {
            return bearing(points[index], points.last())
        }
    }
    return null
}

private fun pathHasSharpTurn(points: List<RiderXClientGeoPoint>): Boolean {
    if (points.size < 3) return false
    var previous: Double? = null
    for (index in 0 until points.lastIndex) {
        if (distanceMeters(points[index], points[index + 1]) < 0.8) continue
        val current = bearing(points[index], points[index + 1])
        if (previous != null && bearingDistance(previous, current) >= 28.0) return true
        previous = current
    }
    return false
}

internal fun distanceMeters(a: RiderXClientGeoPoint, b: RiderXClientGeoPoint): Double {
    val earthRadius = 6_371_000.0
    val deltaLatitude = Math.toRadians(b.latitude - a.latitude)
    val deltaLongitude = Math.toRadians(b.longitude - a.longitude)
    val latitudeA = Math.toRadians(a.latitude)
    val latitudeB = Math.toRadians(b.latitude)
    val haversine = sin(deltaLatitude / 2.0) * sin(deltaLatitude / 2.0) +
        cos(latitudeA) * cos(latitudeB) *
        sin(deltaLongitude / 2.0) * sin(deltaLongitude / 2.0)
    return earthRadius * 2.0 * atan2(sqrt(haversine), sqrt(max(0.0, 1.0 - haversine)))
}

internal fun riderXClientBearing(a: RiderXClientGeoPoint, b: RiderXClientGeoPoint): Double =
    bearing(a, b)

private fun bearing(a: RiderXClientGeoPoint, b: RiderXClientGeoPoint): Double {
    val latitudeA = Math.toRadians(a.latitude)
    val latitudeB = Math.toRadians(b.latitude)
    val deltaLongitude = Math.toRadians(b.longitude - a.longitude)
    val y = sin(deltaLongitude) * cos(latitudeB)
    val x = cos(latitudeA) * sin(latitudeB) -
        sin(latitudeA) * cos(latitudeB) * cos(deltaLongitude)
    return normalizeBearing(Math.toDegrees(atan2(y, x)))
}

private fun normalizeBearing(value: Double): Double = ((value % 360.0) + 360.0) % 360.0

private fun interpolateBearing(from: Double, to: Double, amount: Double): Double {
    val delta = ((to - from + 540.0) % 360.0) - 180.0
    return normalizeBearing(from + delta * amount.coerceIn(0.0, 1.0))
}

private fun bearingDistance(a: Double, b: Double): Double =
    abs(((a - b + 540.0) % 360.0) - 180.0)
