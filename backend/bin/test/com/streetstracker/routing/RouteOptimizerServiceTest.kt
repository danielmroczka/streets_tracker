package com.streetstracker.routing

import com.fasterxml.jackson.databind.ObjectMapper
import com.streetstracker.gpx.TrackPoint
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.springframework.jdbc.core.JdbcTemplate

class RouteOptimizerServiceTest {

    private val service = RouteOptimizerService(
        jdbcTemplate = JdbcTemplate(),
        objectMapper = ObjectMapper()
    )

    @Test
    fun `optimizeFromSegments returns empty route when no segments exist`() {
        val result = service.optimizeFromSegments(
            segments = emptyList(),
            startLat = 52.23,
            startLon = 21.01,
            targetKm = 3.0
        )

        assertEquals(0.0, result.totalDistanceKm)
        assertTrue(result.points.isEmpty())
        assertTrue(result.streetNames.isEmpty())
    }

    @Test
    fun `optimizeFromSegments prefers unwalked loop over already walked loop`() {
        // Two loops sharing start node (52.23000, 21.01000):
        // North loop: unwalked (coveredRatio = 0.0)
        // South loop: already walked (coveredRatio = 1.0)
        val pStart = TrackPoint(52.23000, 21.01000)
        val pN1 = TrackPoint(52.23200, 21.01000)
        val pN2 = TrackPoint(52.23200, 21.01200)
        val pS1 = TrackPoint(52.22800, 21.01000)
        val pS2 = TrackPoint(52.22800, 21.01200)

        val segments = listOf(
            GraphSegment(1L, "Unwalked St A", 250.0, 0.0, listOf(pStart, pN1)),
            GraphSegment(2L, "Unwalked St B", 250.0, 0.0, listOf(pN1, pN2)),
            GraphSegment(3L, "Unwalked St C", 350.0, 0.0, listOf(pN2, pStart)),
            GraphSegment(4L, "Walked St A", 250.0, 1.0, listOf(pStart, pS1)),
            GraphSegment(5L, "Walked St B", 250.0, 1.0, listOf(pS1, pS2)),
            GraphSegment(6L, "Walked St C", 350.0, 1.0, listOf(pS2, pStart))
        )

        val result = service.optimizeFromSegments(
            segments = segments,
            startLat = 52.23000,
            startLon = 21.01000,
            targetKm = 0.9
        )

        assertTrue(result.totalDistanceKm > 0.0)
        assertTrue(result.newCoverageKm > 0.0)
        assertTrue(result.streetNames.any { it.startsWith("Unwalked") })
        assertEquals(result.points.first(), result.points.last())
    }

    @Test
    fun `optimizeFromSegments supports point-to-point route`() {
        val p0 = TrackPoint(52.23000, 21.01000)
        val p1 = TrackPoint(52.23100, 21.01000)
        val p2 = TrackPoint(52.23200, 21.01000)

        val segments = listOf(
            GraphSegment(10L, "First Ave", 120.0, 0.0, listOf(p0, p1)),
            GraphSegment(11L, "Second Ave", 120.0, 0.0, listOf(p1, p2))
        )

        val result = service.optimizeFromSegments(
            segments = segments,
            startLat = 52.23000,
            startLon = 21.01000,
            targetKm = 1.0,
            endLat = 52.23200,
            endLon = 21.01000
        )

        assertTrue(result.totalDistanceKm >= 0.2)
        assertEquals(p0, result.points.first())
        assertEquals(p2, result.points.last())
        assertEquals(listOf("First Ave", "Second Ave"), result.streetNames)
    }

    @Test
    fun `optimizeFromSegments avoids backtracking when alternative return path exists`() {
        val p0 = TrackPoint(52.23000, 21.01000)
        val p1 = TrackPoint(52.23200, 21.01000)
        val p2 = TrackPoint(52.23200, 21.01200)
        val p3 = TrackPoint(52.23000, 21.01200)

        val segments = listOf(
            GraphSegment(1L, "North St", 220.0, 0.0, listOf(p0, p1)),
            GraphSegment(2L, "East St", 150.0, 0.0, listOf(p1, p2)),
            GraphSegment(3L, "South St", 220.0, 0.0, listOf(p2, p3)),
            GraphSegment(4L, "West St", 150.0, 0.0, listOf(p3, p0))
        )

        val result = service.optimizeFromSegments(
            segments = segments,
            startLat = 52.23000,
            startLon = 21.01000,
            targetKm = 0.8
        )

        assertTrue(result.totalDistanceKm <= 0.85)
        assertEquals(0.0, result.repetitionKm)
        assertEquals(4, result.streetNames.size)
    }

    @Test
    fun `optimizeFromSegments supports local and no_repeat modes`() {
        val p0 = TrackPoint(52.23000, 21.01000)
        val p1 = TrackPoint(52.23100, 21.01000)
        val p2 = TrackPoint(52.23200, 21.01000)
        val segments = listOf(
            GraphSegment(1L, "Local A", 120.0, 0.0, listOf(p0, p1)),
            GraphSegment(2L, "Local B", 120.0, 0.0, listOf(p1, p2))
        )

        val localRes = service.optimizeFromSegments(segments, 52.23000, 21.01000, 0.5, mode = "local")
        val noRepeatRes = service.optimizeFromSegments(segments, 52.23000, 21.01000, 0.5, mode = "no_repeat")
        assertTrue(localRes.totalDistanceKm > 0.0)
        assertTrue(noRepeatRes.totalDistanceKm > 0.0)
        assertEquals(0.0, noRepeatRes.repetitionKm)
    }

    @Test
    fun `local mode prefers finishing nearby street before going far away`() {
        val pStart = TrackPoint(52.23000, 21.01000)
        val pNear = TrackPoint(52.23100, 21.01000)
        val pFar = TrackPoint(52.23800, 21.01000)
        val segments = listOf(
            GraphSegment(1L, "Near St", 120.0, 0.0, listOf(pStart, pNear)),
            GraphSegment(2L, "Far St", 900.0, 0.0, listOf(pStart, pFar))
        )

        val localRes = service.optimizeFromSegments(segments, 52.23000, 21.01000, 0.3, mode = "local")
        assertEquals("Near St", localRes.streetNames.first())
    }
}
