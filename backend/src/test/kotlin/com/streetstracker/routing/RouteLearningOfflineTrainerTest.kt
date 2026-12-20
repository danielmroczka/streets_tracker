package com.streetstracker.routing

import com.fasterxml.jackson.databind.ObjectMapper
import com.streetstracker.gpx.TrackPoint
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import org.springframework.jdbc.core.JdbcTemplate
import java.nio.file.Path

class RouteLearningOfflineTrainerTest {

    @TempDir
    lateinit var tempDir: Path

    @Test
    fun `offline A-B trainer optimizes weights across modes on synthetic grid`() {
        val mapper = ObjectMapper().findAndRegisterModules()
        val learningPath = tempDir.resolve("offline_learning.json").toString()
        val learner = RouteLearningService(mapper, learningPath)
        val optimizer = RouteOptimizerService(JdbcTemplate(), mapper, null, learner)

        val segments = buildGridSegments(rows = 6, cols = 6)
        val bucket = learner.classifyContext(segments)
        val modes = listOf("complete", "no_repeat", "local")

        for (mode in modes) {
            repeat(20) {
                val baseWeights = learner.suggestWeights(mode, bucket, explore = false)
                val candWeights = learner.suggestWeights(mode, bucket, explore = true)
                val baseRoute = optimizer.optimizeFromSegments(
                    segments = segments,
                    startLat = 50.0,
                    startLon = 19.8,
                    targetKm = 2.5,
                    mode = mode,
                    learnedWeights = baseWeights
                )
                val candRoute = optimizer.optimizeFromSegments(
                    segments = segments,
                    startLat = 50.0,
                    startLon = 19.8,
                    targetKm = 2.5,
                    mode = mode,
                    learnedWeights = candWeights
                )
                val baseScore = learner.computeScore(mode, baseRoute)
                learner.recordObservation(mode, bucket, candWeights, candRoute, baseScore)
            }
        }

        val profiles = learner.getProfiles()
        assertTrue(profiles.size == modes.size, "Expected ${modes.size} trained profiles, got ${profiles.size}")
        for (p in profiles) {
            println("OFFLINE TRAINED [${p.key}] samples=${p.samples} best=${p.bestScore} weights=${p.weights}")
            assertTrue(p.samples == 20)
            assertTrue(p.bestScore > 0.0)
        }
    }

    private fun buildGridSegments(rows: Int, cols: Int): List<GraphSegment> {
        val list = mutableListOf<GraphSegment>()
        var id = 1L
        val stepLat = 0.001
        val stepLon = 0.0014
        for (r in 0 until rows) {
            for (c in 0 until cols - 1) {
                val lat = 50.0 + r * stepLat
                val lon1 = 19.8 + c * stepLon
                val lon2 = 19.8 + (c + 1) * stepLon
                list.add(
                    GraphSegment(
                        id = id++,
                        streetName = "Street-H-$r",
                        lengthM = 100.0,
                        coveredRatio = if ((r + c) % 4 == 0) 0.95 else 0.0,
                        points = listOf(TrackPoint(lat, lon1), TrackPoint(lat, lon2)),
                        highway = "residential"
                    )
                )
            }
        }
        for (c in 0 until cols) {
            for (r in 0 until rows - 1) {
                val lat1 = 50.0 + r * stepLat
                val lat2 = 50.0 + (r + 1) * stepLat
                val lon = 19.8 + c * stepLon
                list.add(
                    GraphSegment(
                        id = id++,
                        streetName = "Street-V-$c",
                        lengthM = 110.0,
                        coveredRatio = if ((r + c) % 5 == 0) 0.95 else 0.0,
                        points = listOf(TrackPoint(lat1, lon), TrackPoint(lat2, lon)),
                        highway = "residential"
                    )
                )
            }
        }
        return list
    }
}
