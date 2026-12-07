package com.streetstracker.osm

import com.fasterxml.jackson.databind.ObjectMapper
import com.streetstracker.coverage.StreetCoverageService
import org.slf4j.LoggerFactory
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.scheduling.annotation.Scheduled
import org.springframework.stereotype.Service
import org.springframework.web.client.RestClient
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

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
    private val attemptedCells = ConcurrentHashMap.newKeySet<String>()
    private val totalCandidates = AtomicInteger(0)
    private val processedCandidates = AtomicInteger(0)
    private val importedCities = AtomicInteger(0)
    @Volatile private var currentCity: String? = null
    private val paused = AtomicBoolean(false)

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
                WITH sample_pts AS (
                    SELECT ST_StartPoint(geom) AS pt FROM activities
                    UNION
                    SELECT ST_PointN(geom, GREATEST(1, ST_NumPoints(geom) / 2)) AS pt FROM activities
                    UNION
                    SELECT ST_EndPoint(geom) AS pt FROM activities
                )
                SELECT DISTINCT ON (
                    ROUND(ST_Y(pt)::numeric, 2),
                    ROUND(ST_X(pt)::numeric, 2)
                )
                    ST_Y(pt) AS lat,
                    ST_X(pt) AS lon
                FROM sample_pts
                WHERE pt IS NOT NULL
                  AND NOT EXISTS (
                      SELECT 1 FROM cities c
                      WHERE c.boundary IS NOT NULL AND ST_Contains(c.boundary, pt)
                  )
                  AND NOT EXISTS (
                      SELECT 1 FROM street_segments seg
                      WHERE seg.geom && ST_Expand(pt, 0.01)
                        AND ST_DWithin(seg.geom, pt, 0.01)
                  )
                """.trimIndent()
            ) { rs, _ -> rs.getDouble("lat") to rs.getDouble("lon") }

            totalCandidates.set(points.size)
            processedCandidates.set(0)
            importedCities.set(0)
            currentCity = null

            var importedAny = false
            val seenCityNames = java.util.concurrent.ConcurrentHashMap.newKeySet<String>()
            val retryQueue = LinkedBlockingQueue<Pair<String, String?>>()
            val mainDone = AtomicBoolean(false)
            val retryExecutor = Executors.newFixedThreadPool(1)
            val retryFutures = (1..1).map {
                retryExecutor.submit {
                    while (!mainDone.get() || retryQueue.isNotEmpty()) {
                        val item = retryQueue.poll(500, TimeUnit.MILLISECONDS) ?: continue
                        val (rCity, rCountry) = item
                        runCatching {
                            osmImportService.importCityStreets(rCity, rCountry, fastOnly = false)
                        }.onSuccess {
                            importedAny = true
                            importedCities.incrementAndGet()
                        }.onFailure { ex ->
                            log.warn("Retry import failed for '{}': {}", rCity, ex.message)
                        }
                        Thread.sleep(1500)
                    }
                }
            }

            for ((lat, lon) in points) {
                processedCandidates.incrementAndGet()
                val cellKey = "${"%.2f".format(lat)},${"%.2f".format(lon)}"
                if (!attemptedCells.add(cellKey)) continue

                runCatching {
                    Thread.sleep(1100) // Respect Nominatim 1 req/sec policy
                    val (cityName, country) = reverseGeocodeCity(lat, lon) ?: return@runCatching
                    currentCity = cityName
                    if (!seenCityNames.add(cityName.trim().lowercase())) return@runCatching
                    val exists = jdbcTemplate.queryForObject(
                        "SELECT COUNT(*) FROM cities WHERE LOWER(name) = LOWER(?)",
                        Int::class.java,
                        cityName
                    ) ?: 0
                    if (exists > 0) return@runCatching

                    log.info("Auto-discovered new city '{}' ({}) from ({}, {})", cityName, country, lat, lon)
                    val fastRes = runCatching {
                        osmImportService.importCityStreets(cityName, country, fastOnly = true)
                    }
                    if (fastRes.isSuccess) {
                        importedCities.incrementAndGet()
                        importedAny = true
                    } else {
                        retryQueue.offer(cityName to country)
                    }
                }.onFailure { ex ->
                    log.warn("Auto-discovery failed for ({}, {}): {}", lat, lon, ex.message)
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

    private fun reverseGeocodeCity(lat: Double, lon: Double): Pair<String, String?>? {
        val body = RestClient.create("https://nominatim.openstreetmap.org")
            .get()
            .uri("/reverse?lat=$lat&lon=$lon&format=json&zoom=10")
            .header("User-Agent", "StreetsTracker/0.1 (local-first)")
            .retrieve()
            .body(String::class.java)
            ?: return null

        val address = objectMapper.readTree(body).path("address")
        val city = listOf(
            "city", "town", "village", "municipality",
            "suburb", "city_district", "borough", "hamlet", "county"
        ).firstNotNullOfOrNull { key -> address.path(key).asText("").trim().takeIf { it.isNotEmpty() } }
            ?: return null
        val country = address.path("country").asText("").trim().takeIf { it.isNotEmpty() }
        return city to country
    }
}
