package com.streetstracker.api

import com.fasterxml.jackson.databind.ObjectMapper
import com.streetstracker.gpx.TrackPoint
import com.streetstracker.routing.OptimalRouteDto
import com.streetstracker.routing.RouteOptimizerService
import com.streetstracker.routing.RouteSegmentDto
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.http.MediaType
import org.springframework.test.web.servlet.delete
import org.springframework.test.web.servlet.get
import org.springframework.test.web.servlet.post
import org.springframework.test.web.servlet.setup.MockMvcBuilders

class RouteControllerTest {

    private var lastMode: String? = null
    private var lastVariant: Int? = null
    private var lastTargetStreets: Int? = null
    private var lastRadiusMeters: Double? = null
    private var lastCityId: Long? = null
    private var lastWaypoints: List<TrackPoint> = emptyList()

    private val stubService = object : RouteOptimizerService(JdbcTemplate(), ObjectMapper()) {
        override fun optimizeRoute(
            startLat: Double,
            startLon: Double,
            targetKm: Double,
            endLat: Double?,
            endLon: Double?,
            variant: Int,
            waypoints: List<TrackPoint>,
            mode: String,
            targetStreets: Int?,
            radiusMeters: Double?,
            learningMode: Boolean,
            cityId: Long?,
            onChunk: ((List<RouteSegmentDto>) -> Unit)?,
            isCancelled: (() -> Boolean)?,
            userId: Long
        ): OptimalRouteDto {
            lastMode = mode
            lastVariant = variant
            lastTargetStreets = targetStreets
            lastRadiusMeters = radiusMeters
            lastCityId = cityId
            lastWaypoints = waypoints
            return OptimalRouteDto(
                totalDistanceKm = 4.8,
                newCoverageKm = 3.9,
                repetitionKm = 0.9,
                newCoverageRatio = 0.812,
                streetNames = listOf("Marszałkowska", "Królewska"),
                points = listOf(TrackPoint(52.23, 21.01), TrackPoint(52.235, 21.015))
            )
        }

        override fun findNearestCityName(lat: Double, lon: Double): String? = "Warsaw"

        override fun findCitiesNearBorder(lat: Double, lon: Double, radiusMeters: Double): List<CityCandidateDto> =
            listOf(
                CityCandidateDto(id = 1L, name = "Kraków", distanceMeters = 12.5),
                CityCandidateDto(id = 2L, name = "Skawina", distanceMeters = 45.0)
            )
    }

    private val mockMvc = MockMvcBuilders.standaloneSetup(RouteController(stubService)).build()

    @Test
    fun `GET optimize returns route JSON`() {
        mockMvc.get("/api/v1/routes/optimize?startLat=52.23&startLon=21.01&targetKm=5.0")
            .andExpect {
                status { isOk() }
                jsonPath("$.totalDistanceKm") { value(4.8) }
                jsonPath("$.newCoverageKm") { value(3.9) }
                jsonPath("$.streetNames[0]") { value("Marszałkowska") }
                jsonPath("$.points.length()") { value(2) }
            }
    }

    @Test
    fun `GET optimize gpx forwards mode variant targetStreets and waypoints`() {
        mockMvc.get("/api/v1/routes/optimize/gpx?startLat=52.23&startLon=21.01&targetKm=5.0&mode=complete_n&variant=2&targetStreets=15&waypoints=52.24,21.02")
            .andExpect {
                status { isOk() }
            }
        assertEquals("complete_n", lastMode)
        assertEquals(2, lastVariant)
        assertEquals(15, lastTargetStreets)
        assertEquals(listOf(TrackPoint(52.24, 21.02)), lastWaypoints)
    }

    @Test
    fun `saved routes endpoints handle unavailable database gracefully`() {
        mockMvc.get("/api/v1/routes/saved")
            .andExpect {
                status { isOk() }
                jsonPath("$.length()") { value(0) }
            }

        mockMvc.post("/api/v1/routes/saved") {
            contentType = MediaType.APPLICATION_JSON
            content = """{"name":"Test Loop","mode":"local","pointsJson":"[]"}"""
        }.andExpect {
            status { isServiceUnavailable() }
        }

        mockMvc.delete("/api/v1/routes/saved/1")
            .andExpect {
                status { isServiceUnavailable() }
            }
    }

    @Test
    fun `buildRoadTypeBreakdown orders by length and calculates percentages`() {
        val breakdown = stubService.buildRoadTypeBreakdown(
            mapOf(
                "footway" to 300.0,
                "residential" to 700.0
            )
        )
        assertEquals(2, breakdown.size)
        assertEquals("residential", breakdown[0].roadType)
        assertEquals(70, breakdown[0].pct)
        assertEquals(0.7, breakdown[0].lengthKm)
        assertEquals("footway", breakdown[1].roadType)
        assertEquals(30, breakdown[1].pct)
    }

    @Test
    fun `GET optimize forwards complete_radius and radiusMeters`() {
        mockMvc.get("/api/v1/routes/optimize?startLat=50.04&startLon=19.83&mode=complete_radius&radiusMeters=650")
            .andExpect {
                status { isOk() }
            }
        assertEquals("complete_radius", lastMode)
        assertEquals(650.0, lastRadiusMeters)
    }

    @Test
    fun `GET cities-near returns candidate cities near border`() {
        mockMvc.get("/api/v1/routes/cities-near?lat=50.01&lon=19.82&radiusM=300")
            .andExpect {
                status { isOk() }
                jsonPath("$[0].id") { value(1) }
                jsonPath("$[0].name") { value("Kraków") }
                jsonPath("$[1].id") { value(2) }
                jsonPath("$[1].name") { value("Skawina") }
            }
    }

    @Test
    fun `GET optimize forwards cityId for city_border`() {
        mockMvc.get("/api/v1/routes/optimize?startLat=50.01&startLon=19.82&mode=city_border&cityId=2")
            .andExpect {
                status { isOk() }
            }
        assertEquals("city_border", lastMode)
        assertEquals(2L, lastCityId)
    }
}
