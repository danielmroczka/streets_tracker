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
import java.security.SecureRandom
import java.sql.Timestamp
import java.time.Instant
import java.time.LocalDate
import java.util.Base64
import java.util.concurrent.ConcurrentHashMap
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
    private data class OAuthStateEntry(val userId: Long, val expiresAt: Instant)

    private val log = LoggerFactory.getLogger(javaClass)
    private val runningByUser = ConcurrentHashMap<Long, AtomicBoolean>()
    private val oauthStates = ConcurrentHashMap<String, OAuthStateEntry>()
    private val secureRandom = SecureRandom()

    // Strava Read Rate Limits: 100 requests / 15 min, 1,000 requests / day (with safety margin)
    private val maxReadPer15Min = 95
    private val maxReadPerDay = 950
    private val windowRequests = ConcurrentLinkedQueue<Instant>()
    private var currentDay: LocalDate = LocalDate.now()
    private val dailyCount = AtomicInteger(0)

    private fun ensureRow(userId: Long) {
        jdbcTemplate.update(
            "INSERT INTO strava_sync_state (user_id) VALUES (?) ON CONFLICT (user_id) DO NOTHING",
            userId
        )
    }

    private fun runningFlag(userId: Long): AtomicBoolean =
        runningByUser.computeIfAbsent(userId) { AtomicBoolean(false) }

    fun createOAuthState(userId: Long): String {
        val now = Instant.now()
        oauthStates.entries.removeIf { it.value.expiresAt.isBefore(now) }
        val bytes = ByteArray(24)
        secureRandom.nextBytes(bytes)
        val state = Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)
        oauthStates[state] = OAuthStateEntry(userId = userId, expiresAt = now.plusSeconds(900))
        return state
    }

    private fun acquireReadPermit(userId: Long): Boolean {
        val today = LocalDate.now()
        if (today != currentDay) {
            currentDay = today
            dailyCount.set(0)
        }
        if (dailyCount.get() >= maxReadPerDay) {
            jdbcTemplate.update(
                "UPDATE strava_sync_state SET status = 'PAUSED', last_error = 'Daily Strava read limit (1,000/day) reached. Resume tomorrow.', updated_at = NOW() WHERE user_id = ?",
                userId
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
                "UPDATE strava_sync_state SET status = 'PAUSED', last_error = '15-min Strava read limit (100/15min) reached. Resume in a few minutes.', updated_at = NOW() WHERE user_id = ?",
                userId
            )
            return false
        }

        windowRequests.add(Instant.now())
        dailyCount.incrementAndGet()
        return true
    }

    fun getStatus(userId: Long = 1L): StravaSyncStatusDto {
        ensureRow(userId)
        return jdbcTemplate.queryForObject(
            "SELECT * FROM strava_sync_state WHERE user_id = ?",
            { rs, _ ->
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
            },
            userId
        ) ?: StravaSyncStatusDto(false, false, false, null, false, "IDLE", 1, 0, 0, 0, null)
    }

    fun updateConfig(
        userId: Long = 1L,
        clientId: String?,
        clientSecret: String?,
        refreshToken: String?,
        accessToken: String?,
        autoSyncEnabled: Boolean
    ) {
        ensureRow(userId)
        jdbcTemplate.update(
            """
            UPDATE strava_sync_state SET
                client_id = COALESCE(NULLIF(?, ''), client_id),
                client_secret = COALESCE(NULLIF(?, ''), client_secret),
                refresh_token = COALESCE(NULLIF(?, ''), refresh_token),
                access_token = COALESCE(NULLIF(?, ''), access_token),
                auto_sync_enabled = ?,
                updated_at = NOW()
            WHERE user_id = ?
            """.trimIndent(),
            clientId?.trim() ?: "",
            clientSecret?.trim() ?: "",
            refreshToken?.trim() ?: "",
            accessToken?.trim() ?: "",
            autoSyncEnabled,
            userId
        )
    }

    fun exchangeAuthorizationCode(code: String, state: String?): Boolean {
        val entry = state?.let { oauthStates.remove(it) } ?: return false
        if (entry.expiresAt.isBefore(Instant.now())) return false
        val userId = entry.userId
        ensureRow(userId)

        val creds = jdbcTemplate.queryForObject(
            "SELECT client_id, client_secret FROM strava_sync_state WHERE user_id = ?",
            { rs, _ -> rs.getString("client_id") to rs.getString("client_secret") },
            userId
        ) ?: return false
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
            WHERE user_id = ?
            """.trimIndent(),
            access,
            refresh,
            expiresAt,
            userId
        )
        return true
    }

    internal fun ensureValidAccessToken(userId: Long = 1L): String? {
        ensureRow(userId)
        val state = jdbcTemplate.queryForObject(
            "SELECT access_token, refresh_token, client_id, client_secret, expires_at FROM strava_sync_state WHERE user_id = ?",
            { rs, _ ->
                mapOf(
                    "access" to rs.getString("access_token"),
                    "refresh" to rs.getString("refresh_token"),
                    "clientId" to rs.getString("client_id"),
                    "clientSecret" to rs.getString("client_secret"),
                    "expiresAt" to (rs.getObject("expires_at") as? Number)?.toLong()
                )
            },
            userId
        ) ?: return null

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
            WHERE user_id = ?
            """.trimIndent(),
            newAccess,
            newRefresh,
            newExpiresAt,
            userId
        )
        return newAccess
    }

    fun startOrResume(userId: Long = 1L): StravaSyncStatusDto {
        ensureRow(userId)
        val flag = runningFlag(userId)
        if (flag.compareAndSet(false, true)) {
            Thread.startVirtualThread { runSyncLoop(userId) }
        }
        return getStatus(userId)
    }

    fun pause(userId: Long = 1L): StravaSyncStatusDto {
        ensureRow(userId)
        runningFlag(userId).set(false)
        jdbcTemplate.update("UPDATE strava_sync_state SET status = 'PAUSED', updated_at = NOW() WHERE user_id = ?", userId)
        return getStatus(userId)
    }

    fun restart(userId: Long = 1L): StravaSyncStatusDto {
        ensureRow(userId)
        runningFlag(userId).set(false)
        jdbcTemplate.update(
            """
            UPDATE strava_sync_state
            SET status = 'IDLE', current_page = 1, exported_count = 0, failed_count = 0, last_error = NULL, updated_at = NOW()
            WHERE user_id = ?
            """.trimIndent(),
            userId
        )
        return startOrResume(userId)
    }

    fun retry(userId: Long = 1L): StravaSyncStatusDto {
        ensureRow(userId)
        jdbcTemplate.update("UPDATE strava_sync_state SET failed_count = 0, last_error = NULL, updated_at = NOW() WHERE user_id = ?", userId)
        return startOrResume(userId)
    }

    @Scheduled(fixedDelay = 300_000)
    fun autoSyncTick() {
        val userIds = jdbcTemplate.queryForList(
            "SELECT user_id FROM strava_sync_state WHERE auto_sync_enabled = TRUE",
            Long::class.java
        )
        for (userId in userIds) {
            val status = getStatus(userId)
            if (status.autoSyncEnabled && status.hasToken && !runningFlag(userId).get()) {
                log.info("Auto-syncing new Strava Walk/Run activities for userId={}...", userId)
                jdbcTemplate.update("UPDATE strava_sync_state SET current_page = 1 WHERE user_id = ?", userId)
                startOrResume(userId)
            }
        }
    }

    private fun runSyncLoop(userId: Long) {
        val flag = runningFlag(userId)
        val importedIds = mutableListOf<Long>()
        try {
            val token = ensureValidAccessToken(userId)
            if (token.isNullOrBlank()) {
                jdbcTemplate.update(
                    "UPDATE strava_sync_state SET status = 'ERROR', last_error = 'Missing Strava token or API credentials', updated_at = NOW() WHERE user_id = ?",
                    userId
                )
                return
            }

            jdbcTemplate.update("UPDATE strava_sync_state SET status = 'RUNNING', last_error = NULL, updated_at = NOW() WHERE user_id = ?", userId)
            val client = RestClient.create("https://www.strava.com/api/v3")

            while (flag.get()) {
                if (!acquireReadPermit(userId)) break
                val activeToken = ensureValidAccessToken(userId) ?: token
                val page = jdbcTemplate.queryForObject(
                    "SELECT current_page FROM strava_sync_state WHERE user_id = ?",
                    Int::class.java,
                    userId
                ) ?: 1

                val body = client.get()
                    .uri("/athlete/activities?page=$page&per_page=50")
                    .header("Authorization", "Bearer $activeToken")
                    .retrieve()
                    .body(String::class.java)
                    ?: break

                val activities = objectMapper.readTree(body)
                if (!activities.isArray || activities.isEmpty) {
                    jdbcTemplate.update("UPDATE strava_sync_state SET status = 'COMPLETED', updated_at = NOW() WHERE user_id = ?", userId)
                    break
                }

                for (act in activities) {
                    if (!flag.get()) break
                    val sportType = act.path("sport_type").asText(act.path("type").asText(""))
                    if (!ActivityTypeFilter.isAllowed(sportType)) continue

                    val stravaId = act.path("id").asLong()
                    val hash = sha256Hex("strava_$stravaId".toByteArray())
                    val exists = jdbcTemplate.queryForObject(
                        "SELECT COUNT(*) FROM activities WHERE user_id = ? AND file_hash = ?",
                        Int::class.java,
                        userId,
                        hash
                    ) ?: 0
                    if (exists > 0) continue

                    if (!acquireReadPermit(userId)) break
                    val newActivityId = importStravaStreams(client, activeToken, stravaId, hash, act.path("name").asText("Strava $sportType"), sportType, act.path("start_date").asText(null), userId)
                    if (newActivityId != null) {
                        importedIds.add(newActivityId)
                        jdbcTemplate.update("UPDATE strava_sync_state SET exported_count = exported_count + 1, updated_at = NOW() WHERE user_id = ?", userId)
                    } else {
                        jdbcTemplate.update("UPDATE strava_sync_state SET failed_count = failed_count + 1, updated_at = NOW() WHERE user_id = ?", userId)
                    }
                }

                jdbcTemplate.update(
                    "UPDATE strava_sync_state SET current_page = current_page + 1, total_estimated = GREATEST(total_estimated, current_page * 50), updated_at = NOW() WHERE user_id = ?",
                    userId
                )
            }
        } catch (ex: Exception) {
            log.error("Strava sync failed for userId={}: {}", userId, ex.message)
            jdbcTemplate.update(
                "UPDATE strava_sync_state SET status = 'ERROR', last_error = ?, updated_at = NOW() WHERE user_id = ?",
                ex.message?.take(500) ?: "Unknown error",
                userId
            )
        } finally {
            flag.set(false)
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
        userId: Long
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
