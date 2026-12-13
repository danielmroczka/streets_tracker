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
}
