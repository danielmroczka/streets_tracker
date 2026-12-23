package com.streetstracker.admin

import com.streetstracker.coverage.RecalculateStatusDto
import com.streetstracker.coverage.StreetCoverageService
import com.streetstracker.osm.CityAutoDiscoveryService
import com.streetstracker.osm.GeofabrikPbfService
import com.streetstracker.osm.PbfCountryStatusDto
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.mockito.Mockito.mock
import org.mockito.Mockito.never
import org.mockito.Mockito.verify
import org.mockito.Mockito.`when`

class ImportPipelineServiceTest {

    @Test
    fun `alert ring buffer caps at 50 entries and returns newest first`() {
        val alerts = AppAlertService()
        repeat(60) { idx ->
            alerts.warn("Test", "msg-$idx")
        }
        val recent = alerts.listRecent(50)
        assertEquals(50, recent.size)
        assertEquals("msg-59", recent.first().message)
        assertEquals("msg-10", recent.last().message)
    }

    @Test
    fun `pipeline runs discovery checks pbf suggestions and triggers incremental recalculate`() {
        val discovery = mock(CityAutoDiscoveryService::class.java)
        val coverage = mock(StreetCoverageService::class.java)
        val pbf = mock(GeofabrikPbfService::class.java)
        val alerts = AppAlertService()

        `when`(pbf.listCountries()).thenReturn(
            listOf(
                PbfCountryStatusDto(
                    country = "poland",
                    geofabrikUrl = null,
                    fileName = "poland-latest.osm.pbf",
                    downloaded = false,
                    fileSizeBytes = null,
                    lastModified = null,
                    status = "IDLE",
                    progressMessage = null
                )
            )
        )
        `when`(coverage.getRecalculateStatus()).thenReturn(
            RecalculateStatusDto(
                running = false,
                totalSegments = 0,
                processedSegments = 0,
                updatedSegments = 0,
                lastError = null
            )
        )

        val pipeline = ImportPipelineService(
            cityAutoDiscoveryService = discovery,
            streetCoverageService = coverage,
            geofabrikPbfService = pbf,
            appAlertService = alerts,
            debounceSeconds = 0L
        )
        pipeline.runPipeline()

        verify(discovery).discoverAndImportMissingCities()
        verify(coverage).startRecalculateAsync(null, false, true)
        val status = pipeline.getStatus()
        assertFalse(status.running)
        assertEquals("COMPLETED", status.lastStage)
        assertEquals(listOf("poland"), status.suggestedPbfCountries)
        assertTrue(alerts.listRecent(10).any { it.component == "GeofabrikPBF" })
    }

    @Test
    fun `pipeline skips duplicate recalculate when already running`() {
        val discovery = mock(CityAutoDiscoveryService::class.java)
        val coverage = mock(StreetCoverageService::class.java)
        val pbf = mock(GeofabrikPbfService::class.java)
        val alerts = AppAlertService()

        `when`(pbf.listCountries()).thenReturn(emptyList())
        `when`(coverage.getRecalculateStatus()).thenReturn(
            RecalculateStatusDto(
                running = true,
                totalSegments = 500,
                processedSegments = 200,
                updatedSegments = 100,
                lastError = null
            )
        )

        val pipeline = ImportPipelineService(discovery, coverage, pbf, alerts, debounceSeconds = 0L)
        pipeline.runPipeline()

        verify(discovery).discoverAndImportMissingCities()
        verify(coverage, never()).startRecalculateAsync(null, false, true)
    }
}
