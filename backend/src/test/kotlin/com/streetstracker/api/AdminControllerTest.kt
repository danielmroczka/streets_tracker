package com.streetstracker.api

import com.streetstracker.admin.RuntimeConfigService
import com.streetstracker.coverage.StreetCoverageService
import com.streetstracker.gpx.ActivityService
import com.streetstracker.gpx.BatchUploadWatcherService
import com.streetstracker.osm.CityAutoDiscoveryService
import com.streetstracker.osm.CitySegmentImportService
import com.streetstracker.osm.GeofabrikPbfService
import com.streetstracker.osm.OsmImportService
import org.junit.jupiter.api.Test
import org.mockito.ArgumentMatchers.eq
import org.mockito.Mockito
import org.mockito.Mockito.mock
import org.mockito.Mockito.never
import org.mockito.Mockito.verify
import org.mockito.Mockito.`when`
import org.springframework.http.MediaType
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.jdbc.core.RowMapper
import org.springframework.test.web.servlet.get
import org.springframework.test.web.servlet.post
import org.springframework.test.web.servlet.setup.MockMvcBuilders
import java.sql.Date
import java.time.LocalDate

class AdminControllerTest {

    @Suppress("UNCHECKED_CAST")
    private fun <T> anyRowMapper(): RowMapper<T> {
        Mockito.any<RowMapper<T>>()
        return RowMapper { _, _ -> null as T }
    }

    private fun anyStr(): String {
        Mockito.anyString()
        return ""
    }

    private val runtimeConfigService = mock(RuntimeConfigService::class.java)
    private val streetCoverageService = mock(StreetCoverageService::class.java)
    private val cityAutoDiscoveryService = mock(CityAutoDiscoveryService::class.java)
    private val citySegmentImportService = mock(CitySegmentImportService::class.java)
    private val batchUploadWatcherService = mock(BatchUploadWatcherService::class.java)
    private val activityService = mock(ActivityService::class.java)
    private val jdbcTemplate = mock(JdbcTemplate::class.java)
    private val osmImportService = mock(OsmImportService::class.java)
    private val geofabrikPbfService = mock(GeofabrikPbfService::class.java)
    private val appAlertService = com.streetstracker.admin.AppAlertService()
    private val importPipelineService = mock(com.streetstracker.admin.ImportPipelineService::class.java)

    private val controller = AdminController(
        runtimeConfigService = runtimeConfigService,
        streetCoverageService = streetCoverageService,
        cityAutoDiscoveryService = cityAutoDiscoveryService,
        citySegmentImportService = citySegmentImportService,
        batchUploadWatcherService = batchUploadWatcherService,
        activityService = activityService,
        jdbcTemplate = jdbcTemplate,
        osmImportService = osmImportService,
        geofabrikPbfService = geofabrikPbfService,
        appAlertService = appAlertService,
        importPipelineService = importPipelineService
    )

    private val mockMvc = MockMvcBuilders.standaloneSetup(controller).build()

    @Test
    fun `GET logs handles missing log file gracefully`() {
        mockMvc.get("/api/v1/admin/logs?lines=50&level=WARN")
            .andExpect {
                status { isOk() }
                jsonPath("$.path") { exists() }
                jsonPath("$.lines") { isArray() }
            }
    }

    @Test
    @Suppress("UNCHECKED_CAST")
    fun `GET activities duplicates returns candidate pairs`() {
        val samplePair = mapOf<String, Any?>(
            "id1" to 10L,
            "name1" to "Morning Walk",
            "startedAt1" to "2026-04-02T08:00:00Z",
            "distanceKm1" to 5.1,
            "id2" to 11L,
            "name2" to "tcx walking",
            "startedAt2" to "2026-04-02T08:00:15Z",
            "distanceKm2" to 5.0
        )
        `when`(jdbcTemplate.query(anyStr(), anyRowMapper<Map<String, Any?>>()))
            .thenReturn(listOf(samplePair))

        mockMvc.get("/api/v1/admin/activities/duplicates")
            .andExpect {
                status { isOk() }
                jsonPath("$[0].id1") { value(10) }
                jsonPath("$[0].id2") { value(11) }
            }
    }

    @Test
    fun `POST activities duplicates resolve validates ids and deletes duplicate`() {
        mockMvc.post("/api/v1/admin/activities/duplicates/resolve") {
            contentType = MediaType.APPLICATION_JSON
            content = """{"keepId":10,"deleteId":10}"""
        }.andExpect {
            status { isBadRequest() }
        }
        verify(activityService, never()).deleteActivities(listOf(10L))

        `when`(jdbcTemplate.queryForObject(anyStr(), eq(Int::class.java), eq(99L))).thenReturn(0)
        mockMvc.post("/api/v1/admin/activities/duplicates/resolve") {
            contentType = MediaType.APPLICATION_JSON
            content = """{"keepId":99,"deleteId":11}"""
        }.andExpect {
            status { isNotFound() }
        }

        `when`(jdbcTemplate.queryForObject(anyStr(), eq(Int::class.java), eq(10L))).thenReturn(1)
        `when`(activityService.deleteActivities(listOf(11L))).thenReturn(1)
        mockMvc.post("/api/v1/admin/activities/duplicates/resolve") {
            contentType = MediaType.APPLICATION_JSON
            content = """{"keepId":10,"deleteId":11}"""
        }.andExpect {
            status { isOk() }
            jsonPath("$.keptId") { value(10) }
            jsonPath("$.deletedId") { value(11) }
            jsonPath("$.deleted") { value(1) }
        }
        verify(activityService).deleteActivities(listOf(11L))
    }

    @Test
    @Suppress("UNCHECKED_CAST")
    fun `POST activities backfill-names updates generic titles`() {
        val rows = listOf(
            Triple(1L, "tcx walking", "walking" to java.time.Instant.parse("2026-04-02T08:00:00Z"))
        )
        `when`(jdbcTemplate.query(anyStr(), anyRowMapper<Triple<Long, String?, Pair<String?, java.time.Instant?>>>()))
            .thenReturn(rows)
        `when`(jdbcTemplate.update(anyStr(), anyStr(), eq(1L))).thenReturn(1)

        mockMvc.post("/api/v1/admin/activities/backfill-names")
            .andExpect {
                status { isOk() }
                jsonPath("$.scanned") { value(1) }
                jsonPath("$.updated") { value(1) }
            }
    }

    @Test
    @Suppress("UNCHECKED_CAST")
    fun `GET cities anomalies returns flagged cities`() {
        val anomaly = mapOf<String, Any?>(
            "cityId" to 7L,
            "cityName" to "Tiny Village",
            "country" to "Poland",
            "totalStreets" to 2,
            "coveredStreets" to 1,
            "totalKm" to 0.8,
            "reason" to "Very few streets (<= 5)"
        )
        `when`(jdbcTemplate.query(anyStr(), anyRowMapper<Map<String, Any?>>()))
            .thenReturn(listOf(anomaly))

        mockMvc.get("/api/v1/admin/cities/anomalies")
            .andExpect {
                status { isOk() }
                jsonPath("$[0].cityName") { value("Tiny Village") }
                jsonPath("$[0].totalStreets") { value(2) }
            }
    }

    @Test
    @Suppress("UNCHECKED_CAST")
    fun `GET stats overview calculates streaks and returns breakdowns`() {
        val today = LocalDate.now()
        `when`(jdbcTemplate.query(anyStr(), anyRowMapper<Map<String, Any>>()))
            .thenReturn(emptyList())
        `when`(jdbcTemplate.queryForList(anyStr(), eq(Date::class.java)))
            .thenReturn(
                listOf(
                    Date.valueOf(today),
                    Date.valueOf(today.minusDays(1)),
                    Date.valueOf(today.minusDays(2)),
                    Date.valueOf(today.minusDays(5))
                )
            )

        mockMvc.get("/api/v1/admin/stats/overview")
            .andExpect {
                status { isOk() }
                jsonPath("$.activeDays") { value(4) }
                jsonPath("$.currentStreakDays") { value(3) }
                jsonPath("$.longestStreakDays") { value(3) }
                jsonPath("$.byYear") { isArray() }
                jsonPath("$.byCountry") { isArray() }
            }
    }

    @Test
    fun `POST cities import-connectors returns 404 for unknown city and 200 when imported`() {
        `when`(jdbcTemplate.query(anyStr(), anyRowMapper<Triple<Long, String, String?>>(), eq(999L)))
            .thenReturn(emptyList())
        mockMvc.post("/api/v1/admin/cities/999/import-connectors")
            .andExpect {
                status { isNotFound() }
            }

        `when`(jdbcTemplate.query(anyStr(), anyRowMapper<Triple<Long, String, String?>>(), eq(1L)))
            .thenReturn(listOf(Triple(1L, "Kraków", "Poland")))
        `when`(osmImportService.importCityConnectors(1L, "Kraków", "Poland")).thenReturn(1234)
        `when`(jdbcTemplate.queryForObject(anyStr(), eq(Int::class.java), eq(1L))).thenReturn(1234)

        mockMvc.post("/api/v1/admin/cities/1/import-connectors")
            .andExpect {
                status { isOk() }
                jsonPath("$.cityId") { value(1) }
                jsonPath("$.cityName") { value("Kraków") }
                jsonPath("$.connectorsImported") { value(1234) }
                jsonPath("$.totalConnectors") { value(1234) }
            }
        verify(osmImportService).importCityConnectors(1L, "Kraków", "Poland")
    }
}
