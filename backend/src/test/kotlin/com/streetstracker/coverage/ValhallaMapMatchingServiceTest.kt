package com.streetstracker.coverage

import com.fasterxml.jackson.databind.ObjectMapper
import com.streetstracker.gpx.TrackPoint
import org.junit.jupiter.api.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class ValhallaMapMatchingServiceTest {

    private val service = ValhallaMapMatchingService(
        objectMapper = ObjectMapper(),
        valhallaUrl = "http://127.0.0.1:65432" // unroutable local port to test offline handling
    )

    @Test
    fun `returns empty set when points list has fewer than 2 points`() {
        val result = service.matchOsmWayIds(listOf(TrackPoint(52.0, 21.0)))
        assertEquals(emptySet(), result)
    }

    @Test
    fun `returns null gracefully when Valhalla server is unreachable`() {
        val result = service.matchOsmWayIds(
            listOf(
                TrackPoint(52.2297, 21.0122),
                TrackPoint(52.2298, 21.0123)
            )
        )
        // Should not throw, should return null when Valhalla is down/unreachable
        assertEquals(null, result)
    }
}
