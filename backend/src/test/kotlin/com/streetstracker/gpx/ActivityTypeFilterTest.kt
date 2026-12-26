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
    fun `evaluates likely walking threshold under 25km and under 6kmh`() {
        // 5 km in 1 hour = 5 km/h -> likely walking
        assertTrue(ActivityTypeFilter.isLikelyWalking(5_000.0, 3_600.0))
        // 10 km in 1 hour = 10 km/h -> too fast
        assertFalse(ActivityTypeFilter.isLikelyWalking(10_000.0, 3_600.0))
        // 30 km in 10 hours = 3 km/h -> over 25 km limit
        assertFalse(ActivityTypeFilter.isLikelyWalking(30_000.0, 36_000.0))
        // Unknown elapsed time still accepted if under 25 km; zero distance rejected
        assertTrue(ActivityTypeFilter.isLikelyWalking(5_000.0, 0.0))
        assertFalse(ActivityTypeFilter.isLikelyWalking(30_000.0, 0.0))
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
