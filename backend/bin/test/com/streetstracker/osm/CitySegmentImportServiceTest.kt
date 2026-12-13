package com.streetstracker.osm

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Test
import org.mockito.Mockito.mock
import org.springframework.jdbc.core.JdbcTemplate

class CitySegmentImportServiceTest {

    @Test
    fun `initial status is idle and stop resets running and paused flags`() {
        val service = CitySegmentImportService(
            mock(JdbcTemplate::class.java),
            mock(OsmImportService::class.java)
        )

        val initial = service.getStatus()
        assertEquals("segment_import", initial.jobType)
        assertFalse(initial.running)
        assertFalse(initial.paused)

        // Calling pause while not running keeps paused=false
        assertFalse(service.pause().paused)

        val stopped = service.stop()
        assertFalse(stopped.running)
        assertFalse(stopped.paused)
    }
}
