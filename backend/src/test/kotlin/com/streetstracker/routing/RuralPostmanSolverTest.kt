package com.streetstracker.routing

import com.streetstracker.gpx.TrackPoint
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class RuralPostmanSolverTest {

    private fun edge(id: Long, name: String, u: String, v: String, len: Double, covered: Double = 0.0): GraphEdge =
        GraphEdge(
            segmentId = id,
            streetName = name,
            from = u,
            to = v,
            lengthM = len,
            coveredRatio = covered,
            points = listOf(TrackPoint(50.0, 19.0), TrackPoint(50.001, 19.001))
        )

    private fun buildAdjacency(edges: List<GraphEdge>): Map<String, List<GraphEdge>> {
        val adj = mutableMapOf<String, MutableList<GraphEdge>>()
        for (e in edges) {
            adj.getOrPut(e.from) { mutableListOf() }.add(e)
            adj.getOrPut(e.to) { mutableListOf() }.add(e.copy(from = e.to, to = e.from, points = e.points.asReversed()))
        }
        return adj
    }

    @Test
    fun `covers disconnected required clusters using only real walkable edges`() {
        val all = listOf(
            edge(1, "ReqWest", "A", "B", 100.0, covered = 0.0),
            edge(2, "WalkedBridge", "B", "C", 200.0, covered = 1.0),
            edge(3, "ReqEast1", "C", "D", 120.0, covered = 0.0),
            edge(4, "ReqEast2", "D", "E", 100.0, covered = 0.0)
        )
        val adj = buildAdjacency(all)
        val required = setOf(all[0].edgeKey, all[2].edgeKey, all[3].edgeKey)

        val tour = RuralPostmanSolver.solve(adj, startKey = "A", targetKey = null, requiredEdgeKeys = required)

        assertTrue(tour.isNotEmpty())
        assertEquals("A", tour.first().from)
        // Every consecutive step must share a vertex (continuous walkable path)
        for (i in 1 until tour.size) {
            assertEquals(tour[i - 1].to, tour[i].from, "Discontinuity between edge ${i - 1} and $i")
        }
        // Every required edge must be traversed at least once
        val traversed = tour.map { it.edgeKey }.toSet()
        assertTrue(traversed.containsAll(required), "Missing required edges: ${required - traversed}")
        // Open trail crosses WalkedBridge once (100 + 200 + 120 + 100 = 520 m) and does not return unnecessarily
        assertEquals(520.0, tour.sumOf { it.lengthM }, 0.01)
    }

    @Test
    fun `respects explicit start and target nodes for open s-t trail`() {
        val all = listOf(
            edge(1, "S1", "A", "B", 100.0, covered = 0.0),
            edge(2, "S2", "B", "C", 100.0, covered = 0.0),
            edge(3, "Spur", "B", "D", 80.0, covered = 0.0)
        )
        val adj = buildAdjacency(all)
        val required = all.map { it.edgeKey }.toSet()

        val tour = RuralPostmanSolver.solve(adj, startKey = "A", targetKey = "C", requiredEdgeKeys = required)

        assertTrue(tour.isNotEmpty())
        assertEquals("A", tour.first().from)
        assertEquals("C", tour.last().to)
        val traversed = tour.map { it.edgeKey }.toSet()
        assertTrue(traversed.containsAll(required))
    }

    @Test
    fun `returns empty tour when required edges are empty or start node missing`() {
        val adj = buildAdjacency(listOf(edge(1, "S1", "A", "B", 100.0)))
        assertTrue(RuralPostmanSolver.solve(adj, "A", null, emptySet()).isEmpty())
        assertTrue(RuralPostmanSolver.solve(adj, "UNKNOWN", null, setOf("1:A:B")).isEmpty())
    }
}
