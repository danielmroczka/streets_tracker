package com.streetstracker.osm

import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class PbfAutoUpdateSchedulerTest {

    @Test
    fun `isWithinWindow handles normal daytime and overnight ranges`() {
        // Default 1:00 AM - 5:00 AM
        assertTrue(PbfAutoUpdateScheduler.isWithinWindow(hour = 1, startHour = 1, endHour = 5))
        assertTrue(PbfAutoUpdateScheduler.isWithinWindow(hour = 4, startHour = 1, endHour = 5))
        assertFalse(PbfAutoUpdateScheduler.isWithinWindow(hour = 5, startHour = 1, endHour = 5))
        assertFalse(PbfAutoUpdateScheduler.isWithinWindow(hour = 12, startHour = 1, endHour = 5))

        // Overnight wrap 22:00 - 06:00
        assertTrue(PbfAutoUpdateScheduler.isWithinWindow(hour = 23, startHour = 22, endHour = 6))
        assertTrue(PbfAutoUpdateScheduler.isWithinWindow(hour = 2, startHour = 22, endHour = 6))
        assertFalse(PbfAutoUpdateScheduler.isWithinWindow(hour = 10, startHour = 22, endHour = 6))
    }
}
