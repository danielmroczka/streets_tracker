package com.streetstracker.osm

import com.fasterxml.jackson.databind.ObjectMapper
import com.streetstracker.coverage.StreetCoverageService
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.mockito.Mockito.mock
import org.mockito.Mockito.`when`
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.jdbc.core.RowMapper
import java.sql.ResultSet
import java.sql.Timestamp
import java.time.Instant
import java.time.temporal.ChronoUnit

class CityAutoDiscoveryServiceTest {

    private fun createService(jdbcTemplate: JdbcTemplate): CityAutoDiscoveryService {
        return CityAutoDiscoveryService(
            jdbcTemplate = jdbcTemplate,
            objectMapper = ObjectMapper(),
            osmImportService = mock(OsmImportService::class.java),
            streetCoverageService = mock(StreetCoverageService::class.java)
        )
    }

    @Test
    fun `backoffMinutes scales exponentially and caps at 64 minutes`() {
        val service = createService(mock(JdbcTemplate::class.java))
        assertEquals(2L, service.backoffMinutes(1))
        assertEquals(4L, service.backoffMinutes(2))
        assertEquals(8L, service.backoffMinutes(3))
        assertEquals(64L, service.backoffMinutes(6))
        assertEquals(64L, service.backoffMinutes(12))
    }

    @Test
    fun `shouldAttemptCell returns true for unknown cell and due failed cell, false for succeeded or future retry`() {
        val jdbc = mock(JdbcTemplate::class.java)
        val service = createService(jdbc)

        // Unknown cell -> true
        `when`(
            jdbc.query(
                org.mockito.ArgumentMatchers.anyString(),
                org.mockito.ArgumentMatchers.any<RowMapper<Triple<String, Int, Instant?>>>(),
                org.mockito.ArgumentMatchers.eq("52.23,21.01")
            )
        ).thenReturn(emptyList())
        assertTrue(service.shouldAttemptCell("52.23,21.01"))

        // Succeeded cell -> false
        `when`(
            jdbc.query(
                org.mockito.ArgumentMatchers.anyString(),
                org.mockito.ArgumentMatchers.any<RowMapper<Triple<String, Int, Instant?>>>(),
                org.mockito.ArgumentMatchers.eq("52.24,21.02")
            )
        ).thenReturn(listOf(Triple("SUCCEEDED", 1, null)))
        assertFalse(service.shouldAttemptCell("52.24,21.02"))

        // Failed cell with future retry -> false
        `when`(
            jdbc.query(
                org.mockito.ArgumentMatchers.anyString(),
                org.mockito.ArgumentMatchers.any<RowMapper<Triple<String, Int, Instant?>>>(),
                org.mockito.ArgumentMatchers.eq("52.25,21.03")
            )
        ).thenReturn(listOf(Triple("FAILED", 2, Instant.now().plus(10, ChronoUnit.MINUTES))))
        assertFalse(service.shouldAttemptCell("52.25,21.03"))

        // Failed cell with past retry -> true
        `when`(
            jdbc.query(
                org.mockito.ArgumentMatchers.anyString(),
                org.mockito.ArgumentMatchers.any<RowMapper<Triple<String, Int, Instant?>>>(),
                org.mockito.ArgumentMatchers.eq("52.26,21.04")
            )
        ).thenReturn(listOf(Triple("FAILED", 2, Instant.now().minus(1, ChronoUnit.MINUTES))))
        assertTrue(service.shouldAttemptCell("52.26,21.04"))

        // Failed cell exceeding MAX_CELL_ATTEMPTS -> false
        `when`(
            jdbc.query(
                org.mockito.ArgumentMatchers.anyString(),
                org.mockito.ArgumentMatchers.any<RowMapper<Triple<String, Int, Instant?>>>(),
                org.mockito.ArgumentMatchers.eq("52.27,21.05")
            )
        ).thenReturn(listOf(Triple("FAILED", CityAutoDiscoveryService.MAX_CELL_ATTEMPTS, Instant.now().minus(1, ChronoUnit.MINUTES))))
        assertFalse(service.shouldAttemptCell("52.27,21.05"))
    }
}
