package com.streetstracker.routing

import com.streetstracker.gpx.TrackPoint
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class RouteModeStrategyTest {

    private fun edge(
        id: Long,
        streetName: String = "Test St",
        lengthM: Double = 100.0,
        coveredRatio: Double = 0.0
    ) = GraphEdge(
        segmentId = id,
        streetName = streetName,
        from = "a",
        to = "b",
        lengthM = lengthM,
        coveredRatio = coveredRatio,
        points = listOf(TrackPoint(50.0, 19.0), TrackPoint(50.001, 19.0))
    )

    private fun ctx(
        e: GraphEdge,
        alreadyInRoute: Boolean = false,
        lastStreetName: String? = null,
        streetCurrentRatio: Double = 0.0,
        streetRemainingUncoveredM: Double = e.uncoveredLengthM
    ) = EdgeScoringContext(
        edge = e,
        dStart = 100.0,
        localRingM = 200.0,
        alreadyInRoute = alreadyInRoute,
        lastStreetName = lastStreetName,
        currentDistM = 0.0,
        nextDist = e.lengthM,
        effectiveMaxBudgetM = 5250.0,
        hasExplicitEnd = false,
        currentKey = "a",
        startKey = "a",
        returnDist = 0.0,
        distToTarget = emptyMap(),
        streetTotalUncovered = mapOf(e.streetName to streetRemainingUncoveredM),
        longStreetThreshold = 500.0,
        rng = null,
        streetRemainingUncoveredM = streetRemainingUncoveredM,
        streetCurrentRatio = streetCurrentRatio
    )

    @Test
    fun `MinRepeatStrategy strongly prefers fresh unwalked edge over already-covered edge`() {
        val strategy = RouteModeStrategies.resolve("no_repeat")
        val fresh = edge(1, lengthM = 120.0, coveredRatio = 0.0)
        val covered = edge(2, lengthM = 120.0, coveredRatio = 0.95)
        assertTrue(strategy.scoreEdge(ctx(fresh)) > strategy.scoreEdge(ctx(covered)) + 1500.0)
    }

    @Test
    fun `CompleteStreetsStrategy rewards finishing nearly-completed street`() {
        val strategy = RouteModeStrategies.resolve("complete")
        val freshShort = edge(1, streetName = "New St", lengthM = 80.0, coveredRatio = 0.0)
        val finishStreet = edge(2, streetName = "Almost St", lengthM = 80.0, coveredRatio = 0.0)
        val finishCtx = ctx(finishStreet, streetCurrentRatio = 0.75, streetRemainingUncoveredM = 80.0)
        assertTrue(strategy.scoreEdge(finishCtx) > strategy.scoreEdge(ctx(freshShort)))
    }

    @Test
    fun `resolve returns expected strategy keys for all supported modes`() {
        assertEquals("complete", RouteModeStrategies.resolve("complete").modeKey)
        assertEquals("no_repeat", RouteModeStrategies.resolve("no_repeat").modeKey)
        assertEquals("local", RouteModeStrategies.resolve("local").modeKey)
        assertEquals("point_to_point", RouteModeStrategies.resolve("point_to_point").modeKey)
        assertEquals("complete_n", RouteModeStrategies.resolve("complete_n").modeKey)
        assertEquals("complete_radius", RouteModeStrategies.resolve("complete_radius").modeKey)
        assertEquals("complete_city", RouteModeStrategies.resolve("complete_city").modeKey)
    }
}
