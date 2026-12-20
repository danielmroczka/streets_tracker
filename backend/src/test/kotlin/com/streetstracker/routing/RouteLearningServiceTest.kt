package com.streetstracker.routing

import com.fasterxml.jackson.databind.ObjectMapper
import com.streetstracker.gpx.TrackPoint
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import java.nio.file.Path

class RouteLearningServiceTest {

    @TempDir
    lateinit var tempDir: Path

    @Test
    fun `classifyDensity maps segment counts to rural, town, and city buckets`() {
        val service = RouteLearningService(ObjectMapper(), tempDir.resolve("learning.json").toString())
        assertEquals("rural", service.classifyDensity(120))
        assertEquals("town", service.classifyDensity(1000))
        assertEquals("city", service.classifyDensity(5000))
    }

    @Test
    fun `recordObservation improves weights, persists to disk, reloads, and resets`() {
        val path = tempDir.resolve("learning.json").toString()
        val mapper = ObjectMapper().findAndRegisterModules()
        val service = RouteLearningService(mapper, path)

        val baselineRoute = OptimalRouteDto(
            totalDistanceKm = 5.0,
            newCoverageKm = 2.5,
            repetitionKm = 2.5,
            newCoverageRatio = 0.5,
            streetNames = listOf("A"),
            completedStreets = listOf("A"),
            points = listOf(TrackPoint(50.0, 19.8), TrackPoint(50.01, 19.81))
        )
        val betterRoute = baselineRoute.copy(
            newCoverageKm = 4.2,
            repetitionKm = 0.8,
            newCoverageRatio = 0.84,
            completedStreets = listOf("A", "B", "C", "D")
        )

        val first = service.recordObservation("local", "town", LearnedWeights(1.0, 1.0, 1.0, 1.0), baselineRoute)
        assertEquals(1, first.samples)

        val candidate = LearnedWeights(newRewardMultiplier = 1.4, repetitionMultiplier = 1.3, completionBonusMultiplier = 1.5, proximityMultiplier = 0.9)
        val second = service.recordObservation("local", "town", candidate, betterRoute)
        assertEquals(2, second.samples)
        assertTrue(second.bestScore > first.bestScore)
        assertTrue(second.weights.newRewardMultiplier > 1.0)
        assertTrue(second.weights.repetitionMultiplier > 1.0)

        // Reload from disk in a fresh instance
        val reloaded = RouteLearningService(mapper, path)
        reloaded.loadFromDisk()
        assertEquals(1, reloaded.getProfiles().size)
        assertEquals(second.bestScore, reloaded.getProfiles().first().bestScore)

        reloaded.reset()
        assertTrue(reloaded.getProfiles().isEmpty())
    }

    @Test
    fun `computeScore excludes deadEndReturnKm and uses mode-aware weights`() {
        val service = RouteLearningService(ObjectMapper(), tempDir.resolve("learning2.json").toString())
        val withDeadEnd = OptimalRouteDto(
            totalDistanceKm = 5.0,
            newCoverageKm = 3.0,
            repetitionKm = 1.0,
            deadEndReturnKm = 1.0,
            newCoverageRatio = 0.6,
            streetNames = listOf("A"),
            completedStreets = listOf("A"),
            points = listOf(TrackPoint(50.0, 19.8), TrackPoint(50.01, 19.81))
        )
        val withAvoidableRepeat = withDeadEnd.copy(repetitionKm = 2.0, deadEndReturnKm = 0.0)

        assertTrue(service.computeScore("no_repeat", withDeadEnd) > service.computeScore("no_repeat", withAvoidableRepeat))
    }

    @Test
    fun `loadFromDisk falls back to backup file when primary json is deleted`() {
        val path = tempDir.resolve("learning_bak.json")
        val mapper = ObjectMapper().findAndRegisterModules()
        val service = RouteLearningService(mapper, path.toString())
        val route = OptimalRouteDto(
            totalDistanceKm = 4.0,
            newCoverageKm = 3.2,
            repetitionKm = 0.8,
            newCoverageRatio = 0.8,
            streetNames = listOf("A"),
            completedStreets = listOf("A", "B"),
            points = listOf(TrackPoint(50.0, 19.8), TrackPoint(50.01, 19.81))
        )
        service.recordObservation("local", "town:mid", LearnedWeights(1.2, 1.1, 1.0, 1.0), route)
        // Second write creates .bak from the first write
        service.recordObservation("local", "town:mid", LearnedWeights(1.3, 1.1, 1.0, 1.0), route)
        java.nio.file.Files.deleteIfExists(path)

        val recovered = RouteLearningService(mapper, path.toString())
        recovered.loadFromDisk()
        assertEquals(1, recovered.getProfiles().size)
    }
}
