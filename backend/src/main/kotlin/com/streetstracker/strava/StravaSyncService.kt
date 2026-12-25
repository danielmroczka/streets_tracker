package com.streetstracker.strava

import com.fasterxml.jackson.databind.ObjectMapper
import com.streetstracker.events.ActivitiesImportedEvent
import com.streetstracker.gpx.ActivityTypeFilter
import org.slf4j.LoggerFactory
import org.springframework.context.ApplicationEventPublisher
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.scheduling.annotation.Scheduled
import org.springframework.stereotype.Service
import org.springframework.util.LinkedMultiValueMap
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
    val hasClientCredentials: Boolean = false,
    val hasRefreshToken: Boolean = false,
    val clientId: String? = null,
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
    private val objectMapper: ObjectMapper,
    private val eventPublisher: ApplicationEventPublisher?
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
            val clientId = rs.getString("client_id")
            val clientSecret = rs.getString("client_secret")
            val refreshToken = rs.getString("refresh_token")
            val accessToken = rs.getString("access_token")
            StravaSyncStatusDto(
                hasToken = !accessToken.isNullOrBlank() || !refreshToken.isNullOrBlank(),
                hasClientCredentials = !clientId.isNullOrBlank() && !clientSecret.isNullOrBlank(),
                hasRefreshToken = !refreshToken.isNullOrBlank(),
                clientId = clientId,
                autoSyncEnabled = rs.getBoolean("auto_sync_enabled"),
                status = rs.getString("status"),
                currentPage = rs.getInt("current_page"),
                totalEstimated = rs.getInt("total_estimated"),
                exportedCount = rs.getInt("exported_count"),
                failedCount = rs.getInt("failed_count"),
                lastError = rs.getString("last_error")
            )
        } ?: StravaSyncStatusDto(false, false, false, null, false, "IDLE", 1, 0, 0, 0, null)
    }

    fun updateConfig(
        clientId: String?,
        clientSecret: String?,
        refreshToken: String?,
        accessToken: String?,
        autoSyncEnabled: Boolean
    ) {
        jdbcTemplate.update(
            """
            UPDATE strava_sync_state SET
                client_id = COALESCE(NULLIF(?, ''), client_id),
                client_secret = COALESCE(NULLIF(?, ''), client_secret),
                refresh_token = COALESCE(NULLIF(?, ''), refresh_token),
                access_token = COALESCE(NULLIF(?, ''), access_token),
                auto_sync_enabled = ?,
                updated_at = NOW()
            WHERE id = 1
            """.trimIndent(),
            clientId?.trim() ?: "",
            clientSecret?.trim() ?: "",
            refreshToken?.trim() ?: "",
            accessToken?.trim() ?: "",
            autoSyncEnabled
        )
    }

    fun exchangeAuthorizationCode(code: String): Boolean {
        val creds = jdbcTemplate.queryForObject(
            "SELECT client_id, client_secret FROM strava_sync_state WHERE id = 1"
        ) { rs, _ -> rs.getString("client_id") to rs.getString("client_secret") }
            ?: return false
        val (clientId, clientSecret) = creds
        if (clientId.isNullOrBlank() || clientSecret.isNullOrBlank()) return false

        val form = LinkedMultiValueMap<String, String>().apply {
            add("client_id", clientId)
            add("client_secret", clientSecret)
            add("code", code)
            add("grant_type", "authorization_code")
        }
        val body = RestClient.create("https://www.strava.com")
            .post()
            .uri("/oauth/token")
            .body(form)
            .retrieve()
            .body(String::class.java) ?: return false

        val json = objectMapper.readTree(body)
        val access = json.path("access_token").asText("")
        val refresh = json.path("refresh_token").asText("")
        val expiresAt = json.path("expires_at").asLong(0L)
        if (access.isBlank()) return false

        jdbcTemplate.update(
            """
            UPDATE strava_sync_state
            SET access_token = ?, refresh_token = NULLIF(?, ''), expires_at = ?, last_error = NULL, updated_at = NOW()
            WHERE id = 1
            """.trimIndent(),
            access,
            refresh,
            expiresAt
        )
        return true
    }

    internal fun ensureValidAccessToken(): String? {
        val state = jdbcTemplate.queryForObject(
            "SELECT access_token, refresh_token, client_id, client_secret, expires_at FROM strava_sync_state WHERE id = 1"
        ) { rs, _ ->
            mapOf(
                "access" to rs.getString("access_token"),
                "refresh" to rs.getString("refresh_token"),
                "clientId" to rs.getString("client_id"),
                "clientSecret" to rs.getString("client_secret"),
                "expiresAt" to (rs.getObject("expires_at") as? Number)?.toLong()
            )
        } ?: return null

        val access = state["access"] as? String
        val refresh = state["refresh"] as? String
        val clientId = state["clientId"] as? String
        val clientSecret = state["clientSecret"] as? String
        val expiresAt = state["expiresAt"] as? Long
        val nowSec = Instant.now().epochSecond

        val needsRefresh = access.isNullOrBlank() || (expiresAt != null && nowSec >= expiresAt - 120)
        if (!needsRefresh) return access
        if (refresh.isNullOrBlank() || clientId.isNullOrBlank() || clientSecret.isNullOrBlank()) {
            return access?.takeIf { it.isNotBlank() }
        }

        val form = LinkedMultiValueMap<String, String>().apply {
            add("client_id", clientId)
            add("client_secret", clientSecret)
            add("refresh_token", refresh)
            add("grant_type", "refresh_token")
        }
        val body = RestClient.create("https://www.strava.com")
            .post()
            .uri("/oauth/token")
            .body(form)
            .retrieve()
            .body(String::class.java) ?: return access

        val json = objectMapper.readTree(body)
        val newAccess = json.path("access_token").asText("")
        val newRefresh = json.path("refresh_token").asText(refresh)
        val newExpiresAt = json.path("expires_at").asLong(nowSec + 21600)
        if (newAccess.isBlank()) return access

        jdbcTemplate.update(
            """
            UPDATE strava_sync_state
            SET access_token = ?, refresh_token = ?, expires_at = ?, updated_at = NOW()
            WHERE id = 1
            """.trimIndent(),
            newAccess,
            newRefresh,
            newExpiresAt
        )
        return newAccess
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
        val importedIds = mutableListOf<Long>()
        try {
            val token = ensureValidAccessToken()
            if (token.isNullOrBlank()) {
                jdbcTemplate.update(
                    "UPDATE strava_sync_state SET status = 'ERROR', last_error = 'Missing Strava token or API credentials', updated_at = NOW() WHERE id = 1"
                )
                return
            }

            jdbcTemplate.update("UPDATE strava_sync_state SET status = 'RUNNING', last_error = NULL, updated_at = NOW() WHERE id = 1")
            val client = RestClient.create("https://www.strava.com/api/v3")

            while (running.get()) {
                if (!acquireReadPermit()) break
                val activeToken = ensureValidAccessToken() ?: token
                val page = jdbcTemplate.queryForObject(
                    "SELECT current_page FROM strava_sync_state WHERE id = 1",
                    Int::class.java
                ) ?: 1

                val body = client.get()
                    .uri("/athlete/activities?page=$page&per_page=50")
                    .header("Authorization", "Bearer $activeToken")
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
                    val syncUserId = 1L
                    val exists = jdbcTemplate.queryForObject(
                        "SELECT COUNT(*) FROM activities WHERE user_id = ? AND file_hash = ?",
                        Int::class.java,
                        syncUserId,
                        hash
                    ) ?: 0
                    if (exists > 0) continue

                    if (!acquireReadPermit()) break
                    val newActivityId = importStravaStreams(client, activeToken, stravaId, hash, act.path("name").asText("Strava $sportType"), sportType, act.path("start_date").asText(null), syncUserId)
                    if (newActivityId != null) {
                        importedIds.add(newActivityId)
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
            if (importedIds.isNotEmpty()) {
                eventPublisher?.publishEvent(ActivitiesImportedEvent(importedIds))
            }
        }
    }

    private fun importStravaStreams(
        client: RestClient,
        token: String,
        stravaId: Long,
        hash: String,
        name: String,
        sportType: String,
        startDate: String?,
        userId: Long = 1L
    ): Long? {
        return runCatching {
            val streamBody = client.get()
                .uri("/activities/$stravaId/streams?keys=latlng&key_by_type=true")
                .header("Authorization", "Bearer $token")
                .retrieve()
                .body(String::class.java)
                ?: return null

            val latlng = objectMapper.readTree(streamBody).path("latlng").path("data")
            if (!latlng.isArray || latlng.size() < 2) return null

            val wkt = latlng.joinToString(prefix = "LINESTRING(", postfix = ")", separator = ",") { pt ->
                "${pt[1].asDouble()} ${pt[0].asDouble()}"
            }

            val startedAt = startDate?.let { runCatching { Instant.parse(it) }.getOrNull() }
            jdbcTemplate.queryForObject(
                """
                INSERT INTO activities (user_id, external_id, file_hash, name, activity_type, started_at, distance_m, geom)
                VALUES (
                    ?, ?, ?, ?, ?, ?,
                    ST_Length(ST_GeomFromText(?, 4326)::geography),
                    ST_SimplifyPreserveTopology(ST_GeomFromText(?, 4326), 0.000025)
                )
                RETURNING id
                """.trimIndent(),
                Long::class.java,
                userId,
                "strava_$stravaId",
                hash,
                name,
                sportType.lowercase(),
                startedAt?.let { Timestamp.from(it) },
                wkt,
                wkt
            )
        }.getOrNull()
    }

    private fun sha256Hex(bytes: ByteArray): String =
        MessageDigest.getInstance("SHA-256")
            .digest(bytes)
            .joinToString("") { "%02x".format(it) }
}
