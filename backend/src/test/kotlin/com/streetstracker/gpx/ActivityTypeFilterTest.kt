package com.streetstracker.gpx

import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class ActivityTypeFilterTest {

    @Test
    fun `allows walking, hiking, and running activities`() {
        assertTrue(ActivityTypeFilter.isAllowed("walk"))
        assertTrue(ActivityTypeFilter.isAllowed("Walking"))
        assertTrue(ActivityTypeFilter.isAllowed("HIKE"))
        assertTrue(ActivityTypeFilter.isAllowed("run"))
        assertTrue(ActivityTypeFilter.isAllowed("trail_run"))
    }

    @Test
    fun `rejects cycling, swimming, and null activities`() {
        assertFalse(ActivityTypeFilter.isAllowed("ride"))
        assertFalse(ActivityTypeFilter.isAllowed("Cycling"))
        assertFalse(ActivityTypeFilter.isAllowed("swim"))
        assertFalse(ActivityTypeFilter.isAllowed("VirtualRide"))
        assertFalse(ActivityTypeFilter.isAllowed(null))
    }

    @Test
    fun `detects OTHER and missing activity types`() {
        assertTrue(ActivityTypeFilter.isOtherOrMissing(null))
        assertTrue(ActivityTypeFilter.isOtherOrMissing(""))
        assertTrue(ActivityTypeFilter.isOtherOrMissing("   "))
        assertTrue(ActivityTypeFilter.isOtherOrMissing("OTHER"))
        assertTrue(ActivityTypeFilter.isOtherOrMissing("Other"))
        assertTrue(ActivityTypeFilter.isOtherOrMissing("other"))
        assertFalse(ActivityTypeFilter.isOtherOrMissing("walking"))
        assertFalse(ActivityTypeFilter.isOtherOrMissing("cycling"))
    }

    @Test
    fun `evaluates likely walking threshold under 50km, avg under 6kmh, and p95 under 10kmh`() {
        // 5 km in 1 hour = 5 km/h -> likely walking
        assertTrue(ActivityTypeFilter.isLikelyWalking(5_000.0, 3_600.0))
        // 25.59 km with unknown elapsed -> now allowed (<= 50 km)
        assertTrue(ActivityTypeFilter.isLikelyWalking(25_590.0, 0.0))
        // 10 km in 1 hour = 10 km/h -> too fast
        assertFalse(ActivityTypeFilter.isLikelyWalking(10_000.0, 3_600.0))
        // 55 km in 20 hours = 2.75 km/h -> over 50 km limit
        assertFalse(ActivityTypeFilter.isLikelyWalking(55_000.0, 72_000.0))
        // High instantaneous P95 speed (e.g. cycling with long pauses) -> rejected
        val bikeWithPauses = List(20) { if (it < 16) 4.0 else 18.0 }
        assertFalse(ActivityTypeFilter.isLikelyWalking(10_000.0, 10_800.0, bikeWithPauses))
        // Normal walking with single GPS spike -> still accepted (P95 < 10 km/h)
        val walkWithSpike = List(20) { if (it == 19) 15.0 else 4.5 }
        assertTrue(ActivityTypeFilter.isLikelyWalking(5_000.0, 3_600.0, walkWithSpike))
        // Zero distance -> rejected
        assertFalse(ActivityTypeFilter.isLikelyWalking(0.0, 3_600.0))
    }

    @Test
    fun `estimates Haversine distance from trackpoints`() {
        val zero = ActivityTypeFilter.estimateDistanceMeters(emptyList())
        assertTrue(zero == 0.0)
        val pts = listOf(TrackPoint(48.2082, 16.3738), TrackPoint(48.2182, 16.3738))
        val dist = ActivityTypeFilter.estimateDistanceMeters(pts)
        assertTrue(dist > 1_000.0 && dist < 1_200.0)
    }
}
