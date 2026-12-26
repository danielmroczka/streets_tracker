package com.streetstracker.gpx

import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt

object ActivityTypeFilter {
    const val MAX_OTHER_DISTANCE_M = 50_000.0
    const val MAX_OTHER_AVG_SPEED_KMH = 6.0
    const val MAX_OTHER_P95_SPEED_KMH = 10.0

    private val allowedTypes = setOf(
        "walk",
        "walking",
        "run",
        "running",
        "hike",
        "hiking",
        "trail_run",
        "trail run",
        "trailrun",
        "virtualrun"
    )

    fun isAllowed(activityType: String?): Boolean {
        val normalized = activityType?.trim()?.lowercase() ?: return false
        return normalized in allowedTypes
    }

    fun isOtherOrMissing(activityType: String?): Boolean {
        val normalized = activityType?.trim()?.lowercase()
        return normalized.isNullOrEmpty() || normalized == "other"
    }

    fun isLikelyWalking(
        distanceMeters: Double,
        elapsedSeconds: Double,
        instantaneousSpeedsKmh: List<Double> = emptyList()
    ): Boolean {
        if (distanceMeters <= 0.0 || distanceMeters > MAX_OTHER_DISTANCE_M) return false
        if (elapsedSeconds > 0.0) {
            val avgSpeedKmh = (distanceMeters / elapsedSeconds) * 3.6
            if (avgSpeedKmh >= MAX_OTHER_AVG_SPEED_KMH) return false
        }
        if (instantaneousSpeedsKmh.isNotEmpty()) {
            val sorted = instantaneousSpeedsKmh.filter { it.isFinite() && it >= 0.0 }.sorted()
            if (sorted.isNotEmpty()) {
                val p95Index = ((sorted.size - 1) * 0.95).toInt().coerceIn(0, sorted.lastIndex)
                if (sorted[p95Index] >= MAX_OTHER_P95_SPEED_KMH) return false
            }
        }
        return true
    }

    /**
     * Computes total track distance (meters) from parsed trackpoints using the Haversine formula.
     */
    fun estimateDistanceMeters(points: List<TrackPoint>): Double {
        if (points.size < 2) return 0.0
        var distanceM = 0.0
        for (i in 1 until points.size) {
            distanceM += haversineMeters(
                points[i - 1].lat,
                points[i - 1].lon,
                points[i].lat,
                points[i].lon
            )
        }
        return distanceM
    }

    private fun haversineMeters(lat1: Double, lon1: Double, lat2: Double, lon2: Double): Double {
        val r = 6_371_000.0
        val dLat = Math.toRadians(lat2 - lat1)
        val dLon = Math.toRadians(lon2 - lon1)
        val a = sin(dLat / 2) * sin(dLat / 2) +
            cos(Math.toRadians(lat1)) * cos(Math.toRadians(lat2)) *
            sin(dLon / 2) * sin(dLon / 2)
        return r * 2.0 * atan2(sqrt(a.coerceAtLeast(0.0)), sqrt((1.0 - a).coerceAtLeast(0.0)))
    }
}
