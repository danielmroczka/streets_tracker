package com.streetstracker.routing

import com.fasterxml.jackson.databind.ObjectMapper
import jakarta.annotation.PostConstruct
import org.slf4j.LoggerFactory
import org.springframework.beans.factory.annotation.Value
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.stereotype.Service
import java.nio.file.Files
import java.nio.file.Path
import java.nio.file.StandardCopyOption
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
    private val storagePathStr: String,
    private val jdbcTemplate: JdbcTemplate? = null
) {
    private val log = LoggerFactory.getLogger(javaClass)
    private val profiles = ConcurrentHashMap<String, LearningProfileDto>()

    @PostConstruct
    fun loadFromDisk() {
        val path = Path.of(storagePathStr)
        val backupPath = Path.of("$storagePathStr.bak")
        val loadedFromFile = tryLoadFile(path) || tryLoadFile(backupPath)
        if (!loadedFromFile) {
            loadFromDatabase()
        }
    }

    private fun tryLoadFile(path: Path): Boolean {
        if (!Files.isRegularFile(path)) return false
        return runCatching {
            val state = objectMapper.readValue(Files.readString(path), PersistedLearningState::class.java)
            profiles.clear()
            profiles.putAll(state.profiles)
            log.info("Loaded {} route learning profile(s) from {}", profiles.size, path.toAbsolutePath())
            true
        }.getOrElse { ex ->
            log.warn("Failed to load route learning state from {}: {}", path, ex.message)
            false
        }
    }

    private fun loadFromDatabase() {
        val jdbc = jdbcTemplate ?: return
        runCatching {
            val rows = jdbc.query(
                """
                SELECT profile_key, mode, density_bucket, samples, best_score, avg_new_ratio,
                       new_reward_mult, repetition_mult, completion_bonus_mult, proximity_mult, last_updated
                FROM route_learning_profiles
                """.trimIndent()
            ) { rs, _ ->
                LearningProfileDto(
                    key = rs.getString("profile_key"),
                    mode = rs.getString("mode"),
                    densityBucket = rs.getString("density_bucket"),
                    samples = rs.getInt("samples"),
                    bestScore = rs.getDouble("best_score"),
                    avgNewRatio = rs.getDouble("avg_new_ratio"),
                    weights = LearnedWeights(
                        newRewardMultiplier = rs.getDouble("new_reward_mult"),
                        repetitionMultiplier = rs.getDouble("repetition_mult"),
                        completionBonusMultiplier = rs.getDouble("completion_bonus_mult"),
                        proximityMultiplier = rs.getDouble("proximity_mult")
                    ),
                    lastUpdated = rs.getTimestamp("last_updated")?.toInstant()?.toString() ?: Instant.now().toString()
                )
            }
            if (rows.isNotEmpty()) {
                profiles.clear()
                rows.forEach { profiles[it.key] = it }
                log.info("Recovered {} route learning profile(s) from PostgreSQL", rows.size)
                persistToDisk()
            }
        }.onFailure { ex ->
            log.warn("Failed to load route learning profiles from DB: {}", ex.message)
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
            val bak = Path.of("$storagePathStr.bak")
            if (Files.exists(bak)) Files.delete(bak)
        }.onFailure { ex ->
            log.warn("Failed to delete route learning files at {}: {}", storagePathStr, ex.message)
        }
        runCatching {
            jdbcTemplate?.update("DELETE FROM route_learning_profiles")
        }.onFailure { ex ->
            log.warn("Failed to clear route_learning_profiles table: {}", ex.message)
        }
    }

    private fun persistToDisk() {
        runCatching {
            val path = Path.of(storagePathStr)
            val bakPath = Path.of("$storagePathStr.bak")
            val tmpPath = Path.of("$storagePathStr.tmp")
            path.parent?.let { Files.createDirectories(it) }
            val json = objectMapper.writerWithDefaultPrettyPrinter()
                .writeValueAsString(PersistedLearningState(profiles.toMap()))
            Files.writeString(tmpPath, json)
            if (Files.isRegularFile(path)) {
                runCatching {
                    Files.copy(path, bakPath, StandardCopyOption.REPLACE_EXISTING)
                }
            }
            try {
                Files.move(tmpPath, path, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
            } catch (_: Exception) {
                Files.move(tmpPath, path, StandardCopyOption.REPLACE_EXISTING)
            }
        }.onFailure { ex ->
            log.warn("Failed to persist route learning state to {}: {}", storagePathStr, ex.message)
        }
        persistToDatabase()
    }

    private fun persistToDatabase() {
        val jdbc = jdbcTemplate ?: return
        runCatching {
            for (p in profiles.values) {
                jdbc.update(
                    """
                    INSERT INTO route_learning_profiles (
                        profile_key, mode, density_bucket, samples, best_score, avg_new_ratio,
                        new_reward_mult, repetition_mult, completion_bonus_mult, proximity_mult, last_updated
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NOW())
                    ON CONFLICT (profile_key) DO UPDATE SET
                        samples = EXCLUDED.samples,
                        best_score = EXCLUDED.best_score,
                        avg_new_ratio = EXCLUDED.avg_new_ratio,
                        new_reward_mult = EXCLUDED.new_reward_mult,
                        repetition_mult = EXCLUDED.repetition_mult,
                        completion_bonus_mult = EXCLUDED.completion_bonus_mult,
                        proximity_mult = EXCLUDED.proximity_mult,
                        last_updated = NOW()
                    """.trimIndent(),
                    p.key,
                    p.mode,
                    p.densityBucket,
                    p.samples,
                    p.bestScore,
                    p.avgNewRatio,
                    p.weights.newRewardMultiplier,
                    p.weights.repetitionMultiplier,
                    p.weights.completionBonusMultiplier,
                    p.weights.proximityMultiplier
                )
            }
        }.onFailure { ex ->
            log.warn("Failed to persist route learning profiles to DB: {}", ex.message)
        }
    }

    private fun clampWeight(value: Double): Double =
        Math.round(value.coerceIn(0.4, 2.5) * 1000.0) / 1000.0

    private fun round4(value: Double): Double =
        Math.round(value * 10000.0) / 10000.0
}
