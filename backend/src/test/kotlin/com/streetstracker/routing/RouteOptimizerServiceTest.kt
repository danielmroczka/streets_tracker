package com.streetstracker.routing

import com.fasterxml.jackson.databind.ObjectMapper
import com.streetstracker.gpx.TrackPoint
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.mockito.ArgumentCaptor
import org.mockito.ArgumentMatchers.any
import org.mockito.ArgumentMatchers.anyDouble
import org.mockito.ArgumentMatchers.anyList
import org.mockito.ArgumentMatchers.anyLong
import org.mockito.ArgumentMatchers.anyString
import org.mockito.Mockito.mock
import org.mockito.Mockito.verify
import org.mockito.Mockito.`when`
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.jdbc.core.RowMapper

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

    @Test
    fun `buildGraph splits segments at intermediate intersection vertices`() {
        val p0 = TrackPoint(52.23000, 21.01000)
        val pMid = TrackPoint(52.23100, 21.01000)
        val pEnd = TrackPoint(52.23200, 21.01000)
        val pCross = TrackPoint(52.23100, 21.01200)
        val segments = listOf(
            GraphSegment(1L, "Main Ave", 240.0, 0.0, listOf(p0, pMid, pEnd)),
            GraphSegment(2L, "Cross St", 160.0, 0.0, listOf(pMid, pCross))
        )

        val result = service.optimizeFromSegments(segments, 52.23000, 21.01000, 0.5, mode = "no_repeat")
        assertTrue(result.streetNames.contains("Main Ave"))
        assertTrue(result.streetNames.contains("Cross St"))
    }

    @Test
    fun `complete mode prioritizes finishing almost-completed street over starting new street`() {
        val pStart = TrackPoint(52.23000, 21.01000)
        val pAlmost = TrackPoint(52.23120, 21.01000)
        val pBrandNew = TrackPoint(52.23000, 21.01150)
        val segments = listOf(
            // Almost completed street (85% covered -> 15% remaining, nearCompletionBonus = 1000)
            GraphSegment(1L, "Almost Done St", 150.0, 0.85, listOf(pStart, pAlmost)),
            // Brand new street (0% covered, 150m -> newReward * 3 = 450)
            GraphSegment(2L, "Brand New St", 150.0, 0.0, listOf(pStart, pBrandNew))
        )

        val result = service.optimizeFromSegments(segments, 52.23000, 21.01000, 0.2, mode = "complete")
        assertEquals("Almost Done St", result.streetNames.first())
    }

    @Test
    fun `local mode fills nearby streets within ring before expanding outward`() {
        val pStart = TrackPoint(52.23000, 21.01000)
        val pRingA = TrackPoint(52.23100, 21.01000)
        val pRingB = TrackPoint(52.23100, 21.01120)
        val pFarOut = TrackPoint(52.23700, 21.01000)
        val segments = listOf(
            GraphSegment(1L, "Inner Ring A", 120.0, 0.0, listOf(pStart, pRingA)),
            GraphSegment(2L, "Inner Ring B", 100.0, 0.0, listOf(pRingA, pRingB)),
            GraphSegment(3L, "Far Arterial", 800.0, 0.0, listOf(pStart, pFarOut))
        )

        val result = service.optimizeFromSegments(segments, 52.23000, 21.01000, 0.25, mode = "local")
        assertTrue(result.streetNames.contains("Inner Ring A"))
        assertTrue(result.streetNames.contains("Inner Ring B"))
        assertTrue(!result.streetNames.contains("Far Arterial"))
    }

    @Test
    fun `no_repeat mode avoids already-walked segments when unwalked path exists`() {
        val pStart = TrackPoint(52.23000, 21.01000)
        val pWalked = TrackPoint(52.23100, 21.01000)
        val pGoal = TrackPoint(52.23200, 21.01000)
        val pAlt = TrackPoint(52.23100, 21.01200)
        val segments = listOf(
            GraphSegment(1L, "Walked Shortcut 1", 110.0, 1.0, listOf(pStart, pWalked)),
            GraphSegment(2L, "Walked Shortcut 2", 110.0, 1.0, listOf(pWalked, pGoal)),
            GraphSegment(3L, "Fresh Detour 1", 180.0, 0.0, listOf(pStart, pAlt)),
            GraphSegment(4L, "Fresh Detour 2", 180.0, 0.0, listOf(pAlt, pGoal))
        )

        val result = service.optimizeFromSegments(
            segments = segments,
            startLat = 52.23000,
            startLon = 21.01000,
            targetKm = 0.4,
            endLat = 52.23200,
            endLon = 21.01000,
            mode = "no_repeat"
        )
        assertEquals(0.0, result.repetitionKm)
        assertTrue(result.streetNames.contains("Fresh Detour 1"))
        assertTrue(result.streetNames.contains("Fresh Detour 2"))
    }

    @Test
    fun `local mode longer target extends shorter target route by completing inner core first`() {
        val p0 = TrackPoint(52.23000, 21.01000)
        val p1 = TrackPoint(52.23080, 21.01000)
        val p2 = TrackPoint(52.23080, 21.01100)
        val p3 = TrackPoint(52.23000, 21.01100)
        val p4 = TrackPoint(52.23250, 21.01000)
        val p5 = TrackPoint(52.23250, 21.01250)
        val p6 = TrackPoint(52.23000, 21.01250)
        val segments = listOf(
            GraphSegment(1L, "Core North", 90.0, 0.0, listOf(p0, p1)),
            GraphSegment(2L, "Core East", 70.0, 0.0, listOf(p1, p2)),
            GraphSegment(3L, "Core South", 90.0, 0.0, listOf(p2, p3)),
            GraphSegment(4L, "Core West", 70.0, 0.0, listOf(p3, p0)),
            GraphSegment(5L, "Outer North", 190.0, 0.0, listOf(p1, p4)),
            GraphSegment(6L, "Outer East", 200.0, 0.0, listOf(p4, p5)),
            GraphSegment(7L, "Outer South", 280.0, 0.0, listOf(p5, p6)),
            GraphSegment(8L, "Outer Connector", 150.0, 0.0, listOf(p6, p3))
        )

        val shortRoute = service.optimizeFromSegments(segments, 52.23000, 21.01000, 0.30, mode = "local")
        val longRoute = service.optimizeFromSegments(segments, 52.23000, 21.01000, 1.00, mode = "local")

        assertTrue(shortRoute.streetNames.isNotEmpty())
        assertTrue(longRoute.streetNames.size > shortRoute.streetNames.size)
        assertEquals(
            shortRoute.streetNames,
            longRoute.streetNames.take(shortRoute.streetNames.size)
        )
    }

    @Test
    fun `optimizeRoute orders spatial segment query nearest to start point`() {
        val jdbc = mock(JdbcTemplate::class.java)
        `when`(
            jdbc.query(
                anyString(),
                any<RowMapper<GraphSegment>>(),
                anyLong(),
                anyDouble(), anyDouble(), anyDouble(), anyDouble(),
                anyDouble(), anyDouble(), anyDouble(), anyDouble(), anyDouble()
            )
        ).thenReturn(emptyList())

        val mockService = RouteOptimizerService(jdbc, ObjectMapper())
        mockService.optimizeRoute(52.24389, 20.96684, 15.0, mode = "local", userId = 42L)

        val sqlCaptor = ArgumentCaptor.forClass(String::class.java)
        verify(jdbc).query(
            sqlCaptor.capture(),
            any<RowMapper<GraphSegment>>(),
            org.mockito.ArgumentMatchers.eq(42L),
            anyDouble(), anyDouble(), anyDouble(), anyDouble(),
            anyDouble(), anyDouble(), anyDouble(), anyDouble(), anyDouble()
        )
        assertTrue(sqlCaptor.value.contains("AND sc.user_id = ?"))
        assertTrue(sqlCaptor.value.contains("ss.geom && ST_MakeEnvelope(?, ?, ?, ?, 4326)"))
        assertTrue(sqlCaptor.value.contains("ORDER BY ss.geom <-> ST_SetSRID(ST_MakePoint(?, ?), 4326)"))
        assertTrue(sqlCaptor.value.contains("LIMIT 12000"))
    }

    @Test
    fun `optimizeFromSegments handles all five modes cleanly`() {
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

        for (mode in listOf("complete", "local", "no_repeat")) {
            val res = service.optimizeFromSegments(
                segments = segments,
                startLat = 52.23000,
                startLon = 21.01000,
                targetKm = 0.8,
                mode = mode
            )
            assertTrue(res.totalDistanceKm > 0.0, "Mode $mode should produce non-empty route")
            assertTrue(res.newCoverageKm > 0.0, "Mode $mode should cover new streets")
        }

        val p2p = service.optimizeFromSegments(
            segments = segments,
            startLat = 52.23000,
            startLon = 21.01000,
            targetKm = 0.5,
            endLat = 52.23200,
            endLon = 21.01200,
            mode = "point_to_point"
        )
        assertEquals(p0, p2p.points.first())
        assertEquals(p2, p2p.points.last())

        val completeN = service.optimizeFromSegments(
            segments = segments,
            startLat = 52.23000,
            startLon = 21.01000,
            targetKm = 0.2,
            mode = "complete_n",
            targetStreets = 2
        )
        assertTrue(completeN.streetNames.size >= 2, "complete_n should cover at least targetStreets")
    }

    @Test
    fun `complete_n completes N streets on a multi-street grid without excessive repetition`() {
        val segments = mutableListOf<GraphSegment>()
        var segId = 1L
        val cols = 6
        val rows = 5
        for (r in 0 until rows) {
            for (c in 0 until cols - 1) {
                val pA = TrackPoint(52.230 + r * 0.001, 21.010 + c * 0.0015)
                val pB = TrackPoint(52.230 + r * 0.001, 21.010 + (c + 1) * 0.0015)
                segments.add(GraphSegment(segId++, "H_${r}_$c", 110.0, 0.0, listOf(pA, pB)))
            }
        }
        for (r in 0 until rows - 1) {
            for (c in 0 until cols) {
                val pA = TrackPoint(52.230 + r * 0.001, 21.010 + c * 0.0015)
                val pB = TrackPoint(52.230 + (r + 1) * 0.001, 21.010 + c * 0.0015)
                segments.add(GraphSegment(segId++, "V_${r}_$c", 110.0, 0.0, listOf(pA, pB)))
            }
        }

        val res = service.optimizeFromSegments(
            segments = segments,
            startLat = 52.230,
            startLon = 21.010,
            targetKm = 1.0,
            mode = "complete_n",
            targetStreets = 20
        )

        assertTrue(res.completedStreets.size >= 20, "Expected >= 20 completed streets, got ${res.completedStreets.size}")
        assertTrue(res.newCoverageRatio >= 0.4, "Expected reasonable new coverage ratio, got ${res.newCoverageRatio}")
    }

    @Test
    fun `complete_city completes all remaining streets in the city grid`() {
        val segments = mutableListOf<GraphSegment>()
        var segId = 1L
        val cols = 6
        val rows = 5
        for (r in 0 until rows) {
            for (c in 0 until cols - 1) {
                val pA = TrackPoint(52.230 + r * 0.001, 21.010 + c * 0.0015)
                val pB = TrackPoint(52.230 + r * 0.001, 21.010 + (c + 1) * 0.0015)
                segments.add(GraphSegment(segId++, "H_${r}_$c", 110.0, 0.0, listOf(pA, pB)))
            }
        }
        for (r in 0 until rows - 1) {
            for (c in 0 until cols) {
                val pA = TrackPoint(52.230 + r * 0.001, 21.010 + c * 0.0015)
                val pB = TrackPoint(52.230 + (r + 1) * 0.001, 21.010 + c * 0.0015)
                segments.add(GraphSegment(segId++, "V_${r}_$c", 110.0, 0.0, listOf(pA, pB)))
            }
        }

        val res = service.optimizeFromSegments(
            segments = segments,
            startLat = 52.230,
            startLon = 21.010,
            targetKm = 1.0,
            mode = "complete_city",
            targetStreets = 24
        )

        assertTrue(res.completedStreets.size >= 20, "Expected >= 20 completed streets, got ${res.completedStreets.size}")
        assertTrue(res.totalDistanceKm > 0.0)
    }

    @Test
    fun `all six routing modes satisfy their core invariants on a mixed grid`() {
        val segments = mutableListOf<GraphSegment>()
        var segId = 1L
        val cols = 5
        val rows = 5
        for (r in 0 until rows) {
            for (c in 0 until cols - 1) {
                val pA = TrackPoint(52.230 + r * 0.001, 21.010 + c * 0.0015)
                val pB = TrackPoint(52.230 + r * 0.001, 21.010 + (c + 1) * 0.0015)
                val cov = if (r == 0 && c == 0) 0.85 else 0.0
                segments.add(GraphSegment(segId++, "H_${r}_$c", 110.0, cov, listOf(pA, pB)))
            }
        }
        for (r in 0 until rows - 1) {
            for (c in 0 until cols) {
                val pA = TrackPoint(52.230 + r * 0.001, 21.010 + c * 0.0015)
                val pB = TrackPoint(52.230 + (r + 1) * 0.001, 21.010 + c * 0.0015)
                segments.add(GraphSegment(segId++, "V_${r}_$c", 110.0, 0.0, listOf(pA, pB)))
            }
        }

        val startLat = 52.230
        val startLon = 21.010
        val endLat = 52.234
        val endLon = 21.016

        val maxComp = service.optimizeFromSegments(segments, startLat, startLon, 2.0, mode = "complete")
        assertTrue(maxComp.totalDistanceKm > 0.0 && maxComp.newCoverageKm > 0.0)

        val local = service.optimizeFromSegments(segments, startLat, startLon, 2.0, mode = "local")
        assertTrue(local.totalDistanceKm > 0.0 && local.newCoverageKm > 0.0)

        val noRepeat = service.optimizeFromSegments(segments, startLat, startLon, 2.0, mode = "no_repeat")
        assertTrue(noRepeat.totalDistanceKm > 0.0 && noRepeat.newCoverageRatio >= 0.5)

        val p2p = service.optimizeFromSegments(segments, startLat, startLon, 1.5, endLat = endLat, endLon = endLon, mode = "point_to_point")
        assertTrue(p2p.totalDistanceKm > 0.0 && p2p.points.size >= 2)

        val compN = service.optimizeFromSegments(segments, startLat, startLon, 1.0, mode = "complete_n", targetStreets = 10)
        assertTrue(compN.completedStreets.size >= 8)

        val compCity = service.optimizeFromSegments(segments, startLat, startLon, 1.0, mode = "complete_city", targetStreets = 25)
        assertTrue(compCity.completedStreets.size >= 8)
    }

    @Test
    fun `local mode avoids bouncing on already-covered inner edges and explores uncovered streets`() {
        val pStart = TrackPoint(52.23000, 21.01000)
        val pCovered1 = TrackPoint(52.23080, 21.01000)
        val pCovered2 = TrackPoint(52.23080, 21.01080)
        val pFresh = TrackPoint(52.23160, 21.01080)
        val segments = listOf(
            GraphSegment(1L, "Covered A", 90.0, 1.0, listOf(pStart, pCovered1)),
            GraphSegment(2L, "Covered B", 70.0, 1.0, listOf(pCovered1, pCovered2)),
            GraphSegment(3L, "Fresh Target", 100.0, 0.0, listOf(pCovered2, pFresh))
        )

        val result = service.optimizeFromSegments(
            segments = segments,
            startLat = 52.23000,
            startLon = 21.01000,
            targetKm = 2.0,
            mode = "local"
        )

        assertTrue(result.streetNames.contains("Fresh Target"), "Expected local mode to reach Fresh Target instead of bouncing")
        assertTrue(result.newCoverageKm > 0.0, "Expected non-zero new coverage")
        assertTrue(result.totalDistanceKm <= 0.5, "Expected local mode to stop once no uncovered work remains instead of looping to 2 km, got ${result.totalDistanceKm}")
    }

    @Test
    fun `no_repeat mode diverges from complete mode when partially-covered shortcut exists`() {
        val pStart = TrackPoint(52.23000, 21.01000)
        val pMidA = TrackPoint(52.23100, 21.01000)
        val pMidB = TrackPoint(52.23000, 21.01150)
        val segments = listOf(
            // High coverage ratio triggers nearCompletionBonus in complete mode, penalized in no_repeat
            GraphSegment(1L, "Almost Done St", 150.0, 0.85, listOf(pStart, pMidA)),
            GraphSegment(2L, "Brand New St", 150.0, 0.0, listOf(pStart, pMidB))
        )

        val completeRes = service.optimizeFromSegments(segments, 52.23000, 21.01000, 0.2, mode = "complete")
        val noRepeatRes = service.optimizeFromSegments(segments, 52.23000, 21.01000, 0.2, mode = "no_repeat")

        assertEquals("Almost Done St", completeRes.streetNames.first())
        assertEquals("Brand New St", noRepeatRes.streetNames.first())
        assertEquals(0.0, noRepeatRes.repetitionKm)
    }

    @Test
    fun `split OSM segments are tracked per sub-edge so remaining blocks count as new coverage`() {
        val p0 = TrackPoint(52.23000, 21.01000)
        val pMid = TrackPoint(52.23100, 21.01000)
        val pEnd = TrackPoint(52.23200, 21.01000)
        val pSide = TrackPoint(52.23100, 21.01100)
        val segments = listOf(
            // Single OSM segment split at pMid by Side St
            GraphSegment(1L, "Long Ave", 220.0, 0.0, listOf(p0, pMid, pEnd)),
            GraphSegment(2L, "Side St", 80.0, 0.0, listOf(pMid, pSide))
        )

        val res = service.optimizeFromSegments(
            segments = segments,
            startLat = 52.23000,
            startLon = 21.01000,
            targetKm = 0.5,
            endLat = 52.23200,
            endLon = 21.01000,
            mode = "point_to_point"
        )

        assertTrue(res.newCoverageKm >= 0.2, "Both sub-edges of split segment should count as new coverage, got ${res.newCoverageKm}")
        assertEquals(0.0, res.repetitionKm, "No sub-edge was walked twice, repetition should be 0.0")
        assertTrue(res.completedStreets.contains("Long Ave"))
    }

    @Test
    fun `complete_n marks previously partially-covered street as completed and ignores unfinished partial street`() {
        val p0 = TrackPoint(52.23000, 21.01000)
        val p1 = TrackPoint(52.23100, 21.01000)
        val p2 = TrackPoint(52.23200, 21.01000)
        val p3 = TrackPoint(52.23300, 21.01000)
        val p4 = TrackPoint(52.23400, 21.01000)
        val segments = listOf(
            // Street A: 80% pre-covered (segment 1) + 20% uncovered (segment 2)
            GraphSegment(1L, "Nearly Done Ave", 400.0, 1.0, listOf(p0, p1)),
            GraphSegment(2L, "Nearly Done Ave", 100.0, 0.0, listOf(p1, p2)),
            // Street B: 2 long unwalked segments — walking only one leaves it at ~50%
            GraphSegment(3L, "Long Unfinished St", 150.0, 0.0, listOf(p2, p3)),
            GraphSegment(4L, "Long Unfinished St", 150.0, 0.0, listOf(p3, p4))
        )

        val res = service.optimizeFromSegments(
            segments = segments,
            startLat = 52.23000,
            startLon = 21.01000,
            targetKm = 0.5,
            endLat = 52.23200,
            endLon = 21.01000,
            mode = "point_to_point"
        )

        assertTrue(res.completedStreets.contains("Nearly Done Ave"), "Previously 80% street finished by route should be completed")
        assertTrue(!res.completedStreets.contains("Long Unfinished St"))
    }

    @Test
    fun `optimizeFromSegments streams chunks and honors cancellation`() {
        val segments = mutableListOf<GraphSegment>()
        var segId = 1L
        val cols = 6
        val rows = 6
        for (r in 0 until rows) {
            for (c in 0 until cols - 1) {
                val pA = TrackPoint(52.230 + r * 0.001, 21.010 + c * 0.0015)
                val pB = TrackPoint(52.230 + r * 0.001, 21.010 + (c + 1) * 0.0015)
                segments.add(GraphSegment(segId++, "H_${r}_$c", 110.0, 0.0, listOf(pA, pB)))
            }
        }
        for (r in 0 until rows - 1) {
            for (c in 0 until cols) {
                val pA = TrackPoint(52.230 + r * 0.001, 21.010 + c * 0.0015)
                val pB = TrackPoint(52.230 + (r + 1) * 0.001, 21.010 + c * 0.0015)
                segments.add(GraphSegment(segId++, "V_${r}_$c", 110.0, 0.0, listOf(pA, pB)))
            }
        }

        val chunks = mutableListOf<List<RouteSegmentDto>>()
        val full = service.optimizeFromSegments(
            segments = segments,
            startLat = 52.230,
            startLon = 21.010,
            targetKm = 1.0,
            mode = "complete_n",
            targetStreets = 50,
            onChunk = { chunks.add(it) }
        )
        assertTrue(chunks.isNotEmpty(), "Expected at least one streamed chunk")
        assertEquals(full.segments.size, chunks.sumOf { it.size })

        val cancelled = service.optimizeFromSegments(
            segments = segments,
            startLat = 52.230,
            startLon = 21.010,
            targetKm = 1.0,
            mode = "complete_n",
            targetStreets = 50,
            isCancelled = { true }
        )
        assertEquals(0.0, cancelled.totalDistanceKm)
        assertTrue(cancelled.points.isEmpty())
    }

    @Test
    fun `evaluateRoute uses parameterized SQL placeholders`() {
        val jdbc = mock(JdbcTemplate::class.java)
        val mockService = RouteOptimizerService(jdbc, ObjectMapper())

        mockService.evaluateRoute(listOf(TrackPoint(52.23, 21.01), TrackPoint(52.24, 21.02)), userId = 7L)

        val sqlCaptor = ArgumentCaptor.forClass(String::class.java)
        verify(jdbc).query(
            sqlCaptor.capture(),
            any<org.springframework.jdbc.core.RowCallbackHandler>(),
            org.mockito.ArgumentMatchers.eq(7L),
            anyString(),
            anyString()
        )
        assertTrue(sqlCaptor.value.contains("AND sc.user_id = ?"))
        assertTrue(sqlCaptor.value.contains("ST_GeomFromText(?, 4326)"))
        assertTrue(!sqlCaptor.value.contains("52.23"))
    }

    @Test
    fun `complete_city completes near-done streets and never draws straight-line links when Valhalla is unavailable`() {
        val segments = listOf(
            // Island 1 near start
            GraphSegment(1L, "Near St", 200.0, 0.0, listOf(TrackPoint(50.030, 19.820), TrackPoint(50.032, 19.820))),
            GraphSegment(2L, "Almost Done St", 150.0, 0.992, listOf(TrackPoint(50.032, 19.820), TrackPoint(50.0335, 19.820))),
            // Island 2 disconnected and > 10 km away from start
            GraphSegment(3L, "Far Island St", 250.0, 0.0, listOf(TrackPoint(50.140, 19.990), TrackPoint(50.142, 19.990)))
        )

        val result = service.optimizeFromSegments(
            segments = segments,
            startLat = 50.030,
            startLon = 19.820,
            targetKm = 1.0,
            mode = "complete_city"
        )

        assertTrue(result.completedStreets.contains("Near St"), "Near St missing: ${result.completedStreets}")
        assertTrue(result.completedStreets.contains("Almost Done St"), "Almost Done St (0.992) missing: ${result.completedStreets}")
        assertTrue(!result.completedStreets.contains("Far Island St"), "Should not jump to disconnected island")
        assertTrue(result.points.none { it.lat >= 50.10 }, "Route must never contain jump links to far island")
        assertTrue(result.warnings.any { it.contains("no jump links added") })
    }

    @Test
    fun `complete_city stays inside connected street graph even when Valhalla is present`() {
        val valhalla = mock(com.streetstracker.coverage.ValhallaMapMatchingService::class.java)
        `when`(valhalla.hasTilesAt(anyDouble(), anyDouble())).thenReturn(true)
        `when`(valhalla.routePedestrian(anyList())).thenReturn(
            listOf(TrackPoint(50.032, 19.820), TrackPoint(50.045, 19.830))
        )

        val valhallaService = RouteOptimizerService(
            jdbcTemplate = JdbcTemplate(),
            objectMapper = ObjectMapper(),
            valhallaMapMatchingService = valhalla
        )
        val segments = listOf(
            GraphSegment(1L, "Island A", 200.0, 0.0, listOf(TrackPoint(50.030, 19.820), TrackPoint(50.032, 19.820))),
            GraphSegment(2L, "Island B", 200.0, 0.0, listOf(TrackPoint(50.045, 19.830), TrackPoint(50.047, 19.830)))
        )

        val result = valhallaService.optimizeFromSegments(
            segments = segments,
            startLat = 50.030,
            startLon = 19.820,
            targetKm = 1.0,
            mode = "complete_city"
        )

        assertEquals(listOf("Island A"), result.completedStreets)
        assertTrue(result.points.none { it.lat >= 50.040 }, "Must not insert disconnected-island jump connectors")
        assertTrue(result.warnings.any { it.contains("no jump links added") })
        assertTrue(result.warnings.any { it.contains("Import connectors") })
    }

    @Test
    fun `complete_city uses routing_connectors to reach otherwise disconnected street without counting them`() {
        val segments = listOf(
            GraphSegment(1L, "Island A", 200.0, 0.0, listOf(TrackPoint(50.030, 19.820), TrackPoint(50.032, 19.820)), "residential"),
            // Negative-ID traversal-only unnamed service connector joining Island A and Island B
            GraphSegment(-10L, "", 1400.0, 1.0, listOf(TrackPoint(50.032, 19.820), TrackPoint(50.045, 19.820)), "service"),
            GraphSegment(2L, "Island B", 200.0, 0.0, listOf(TrackPoint(50.045, 19.820), TrackPoint(50.047, 19.820)), "residential")
        )

        val result = service.optimizeFromSegments(
            segments = segments,
            startLat = 50.030,
            startLon = 19.820,
            targetKm = 1.0,
            mode = "complete_city"
        )

        assertTrue(result.completedStreets.containsAll(listOf("Island A", "Island B")), "Got: ${result.completedStreets}")
        assertEquals(2, result.completedStreets.size, "Connector must not be counted as a completed street")
        assertTrue(result.warnings.isEmpty(), "Expected no warnings when connected via routing_connectors, got: ${result.warnings}")
    }
}
