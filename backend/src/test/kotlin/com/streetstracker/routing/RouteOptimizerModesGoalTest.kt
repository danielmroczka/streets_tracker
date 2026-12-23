package com.streetstracker.routing

import com.fasterxml.jackson.module.kotlin.jacksonObjectMapper
import com.streetstracker.gpx.TrackPoint
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.mockito.Mockito.mock
import org.springframework.jdbc.core.JdbcTemplate

/**
 * Verifies that every route optimization mode achieves its intended goal on a
 * deterministic multi-cluster street network (including bridges and dead ends).
 */
class RouteOptimizerModesGoalTest {

    private val optimizer = RouteOptimizerService(
        jdbcTemplate = mock(JdbcTemplate::class.java),
        objectMapper = jacksonObjectMapper(),
        runtimeConfigService = null,
        routeLearningService = null
    )

    private fun seg(
        id: Long,
        name: String,
        lat1: Double,
        lon1: Double,
        lat2: Double,
        lon2: Double,
        lengthM: Double = 200.0,
        coveredRatio: Double = 0.0
    ): GraphSegment = GraphSegment(
        id = id,
        streetName = name,
        lengthM = lengthM,
        coveredRatio = coveredRatio,
        points = listOf(TrackPoint(lat1, lon1), TrackPoint(lat2, lon2)),
        highway = "residential"
    )

    /**
     * Two clusters connected by an already-walked bridge street ("Bridge"):
     * - West cluster: PartialA (50% covered), NewB (0%), NewC (0%), DeadEndD (0% dead-end)
     * - East cluster: NewE (0%), NewF (0%)
     */
    private fun buildMultiClusterNetwork(): List<GraphSegment> = listOf(
        seg(1, "PartialA", 50.000, 19.000, 50.000, 19.002, lengthM = 150.0, coveredRatio = 0.5),
        seg(2, "NewB",     50.000, 19.002, 50.002, 19.002, lengthM = 220.0, coveredRatio = 0.0),
        seg(3, "NewC",     50.002, 19.002, 50.002, 19.000, lengthM = 150.0, coveredRatio = 0.0),
        seg(4, "DeadEndD", 50.002, 19.000, 50.004, 19.000, lengthM = 220.0, coveredRatio = 0.0),
        // Already walked bridge connecting west cluster to east cluster
        seg(5, "Bridge",   50.000, 19.002, 50.000, 19.006, lengthM = 280.0, coveredRatio = 1.0),
        // East cluster beyond the bridge
        seg(6, "NewE",     50.000, 19.006, 50.002, 19.006, lengthM = 220.0, coveredRatio = 0.0),
        seg(7, "NewF",     50.002, 19.006, 50.002, 19.008, lengthM = 150.0, coveredRatio = 0.0)
    )

    @Test
    fun `complete_n crosses already-walked bridge to complete target streets`() {
        val result = optimizer.optimizeFromSegments(
            segments = buildMultiClusterNetwork(),
            startLat = 50.000,
            startLon = 19.000,
            targetKm = 5.0,
            mode = "complete_n",
            targetStreets = 5
        )
        assertTrue(result.completedStreets.size >= 5, "Expected >= 5 completed streets, got ${result.completedStreets}")
        assertTrue(result.newCoverageKm > 0.5, "Expected substantial new coverage, got ${result.newCoverageKm} km")
    }

    @Test
    fun `complete_radius finishes all reachable uncovered streets across bridge`() {
        val result = optimizer.optimizeFromSegments(
            segments = buildMultiClusterNetwork(),
            startLat = 50.000,
            startLon = 19.000,
            targetKm = 5.0,
            mode = "complete_radius",
            targetStreets = 6
        )
        assertTrue(result.completedStreets.size >= 6, "Expected all 6 uncovered streets completed, got ${result.completedStreets}")
        assertTrue(result.totalDistanceKm > result.newCoverageKm, "Route should include bridge/return traversal")
    }

    @Test
    fun `complete mode produces positive new coverage and respects targetKm`() {
        val result = optimizer.optimizeFromSegments(
            segments = buildMultiClusterNetwork(),
            startLat = 50.000,
            startLon = 19.000,
            targetKm = 1.0,
            mode = "complete"
        )
        assertTrue(result.newCoverageKm > 0.2, "Expected positive new coverage in complete mode")
        assertTrue(result.totalDistanceKm <= 2.5, "Expected reasonable route length near targetKm, got ${result.totalDistanceKm}")
    }

    @Test
    fun `nearest mode covers nearby streets starting from start point`() {
        val result = optimizer.optimizeFromSegments(
            segments = buildMultiClusterNetwork(),
            startLat = 50.000,
            startLon = 19.000,
            targetKm = 1.0,
            mode = "nearest"
        )
        assertTrue(result.newCoverageKm > 0.2, "Expected positive new coverage in nearest mode")
        assertTrue(result.completedStreets.isNotEmpty(), "Expected at least 1 completed street in nearest mode")
    }

    @Test
    fun `max_new mode maximizes new coverage ratio`() {
        val result = optimizer.optimizeFromSegments(
            segments = buildMultiClusterNetwork(),
            startLat = 50.000,
            startLon = 19.000,
            targetKm = 1.2,
            mode = "max_new"
        )
        assertTrue(result.newCoverageKm > 0.4, "Expected high new coverage in max_new mode, got ${result.newCoverageKm}")
        assertTrue(result.newCoverageRatio > 0.4, "Expected high newCoverageRatio, got ${result.newCoverageRatio}")
    }

    @Test
    fun `complete_city finishes all reachable uncovered streets across the entire network`() {
        val result = optimizer.optimizeFromSegments(
            segments = buildMultiClusterNetwork(),
            startLat = 50.000,
            startLon = 19.000,
            targetKm = 5.0,
            mode = "complete_city",
            targetStreets = 6
        )
        assertTrue(result.completedStreets.size >= 6, "Expected all 6 uncovered streets completed in complete_city, got ${result.completedStreets}")
        assertTrue(result.newCoverageKm > 0.8, "Expected substantial new coverage in complete_city, got ${result.newCoverageKm} km")
    }

    @Test
    fun `city_border returns empty route safely when no city boundary exists`() {
        val result = optimizer.optimizeRoute(
            startLat = 50.000,
            startLon = 19.000,
            targetKm = 5.0,
            mode = "city_border"
        )
        assertTrue(result.points.isEmpty(), "Expected empty route when no city boundary is found")
        assertTrue(result.totalDistanceKm == 0.0, "Expected 0.0 km when no city boundary is found")
    }
}
