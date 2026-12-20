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

    fun classifyContext(segments: List<GraphSegment>): String {
        val density = classifyDensity(segments.size)
        if (segments.isEmpty()) return "$density:fresh"
        val coveredCount = segments.count { it.coveredRatio >= 0.9 }
        val covRatio = coveredCount.toDouble() / segments.size.toDouble()
        val covBucket = when {
            covRatio < 0.30 -> "fresh"
            covRatio <= 0.70 -> "mid"
            else -> "late"
        }
        return "$density:$covBucket"
    }

    fun suggestWeights(mode: String, densityBucket: String, explore: Boolean = true): LearnedWeights {
        val normalizedMode = mode.trim().lowercase()
        val key = "$normalizedMode:$densityBucket"
        val profile = profiles[key]
        val base = profile?.weights ?: LearnedWeights()
        if (!explore) return base
        // Adaptive exploration decay: explore broadly early, fine-tune once enough samples exist
        val samples = profile?.samples ?: 0
        val delta = when {
            samples < 10 -> 0.20
            samples < 30 -> 0.12
            else -> 0.05
        }
        return LearnedWeights(
            newRewardMultiplier = clampWeight(base.newRewardMultiplier + (Random.nextDouble() * 2 - 1) * delta),
            repetitionMultiplier = clampWeight(base.repetitionMultiplier + (Random.nextDouble() * 2 - 1) * delta),
            completionBonusMultiplier = clampWeight(base.completionBonusMultiplier + (Random.nextDouble() * 2 - 1) * delta),
            proximityMultiplier = clampWeight(base.proximityMultiplier + (Random.nextDouble() * 2 - 1) * delta)
        )
    }

    internal fun computeScore(mode: String, route: OptimalRouteDto): Double {
        val distKm = route.totalDistanceKm.coerceAtLeast(0.5)
        val completionEfficiency = (route.completedStreets.size / (distKm * 2.0)).coerceIn(0.0, 1.0)
        // Exclude unavoidable unvisited dead-end returns from the repetition penalty ratio
        val avoidableTotal = route.newCoverageKm + route.repetitionKm
        val effectiveNewRatio = if (avoidableTotal > 0.0) {
            (route.newCoverageKm / avoidableTotal).coerceIn(0.0, 1.0)
        } else {
            route.newCoverageRatio.coerceIn(0.0, 1.0)
        }
        return when (mode.trim().lowercase()) {
            "no_repeat" -> effectiveNewRatio * 0.85 + completionEfficiency * 0.15
            "complete", "complete_n", "complete_radius", "complete_city" ->
                completionEfficiency * 0.55 + effectiveNewRatio * 0.45
            "local" -> effectiveNewRatio * 0.50 + completionEfficiency * 0.50
            "point_to_point" -> effectiveNewRatio * 0.70 + completionEfficiency * 0.30
            else -> effectiveNewRatio * 0.65 + completionEfficiency * 0.35
        }
    }

    fun applyFeedback(mode: String, densityBucket: String, rating: Int): LearningProfileDto? {
        val key = "${mode.trim().lowercase()}:$densityBucket"
        val prev = profiles[key] ?: return null
        val step = if (rating > 0) 0.04 else -0.04
        val updated = prev.copy(
            bestScore = round4((prev.bestScore + step).coerceIn(0.0, 1.0)),
            lastUpdated = Instant.now().toString()
        )
        profiles[key] = updated
        persistToDisk()
        return updated
    }

    fun recordObservation(
        mode: String,
        densityBucket: String,
        usedWeights: LearnedWeights,
        route: OptimalRouteDto,
        baselineScore: Double? = null
    ): LearningProfileDto {
        val normalizedMode = mode.trim().lowercase()
        val key = "$normalizedMode:$densityBucket"
        val score = computeScore(normalizedMode, route)
        val thresholdScore = baselineScore ?: profiles[key]?.bestScore ?: -1.0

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
            val improved = score > thresholdScore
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
