package com.streetstracker.osm

import com.fasterxml.jackson.databind.ObjectMapper
import com.streetstracker.coverage.StreetCoverageService
import com.streetstracker.events.ActivitiesImportedEvent
import jakarta.annotation.PostConstruct
import org.slf4j.LoggerFactory
import org.springframework.context.event.EventListener
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.scheduling.annotation.Scheduled
import org.springframework.stereotype.Service
import org.springframework.web.client.RestClient
import java.sql.Timestamp
import java.time.Instant
import java.time.temporal.ChronoUnit
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.min

data class DiscoveryCellErrorDto(
    val cellKey: String,
    val status: String,
    val attemptCount: Int,
    val lastError: String?,
    val cityName: String?,
    val country: String?,
    val nextRetryAt: String?
)

data class CityDiscoveryStatusDto(
    val running: Boolean,
    val totalCandidates: Int,
    val processedCandidates: Int,
    val importedCities: Int,
    val currentCity: String?
)

@Service
class CityAutoDiscoveryService(
    private val jdbcTemplate: JdbcTemplate,
    private val objectMapper: ObjectMapper,
    private val osmImportService: OsmImportService,
    private val streetCoverageService: StreetCoverageService
) {
    private val log = LoggerFactory.getLogger(javaClass)
    private val running = AtomicBoolean(false)
    private val totalCandidates = AtomicInteger(0)
    private val processedCandidates = AtomicInteger(0)
    private val importedCities = AtomicInteger(0)
    @Volatile private var currentCity: String? = null
    private val paused = AtomicBoolean(false)

    @PostConstruct
    fun ensureDiscoveryTable() {
        runCatching {
            jdbcTemplate.execute(
                """
                CREATE TABLE IF NOT EXISTS city_discovery_cells (
                    cell_key TEXT PRIMARY KEY,
                    status TEXT NOT NULL,
                    attempt_count INT NOT NULL DEFAULT 0,
                    next_retry_at TIMESTAMPTZ,
                    last_error TEXT,
                    city_name TEXT,
                    country TEXT,
                    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
                )
                """.trimIndent()
            )
            jdbcTemplate.execute(
                "CREATE INDEX IF NOT EXISTS idx_city_discovery_cells_retry ON city_discovery_cells (status, next_retry_at)"
            )
        }
    }

    fun isPaused(): Boolean = paused.get()
    fun pause(): CityDiscoveryStatusDto { if (running.get()) paused.set(true); return getStatus() }
    fun resume(): CityDiscoveryStatusDto { paused.set(false); return getStatus() }
    fun stop(): CityDiscoveryStatusDto { running.set(false); paused.set(false); return getStatus() }

    fun getStatus(): CityDiscoveryStatusDto = CityDiscoveryStatusDto(
        running = running.get(),
        totalCandidates = totalCandidates.get(),
        processedCandidates = processedCandidates.get(),
        importedCities = importedCities.get(),
        currentCity = currentCity
    )

    @EventListener
    fun onActivitiesImported(event: ActivitiesImportedEvent) {
        if (event.activityIds.isEmpty()) return
        Thread.startVirtualThread { discoverAndImportMissingCities() }
    }

    /**
     * Periodically checks for imported activities whose area has no OSM streets yet,
     * reverse-geocodes distinct ~11km grid cells via Nominatim, imports their street
     * networks, and triggers coverage recalculation automatically.
     */
    @Scheduled(fixedDelay = 60_000)
    fun discoverAndImportMissingCities() {
        if (!running.compareAndSet(false, true)) return
        try {
            val points = jdbcTemplate.query(
                """
                SELECT DISTINCT ON (
                    ROUND(ST_Y(ST_StartPoint(act.geom))::numeric, 2),
                    ROUND(ST_X(ST_StartPoint(act.geom))::numeric, 2)
                )
                    ST_Y(ST_StartPoint(act.geom)) AS lat,
                    ST_X(ST_StartPoint(act.geom)) AS lon
                FROM activities act
                WHERE NOT EXISTS (
                    SELECT 1 FROM street_segments seg
                    WHERE seg.geom && ST_Expand(ST_StartPoint(act.geom), 0.01)
                  AND ST_DWithin(seg.geom, ST_StartPoint(act.geom), 0.01)
                )
                """.trimIndent()
            ) { rs, _ -> rs.getDouble("lat") to rs.getDouble("lon") }

            totalCandidates.set(points.size)
            processedCandidates.set(0)
            importedCities.set(0)
            currentCity = null

            var importedAny = false
            val seenCityNames = java.util.concurrent.ConcurrentHashMap.newKeySet<String>()
            val retryQueue = LinkedBlockingQueue<Triple<String, String, String?>>()
            val mainDone = AtomicBoolean(false)
            val retryExecutor = Executors.newFixedThreadPool(1)
            val retryFutures = (1..1).map {
                retryExecutor.submit {
                    while (!mainDone.get() || retryQueue.isNotEmpty()) {
                        val item = retryQueue.poll(500, TimeUnit.MILLISECONDS) ?: continue
                        val (rCellKey, rCity, rCountry) = item
                        runCatching {
                            osmImportService.importCityStreets(rCity, rCountry, fastOnly = false)
                        }.onSuccess {
                            importedAny = true
                            importedCities.incrementAndGet()
                            recordCellOutcome(rCellKey, "SUCCEEDED", rCity, rCountry, null)
                        }.onFailure { ex ->
                            log.warn("Retry import failed for '{}': {}", rCity, ex.message)
                            recordCellOutcome(rCellKey, "FAILED", rCity, rCountry, ex.message)
                        }
                        Thread.sleep(1500)
                    }
                }
            }

            for ((lat, lon) in points) {
                while (paused.get() && running.get()) {
                    Thread.sleep(500)
                }
                if (!running.get()) break

                processedCandidates.incrementAndGet()
                val cellKey = "${"%.2f".format(lat)},${"%.2f".format(lon)}"
                if (!shouldAttemptCell(cellKey)) continue

                runCatching {
                    Thread.sleep(1100) // Respect Nominatim 1 req/sec policy
                    val resolved = reverseGeocodeCity(lat, lon)
                    if (resolved == null) {
                        recordCellOutcome(cellKey, "NO_CITY", null, null, null)
                        return@runCatching
                    }
                    val (cityName, country) = resolved
                    currentCity = cityName
                    val cityKey = "${cityName.trim().lowercase()}|${country?.trim()?.lowercase().orEmpty()}"
                    if (!seenCityNames.add(cityKey)) return@runCatching
                    val exists = jdbcTemplate.queryForObject(
                        """
                        SELECT COUNT(*) FROM cities
                        WHERE LOWER(name) = LOWER(?)
                          AND LOWER(COALESCE(country, '')) = LOWER(COALESCE(?, ''))
                        """.trimIndent(),
                        Int::class.java,
                        cityName,
                        country
                    ) ?: 0
                    if (exists > 0) {
                        recordCellOutcome(cellKey, "SUCCEEDED", cityName, country, null)
                        return@runCatching
                    }

                    log.info("Auto-discovered new city '{}' ({}) from ({}, {})", cityName, country, lat, lon)
                    val fastRes = runCatching {
                        osmImportService.importCityStreets(cityName, country, fastOnly = true)
                    }
                    if (fastRes.isSuccess) {
                        importedCities.incrementAndGet()
                        importedAny = true
                        recordCellOutcome(cellKey, "SUCCEEDED", cityName, country, null)
                    } else {
                        retryQueue.offer(Triple(cellKey, cityName, country))
                    }
                }.onFailure { ex ->
                    val cause = ex.cause?.let { " (cause: ${it.javaClass.simpleName}: ${it.message})" }.orEmpty()
                    val detail = "${ex.javaClass.simpleName}: ${ex.message}$cause"
                    log.warn("Auto-discovery failed for ({}, {}): {}", lat, lon, detail, ex)
                    recordCellOutcome(cellKey, "FAILED", currentCity, null, detail)
                }
            }
            mainDone.set(true)
            retryFutures.forEach { runCatching { it.get() } }
            retryExecutor.shutdownNow()
            currentCity = null

            if (importedAny) {
                streetCoverageService.startRecalculateAsync(null)
            }
        } catch (ex: Exception) {
            log.warn("City auto-discovery skipped/failed: {}", ex.message)
        } finally {
            running.set(false)
        }
    }

    internal fun shouldAttemptCell(cellKey: String): Boolean {
        val rows = jdbcTemplate.query(
            "SELECT status, attempt_count, next_retry_at FROM city_discovery_cells WHERE cell_key = ?",
            { rs, _ ->
                Triple(
                    rs.getString("status"),
                    rs.getInt("attempt_count"),
                    rs.getTimestamp("next_retry_at")?.toInstant()
                )
            },
            cellKey
        )
        if (rows.isEmpty()) return true
        val (status, attempts, nextRetryAt) = rows.first()
        if (status == "SUCCEEDED") return false
        if (attempts >= MAX_CELL_ATTEMPTS) return false
        return nextRetryAt == null || !nextRetryAt.isAfter(Instant.now())
    }

    internal fun recordCellOutcome(
        cellKey: String,
        status: String,
        cityName: String?,
        country: String?,
        error: String?
    ) {
        val currentAttempts = jdbcTemplate.query(
            "SELECT attempt_count FROM city_discovery_cells WHERE cell_key = ?",
            { rs, _ -> rs.getInt("attempt_count") },
            cellKey
        ).firstOrNull() ?: 0

        val nextAttempts = if (status == "SUCCEEDED") currentAttempts else currentAttempts + 1
        val nextRetryAt = when (status) {
            "SUCCEEDED" -> null
            "NO_CITY" -> Instant.now().plus(24, ChronoUnit.HOURS)
            else -> Instant.now().plus(backoffMinutes(nextAttempts), ChronoUnit.MINUTES)
        }

        jdbcTemplate.update(
            """
            INSERT INTO city_discovery_cells (cell_key, status, attempt_count, next_retry_at, last_error, city_name, country, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, NOW())
            ON CONFLICT (cell_key) DO UPDATE SET
                status = EXCLUDED.status,
                attempt_count = EXCLUDED.attempt_count,
                next_retry_at = EXCLUDED.next_retry_at,
                last_error = EXCLUDED.last_error,
                city_name = COALESCE(EXCLUDED.city_name, city_discovery_cells.city_name),
                country = COALESCE(EXCLUDED.country, city_discovery_cells.country),
                updated_at = NOW()
            """.trimIndent(),
            cellKey,
            status,
            nextAttempts,
            nextRetryAt?.let { Timestamp.from(it) },
            error?.take(500),
            cityName,
            country
        )
    }

    internal fun backoffMinutes(attemptCount: Int): Long {
        val shift = min(attemptCount.coerceAtLeast(1), 6)
        return 1L shl shift
    }

    companion object {
        const val MAX_CELL_ATTEMPTS = 8
    }

    fun getFailedCells(): List<DiscoveryCellErrorDto> {
        return jdbcTemplate.query(
            """
            SELECT cell_key, status, attempt_count, last_error, city_name, country, next_retry_at
            FROM city_discovery_cells
            WHERE status = 'FAILED'
            ORDER BY updated_at DESC
            LIMIT 100
            """.trimIndent()
        ) { rs, _ ->
            DiscoveryCellErrorDto(
                cellKey = rs.getString("cell_key"),
                status = rs.getString("status"),
                attemptCount = rs.getInt("attempt_count"),
                lastError = rs.getString("last_error"),
                cityName = rs.getString("city_name"),
                country = rs.getString("country"),
                nextRetryAt = rs.getTimestamp("next_retry_at")?.toInstant()?.toString()
            )
        }
    }

    fun retryFailedCells(): Int {
        return jdbcTemplate.update(
            "UPDATE city_discovery_cells SET attempt_count = 0, next_retry_at = NOW(), updated_at = NOW() WHERE status = 'FAILED'"
        )
    }

    private fun reverseGeocodeCity(lat: Double, lon: Double): Pair<String, String?>? {
        val body = RestClient.create("https://nominatim.openstreetmap.org")
            .get()
            .uri("/reverse?lat=$lat&lon=$lon&format=json&zoom=10")
            .header("User-Agent", "StreetsTracker/0.1 (local-first)")
            .retrieve()
            .body(String::class.java)
            ?: return null

        val address = objectMapper.readTree(body).path("address")
        val city = listOf("city", "town", "village", "municipality")
            .firstNotNullOfOrNull { key -> address.path(key).asText("").trim().takeIf { it.isNotEmpty() } }
            ?: return null
        val country = address.path("country").asText("").trim().takeIf { it.isNotEmpty() }
        return city to country
    }
}
