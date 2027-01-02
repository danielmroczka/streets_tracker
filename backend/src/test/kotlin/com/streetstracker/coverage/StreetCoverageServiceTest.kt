package com.streetstracker.coverage

import com.fasterxml.jackson.databind.ObjectMapper
import com.streetstracker.admin.RuntimeConfigService
import com.streetstracker.events.CoverageUpdatedEvent
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.mockito.ArgumentMatchers.any
import org.mockito.ArgumentMatchers.anyString
import org.mockito.ArgumentMatchers.contains
import org.mockito.Mockito.mock
import org.mockito.Mockito.never
import org.mockito.Mockito.verify
import org.mockito.Mockito.`when`
import org.springframework.context.ApplicationEventPublisher
import org.springframework.jdbc.core.JdbcTemplate

class StreetCoverageServiceTest {

    @Test
    fun `recalculateNearActivityIds returns 0 immediately on empty input`() {
        val jdbc = mock(JdbcTemplate::class.java)
        val config = mock(RuntimeConfigService::class.java)
        val service = StreetCoverageService(jdbc, ObjectMapper(), config, null)

        val updated = service.recalculateNearActivityIds(emptyList())

        assertEquals(0, updated)
        verify(jdbc, never()).update(anyString())
    }

    @Test
    fun `recalculateNearActivityIds uses runtime config tolerances and publishes CoverageUpdatedEvent`() {
        val jdbc = mock(JdbcTemplate::class.java)
        val config = mock(RuntimeConfigService::class.java)
        val publisher = mock(ApplicationEventPublisher::class.java)
        `when`(config.getRecalcBufferDeg()).thenReturn(0.00028)
        `when`(config.getRecalcQuadSegs()).thenReturn(2)
        `when`(config.getRecalcDWithinDeg()).thenReturn(0.0003)
        `when`(
            jdbc.update(
                contains("INSERT INTO street_coverage"),
                any(), any(), any(), any(), any(), any()
            )
        ).thenReturn(7)

        val service = StreetCoverageService(jdbc, ObjectMapper(), config, publisher)
        val updated = service.recalculateNearActivityIds(listOf(10L, 11L))

        assertEquals(7, updated)
        verify(jdbc).execute("REFRESH MATERIALIZED VIEW CONCURRENTLY city_coverage_summary")
        verify(publisher).publishEvent(CoverageUpdatedEvent)
    }

    @Test
    fun `pause resume and stop toggle recalculation flags cleanly`() {
        val jdbc = mock(JdbcTemplate::class.java)
        val config = mock(RuntimeConfigService::class.java)
        val service = StreetCoverageService(jdbc, ObjectMapper(), config, null)

        assertFalse(service.isRecalculatePaused())
        service.pauseRecalculate()
        assertTrue(service.isRecalculatePaused())
        service.resumeRecalculate()
        assertFalse(service.isRecalculatePaused())
        val status = service.stopRecalculate()
        assertFalse(status.running)
    }

    @Test
    fun `getCityCoverageSummaries uses per-user query for default user`() {
        val jdbc = mock(JdbcTemplate::class.java)
        val config = mock(RuntimeConfigService::class.java)
        `when`(
            jdbc.query(
                contains("cov.user_id = ?"),
                any<org.springframework.jdbc.core.RowMapper<CityCoverageDto>>(),
                any()
            )
        ).thenReturn(emptyList())

        val service = StreetCoverageService(jdbc, ObjectMapper(), config, null)
        val result = service.getCityCoverageSummaries(userId = 1L)

        assertTrue(result.isEmpty())
        verify(jdbc).query(
            contains("cov.user_id = ?"),
            any<org.springframework.jdbc.core.RowMapper<CityCoverageDto>>(),
            any()
        )
    }

    @Test
    fun `getCityCoverageSummaries uses per-user query for non-default user`() {
        val jdbc = mock(JdbcTemplate::class.java)
        val config = mock(RuntimeConfigService::class.java)
        `when`(
            jdbc.query(
                contains("cov.user_id = ?"),
                any<org.springframework.jdbc.core.RowMapper<CityCoverageDto>>(),
                any()
            )
        ).thenReturn(emptyList())

        val service = StreetCoverageService(jdbc, ObjectMapper(), config, null)
        val result = service.getCityCoverageSummaries(userId = 42L)

        assertTrue(result.isEmpty())
        verify(jdbc).query(
            contains("cov.user_id = ?"),
            any<org.springframework.jdbc.core.RowMapper<CityCoverageDto>>(),
            any()
        )
    }
}
