package com.streetstracker.api

import com.fasterxml.jackson.databind.ObjectMapper
import com.streetstracker.gpx.TrackPoint
import com.streetstracker.routing.OptimalRouteDto
import com.streetstracker.routing.RouteOptimizerService
import org.junit.jupiter.api.Test
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.test.web.servlet.get
import org.springframework.test.web.servlet.setup.MockMvcBuilders

class RouteControllerTest {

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
            targetStreets: Int?
        ): OptimalRouteDto = OptimalRouteDto(
            totalDistanceKm = 4.8,
            newCoverageKm = 3.9,
            repetitionKm = 0.9,
            newCoverageRatio = 0.812,
            streetNames = listOf("Marszałkowska", "Królewska"),
            points = listOf(TrackPoint(52.23, 21.01), TrackPoint(52.235, 21.015))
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
}
