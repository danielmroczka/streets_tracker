package com.streetstracker.strava

import com.fasterxml.jackson.databind.ObjectMapper
import com.streetstracker.gpx.ActivityTypeFilter
import org.slf4j.LoggerFactory
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.scheduling.annotation.Scheduled
import org.springframework.stereotype.Service
import org.springframework.web.client.RestClient
import java.security.MessageDigest
import java.sql.Timestamp
import java.time.Instant
import java.time.LocalDate
import java.util.concurrent.ConcurrentLinkedQueue
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

data class StravaSyncStatusDto(
    val hasToken: Boolean,
    val autoSyncEnabled: Boolean,
    val status: String,
    val currentPage: Int,
    val totalEstimated: Int,
    val exportedCount: Int,
    val failedCount: Int,
    val lastError: String?
)

@Service
class StravaSyncService(
    private val jdbcTemplate: JdbcTemplate,
    private val objectMapper: ObjectMapper
) {
    private val log = LoggerFactory.getLogger(javaClass)
    private val running = AtomicBoolean(false)
    private val allowedTypes = setOf("Walk", "Run")

    // Strava Read Rate Limits: 100 requests / 15 min, 1,000 requests / day (with safety margin)
    private val maxReadPer15Min = 95
    private val maxReadPerDay = 950
    private val windowRequests = ConcurrentLinkedQueue<Instant>()
    private var currentDay: LocalDate = LocalDate.now()
    private val dailyCount = AtomicInteger(0)

    private fun acquireReadPermit(): Boolean {
        val today = LocalDate.now()
        if (today != currentDay) {
            currentDay = today
            dailyCount.set(0)
        }
        if (dailyCount.get() >= maxReadPerDay) {
            jdbcTemplate.update(
                "UPDATE strava_sync_state SET status = 'PAUSED', last_error = 'Daily Strava read limit (1,000/day) reached. Resume tomorrow.', updated_at = NOW() WHERE id = 1"
            )
            return false
        }

        val cutoff = Instant.now().minusSeconds(15 * 60)
        while (true) {
            val head = windowRequests.peek() ?: break
            if (head.isBefore(cutoff)) windowRequests.poll() else break
        }

        if (windowRequests.size >= maxReadPer15Min) {
            jdbcTemplate.update(
                "UPDATE strava_sync_state SET status = 'PAUSED', last_error = '15-min Strava read limit (100/15min) reached. Resume in a few minutes.', updated_at = NOW() WHERE id = 1"
            )
            return false
        }

        windowRequests.add(Instant.now())
        dailyCount.incrementAndGet()
        return true
    }

    fun getStatus(): StravaSyncStatusDto {
        return jdbcTemplate.queryForObject(
            "SELECT * FROM strava_sync_state WHERE id = 1"
        ) { rs, _ ->
            StravaSyncStatusDto(
                hasToken = !rs.getString("access_token").isNullOrBlank(),
                autoSyncEnabled = rs.getBoolean("auto_sync_enabled"),
                status = rs.getString("status"),
                currentPage = rs.getInt("current_page"),
                totalEstimated = rs.getInt("total_estimated"),
                exportedCount = rs.getInt("exported_count"),
                failedCount = rs.getInt("failed_count"),
                lastError = rs.getString("last_error")
            )
        } ?: StravaSyncStatusDto(false, false, "IDLE", 1, 0, 0, 0, null)
    }

    fun updateConfig(accessToken: String?, autoSyncEnabled: Boolean) {
        if (!accessToken.isNullOrBlank()) {
            jdbcTemplate.update(
                "UPDATE strava_sync_state SET access_token = ?, auto_sync_enabled = ?, updated_at = NOW() WHERE id = 1",
                accessToken.trim(),
                autoSyncEnabled
            )
        } else {
            jdbcTemplate.update(
                "UPDATE strava_sync_state SET auto_sync_enabled = ?, updated_at = NOW() WHERE id = 1",
                autoSyncEnabled
            )
        }
    }

    fun startOrResume(): StravaSyncStatusDto {
        if (running.compareAndSet(false, true)) {
            Thread.startVirtualThread { runSyncLoop() }
        }
        return getStatus()
    }

    fun pause(): StravaSyncStatusDto {
        running.set(false)
        jdbcTemplate.update("UPDATE strava_sync_state SET status = 'PAUSED', updated_at = NOW() WHERE id = 1")
        return getStatus()
    }

    fun restart(): StravaSyncStatusDto {
        running.set(false)
        jdbcTemplate.update(
            """
            UPDATE strava_sync_state
            SET status = 'IDLE', current_page = 1, exported_count = 0, failed_count = 0, last_error = NULL, updated_at = NOW()
            WHERE id = 1
            """.trimIndent()
        )
        return startOrResume()
    }

    fun retry(): StravaSyncStatusDto {
        jdbcTemplate.update("UPDATE strava_sync_state SET failed_count = 0, last_error = NULL, updated_at = NOW() WHERE id = 1")
        return startOrResume()
    }

    @Scheduled(fixedDelay = 300_000)
    fun autoSyncTick() {
        val status = getStatus()
        if (status.autoSyncEnabled && status.hasToken && !running.get()) {
            log.info("Auto-syncing new Strava Walk/Run activities...")
            jdbcTemplate.update("UPDATE strava_sync_state SET current_page = 1 WHERE id = 1")
            startOrResume()
        }
    }

    private fun runSyncLoop() {
        try {
            val token = jdbcTemplate.queryForObject(
                "SELECT access_token FROM strava_sync_state WHERE id = 1",
                String::class.java
            )
            if (token.isNullOrBlank()) {
                jdbcTemplate.update(
                    "UPDATE strava_sync_state SET status = 'ERROR', last_error = 'Missing Strava access token', updated_at = NOW() WHERE id = 1"
                )
                return
            }

            jdbcTemplate.update("UPDATE strava_sync_state SET status = 'RUNNING', last_error = NULL, updated_at = NOW() WHERE id = 1")
            val client = RestClient.create("https://www.strava.com/api/v3")

            while (running.get()) {
                if (!acquireReadPermit()) break
                val page = jdbcTemplate.queryForObject(
                    "SELECT current_page FROM strava_sync_state WHERE id = 1",
                    Int::class.java
                ) ?: 1

                val body = client.get()
                    .uri("/athlete/activities?page=$page&per_page=50")
                    .header("Authorization", "Bearer $token")
                    .retrieve()
                    .body(String::class.java)
                    ?: break

                val activities = objectMapper.readTree(body)
                if (!activities.isArray || activities.isEmpty) {
                    jdbcTemplate.update("UPDATE strava_sync_state SET status = 'COMPLETED', updated_at = NOW() WHERE id = 1")
                    break
                }

                for (act in activities) {
                    if (!running.get()) break
                    val sportType = act.path("sport_type").asText(act.path("type").asText(""))
                    if (!ActivityTypeFilter.isAllowed(sportType)) continue

                    val stravaId = act.path("id").asLong()
                    val hash = sha256Hex("strava_$stravaId".toByteArray())
                    val exists = jdbcTemplate.queryForObject(
                        "SELECT COUNT(*) FROM activities WHERE file_hash = ?",
                        Int::class.java,
                        hash
                    ) ?: 0
                    if (exists > 0) continue

                    if (!acquireReadPermit()) break
                    val ok = importStravaStreams(client, token, stravaId, hash, act.path("name").asText("Strava $sportType"), sportType, act.path("start_date").asText(null))
                    if (ok) {
                        jdbcTemplate.update("UPDATE strava_sync_state SET exported_count = exported_count + 1, updated_at = NOW() WHERE id = 1")
                    } else {
                        jdbcTemplate.update("UPDATE strava_sync_state SET failed_count = failed_count + 1, updated_at = NOW() WHERE id = 1")
                    }
                }

                jdbcTemplate.update(
                    "UPDATE strava_sync_state SET current_page = current_page + 1, total_estimated = GREATEST(total_estimated, current_page * 50), updated_at = NOW() WHERE id = 1"
                )
            }
        } catch (ex: Exception) {
            log.error("Strava sync failed: {}", ex.message)
            jdbcTemplate.update(
                "UPDATE strava_sync_state SET status = 'ERROR', last_error = ?, updated_at = NOW() WHERE id = 1",
                ex.message?.take(500) ?: "Unknown error"
            )
        } finally {
            running.set(false)
        }
    }

    private fun importStravaStreams(
        client: RestClient,
        token: String,
        stravaId: Long,
        hash: String,
        name: String,
        sportType: String,
        startDate: String?
    ): Boolean {
        return runCatching {
            val streamBody = client.get()
                .uri("/activities/$stravaId/streams?keys=latlng&key_by_type=true")
                .header("Authorization", "Bearer $token")
                .retrieve()
                .body(String::class.java)
                ?: return false

            val latlng = objectMapper.readTree(streamBody).path("latlng").path("data")
            if (!latlng.isArray || latlng.size() < 2) return false

            val wkt = latlng.joinToString(prefix = "LINESTRING(", postfix = ")", separator = ",") { pt ->
                "${pt[1].asDouble()} ${pt[0].asDouble()}"
            }

            val startedAt = startDate?.let { runCatching { Instant.parse(it) }.getOrNull() }
            jdbcTemplate.update(
                """
                INSERT INTO activities (external_id, file_hash, name, activity_type, started_at, distance_m, geom)
                VALUES (
                    ?, ?, ?, ?, ?,
                    ST_Length(ST_GeomFromText(?, 4326)::geography),
                    ST_SimplifyPreserveTopology(ST_GeomFromText(?, 4326), 0.000025)
                )
                """.trimIndent(),
                "strava_$stravaId",
                hash,
                name,
                sportType.lowercase(),
                startedAt?.let { Timestamp.from(it) },
                wkt,
                wkt
            )
            true
        }.getOrElse { false }
    }

    private fun sha256Hex(bytes: ByteArray): String =
        MessageDigest.getInstance("SHA-256")
            .digest(bytes)
            .joinToString("") { "%02x".format(it) }
}
