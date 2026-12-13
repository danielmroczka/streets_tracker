package com.streetstracker.api

import com.streetstracker.admin.RuntimeConfigDto
import com.streetstracker.admin.RuntimeConfigService
import com.streetstracker.coverage.RecalculateStatusDto
import com.streetstracker.coverage.StreetCoverageService
import com.streetstracker.gpx.ActivityService
import com.streetstracker.gpx.BatchUploadStatusDto
import com.streetstracker.gpx.BatchUploadWatcherService
import com.streetstracker.gpx.IgnoredImportEntryDto
import com.streetstracker.osm.CityAutoDiscoveryService
import com.streetstracker.osm.CityDiscoveryStatusDto
import com.streetstracker.osm.CitySegmentImportService
import com.streetstracker.osm.GeofabrikPbfService
import com.streetstracker.osm.JobStatusDto
import com.streetstracker.osm.OsmImportService
import org.junit.jupiter.api.Test
import org.mockito.ArgumentMatchers.any
import org.mockito.Mockito.mock
import org.mockito.Mockito.verify
import org.mockito.Mockito.`when`
import org.springframework.http.MediaType
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.test.web.servlet.delete
import org.springframework.test.web.servlet.get
import org.springframework.test.web.servlet.post
import org.springframework.test.web.servlet.put
import org.springframework.test.web.servlet.setup.MockMvcBuilders
import java.time.Instant

class AdminControllerTest {

    private val configService = mock(RuntimeConfigService::class.java)
    private val coverageService = mock(StreetCoverageService::class.java)
    private val discoveryService = mock(CityAutoDiscoveryService::class.java)
    private val segmentImportService = mock(CitySegmentImportService::class.java)
    private val batchWatcher = mock(BatchUploadWatcherService::class.java)
    private val activityService = mock(ActivityService::class.java)
    private val jdbc = mock(JdbcTemplate::class.java)
    private val osmImportService = mock(OsmImportService::class.java)
    private val pbfService = mock(GeofabrikPbfService::class.java)

    private val mockMvc = MockMvcBuilders.standaloneSetup(
        AdminController(
            configService,
            coverageService,
            discoveryService,
            segmentImportService,
            batchWatcher,
            activityService,
            jdbc,
            osmImportService,
            pbfService
        )
    ).build()

    @Test
    fun `GET and PUT config delegate to RuntimeConfigService`() {
        val dto = RuntimeConfigDto(
            recalcBatchSize = 60,
            recalcWorkers = 3,
            recalcBufferDeg = 0.00028,
            recalcDWithinDeg = 0.0003,
            recalcQuadSegs = 2,
            activityListDefaultLimit = 250
        )
        `when`(configService.getConfig()).thenReturn(dto)
        `when`(configService.updateConfig(any(RuntimeConfigDto::class.java) ?: dto)).thenReturn(dto)

        mockMvc.get("/api/v1/admin/config")
            .andExpect {
                status { isOk() }
                jsonPath("$.recalcBatchSize") { value(60) }
                jsonPath("$.activityListDefaultLimit") { value(250) }
            }

        mockMvc.put("/api/v1/admin/config") {
            contentType = MediaType.APPLICATION_JSON
            content = """{"recalcBatchSize":60,"recalcWorkers":3,"recalcBufferDeg":0.00028,"recalcDWithinDeg":0.0003,"recalcQuadSegs":2,"activityListDefaultLimit":250}"""
        }.andExpect {
            status { isOk() }
            jsonPath("$.recalcWorkers") { value(3) }
        }
    }

    @Test
    fun `GET tasks aggregates all job statuses`() {
        `when`(coverageService.getRecalculateStatus()).thenReturn(RecalculateStatusDto(false, 100, 100, 50, null))
        `when`(coverageService.isRecalculatePaused()).thenReturn(false)
        `when`(discoveryService.getStatus()).thenReturn(CityDiscoveryStatusDto(false, 0, 0, 0, null))
        `when`(segmentImportService.getStatus()).thenReturn(JobStatusDto("segment_import", false, false, "incremental", 0, 0, 0, null))
        `when`(batchWatcher.getStatus()).thenReturn(BatchUploadStatusDto(true, false, "/upload", 0, 0, 0, null, null))
        `when`(osmImportService.getMirrorHealth()).thenReturn(emptyList())
        `when`(pbfService.listCountries()).thenReturn(emptyList())

        mockMvc.get("/api/v1/admin/tasks")
            .andExpect {
                status { isOk() }
                jsonPath("$.recalculation.updatedSegments") { value(50) }
                jsonPath("$.segmentImport.jobType") { value("segment_import") }
                jsonPath("$.batchImport.enabled") { value(true) }
            }
    }

    @Test
    fun `import log GET and DELETE forward to ActivityService`() {
        `when`(activityService.getIgnoredImportLog()).thenReturn(
            listOf(IgnoredImportEntryDto("ride.gpx", "Non-walking activity type: cycling", "<gpx/>", Instant.now()))
        )

        mockMvc.get("/api/v1/admin/import-log")
            .andExpect {
                status { isOk() }
                jsonPath("$[0].filename") { value("ride.gpx") }
            }

        mockMvc.delete("/api/v1/admin/import-log")
            .andExpect { status { isOk() } }

        verify(activityService).clearIgnoredImportLog()
    }
}
