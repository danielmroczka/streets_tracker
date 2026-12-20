package com.streetstracker.routing

import com.fasterxml.jackson.databind.ObjectMapper
import jakarta.annotation.PostConstruct
import org.slf4j.LoggerFactory
import org.springframework.beans.factory.annotation.Value
import org.springframework.stereotype.Service
import java.nio.file.Files
import java.nio.file.Path
import java.time.Instant
import java.util.concurrent.ConcurrentHashMap
import kotlin.random.Random

data class LearnedWeights(
    val newRewardMultiplier: Double = 1.0,
    val repetitionMultiplier: Double = 1.0,
    val completionBonusMultiplier: Double = 1.0,
    val proximityMultiplier: Double = 1.0
)

data class LearningProfileDto(
    val key: String,
    val mode: String,
    val densityBucket: String,
    val samples: Int,
    val bestScore: Double,
    val avgNewRatio: Double,
    val weights: LearnedWeights,
    val lastUpdated: String
)

private data class PersistedLearningState(
    val profiles: Map<String, LearningProfileDto> = emptyMap()
)

@Service
class RouteLearningService(
    private val objectMapper: ObjectMapper,
    @param:Value("\${streets-tracker.route-learning.path:./data/route_learning.json}")
    private val storagePathStr: String
) {
    private val log = LoggerFactory.getLogger(javaClass)
    private val profiles = ConcurrentHashMap<String, LearningProfileDto>()

    @PostConstruct
    fun loadFromDisk() {
        val path = Path.of(storagePathStr)
        if (!Files.isRegularFile(path)) return
        runCatching {
            val state = objectMapper.readValue(Files.readString(path), PersistedLearningState::class.java)
            profiles.clear()
            profiles.putAll(state.profiles)
            log.info("Loaded {} route learning profile(s) from {}", profiles.size, path.toAbsolutePath())
        }.onFailure { ex ->
            log.warn("Failed to load route learning state from {}: {}", path, ex.message)
        }
    }

    fun classifyDensity(segmentCount: Int): String = when {
        segmentCount < 400 -> "rural"
        segmentCount <= 2500 -> "town"
        else -> "city"
    }

    fun suggestWeights(mode: String, densityBucket: String, explore: Boolean = true): LearnedWeights {
        val normalizedMode = mode.trim().lowercase()
        val key = "$normalizedMode:$densityBucket"
        val base = profiles[key]?.weights ?: LearnedWeights()
        if (!explore) return base
        // Light random exploration around the best-known multipliers for online improvement
        val delta = 0.12
        return LearnedWeights(
            newRewardMultiplier = clampWeight(base.newRewardMultiplier + (Random.nextDouble() * 2 - 1) * delta),
            repetitionMultiplier = clampWeight(base.repetitionMultiplier + (Random.nextDouble() * 2 - 1) * delta),
            completionBonusMultiplier = clampWeight(base.completionBonusMultiplier + (Random.nextDouble() * 2 - 1) * delta),
            proximityMultiplier = clampWeight(base.proximityMultiplier + (Random.nextDouble() * 2 - 1) * delta)
        )
    }

    fun recordObservation(
        mode: String,
        densityBucket: String,
        usedWeights: LearnedWeights,
        route: OptimalRouteDto
    ): LearningProfileDto {
        val normalizedMode = mode.trim().lowercase()
        val key = "$normalizedMode:$densityBucket"
        val distKm = route.totalDistanceKm.coerceAtLeast(0.5)
        val completionEfficiency = (route.completedStreets.size / (distKm * 2.0)).coerceIn(0.0, 1.0)
        val score = (route.newCoverageRatio.coerceIn(0.0, 1.0) * 0.65) + (completionEfficiency * 0.35)

        val prev = profiles[key]
        val next = if (prev == null) {
            LearningProfileDto(
                key = key,
                mode = normalizedMode,
                densityBucket = densityBucket,
                samples = 1,
                bestScore = round4(score),
                avgNewRatio = round4(route.newCoverageRatio),
                weights = usedWeights,
                lastUpdated = Instant.now().toString()
            )
        } else {
            val newSamples = prev.samples + 1
            val newAvgRatio = ((prev.avgNewRatio * prev.samples) + route.newCoverageRatio) / newSamples
            val improved = score > prev.bestScore
            val nextWeights = if (improved) {
                val lr = 0.35
                LearnedWeights(
                    newRewardMultiplier = clampWeight(prev.weights.newRewardMultiplier + lr * (usedWeights.newRewardMultiplier - prev.weights.newRewardMultiplier)),
                    repetitionMultiplier = clampWeight(prev.weights.repetitionMultiplier + lr * (usedWeights.repetitionMultiplier - prev.weights.repetitionMultiplier)),
                    completionBonusMultiplier = clampWeight(prev.weights.completionBonusMultiplier + lr * (usedWeights.completionBonusMultiplier - prev.weights.completionBonusMultiplier)),
                    proximityMultiplier = clampWeight(prev.weights.proximityMultiplier + lr * (usedWeights.proximityMultiplier - prev.weights.proximityMultiplier))
                )
            } else {
                prev.weights
            }
            LearningProfileDto(
                key = key,
                mode = normalizedMode,
                densityBucket = densityBucket,
                samples = newSamples,
                bestScore = round4(maxOf(prev.bestScore, score)),
                avgNewRatio = round4(newAvgRatio),
                weights = nextWeights,
                lastUpdated = Instant.now().toString()
            )
        }
        profiles[key] = next
        persistToDisk()
        return next
    }

    fun getProfiles(): List<LearningProfileDto> =
        profiles.values.sortedBy { it.key }

    fun reset() {
        profiles.clear()
        runCatching {
            val path = Path.of(storagePathStr)
            if (Files.exists(path)) Files.delete(path)
        }.onFailure { ex ->
            log.warn("Failed to delete route learning file {}: {}", storagePathStr, ex.message)
        }
    }

    private fun persistToDisk() {
        runCatching {
            val path = Path.of(storagePathStr)
            path.parent?.let { Files.createDirectories(it) }
            val json = objectMapper.writerWithDefaultPrettyPrinter()
                .writeValueAsString(PersistedLearningState(profiles.toMap()))
            Files.writeString(path, json)
        }.onFailure { ex ->
            log.warn("Failed to persist route learning state to {}: {}", storagePathStr, ex.message)
        }
    }

    private fun clampWeight(value: Double): Double =
        Math.round(value.coerceIn(0.4, 2.5) * 1000.0) / 1000.0

    private fun round4(value: Double): Double =
        Math.round(value * 10000.0) / 10000.0
}
