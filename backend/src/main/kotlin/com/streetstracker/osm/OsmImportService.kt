package com.streetstracker.osm

import com.fasterxml.jackson.databind.JsonNode
import com.fasterxml.jackson.databind.ObjectMapper
import org.slf4j.LoggerFactory
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.stereotype.Service
import java.net.URI
import java.net.URLEncoder
import java.net.http.HttpClient
import java.net.http.HttpRequest
import java.net.http.HttpResponse
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger
import java.nio.charset.StandardCharsets
import java.time.Duration

data class OsmImportSummary(
    val cityId: Long,
    val cityName: String,
    val streetsImported: Int,
    val segmentsImported: Int
)

data class MirrorHealthDto(
    val url: String,
    val successes: Int,
    val failures: Int,
    val consecutiveFails: Int,
    val inCooldown: Boolean
)

@Service
class OsmImportService(
    private val jdbcTemplate: JdbcTemplate,
    private val objectMapper: ObjectMapper,
    private val geofabrikPbfService: GeofabrikPbfService
) {
    private val log = LoggerFactory.getLogger(javaClass)

    private val overpassEndpoints = listOf(
        "https://overpass-api.de/api",
        "https://z.overpass-api.de/api",
        "https://lz4.overpass-api.de/api",
        "https://overpass.openstreetmap.fr/api",
        "https://overpass.osm.ch/api",
        "https://overpass.osm.jp/api",
        "https://overpass.nchc.org.tw/api",
        "https://overpass.kumi.systems/api",
        "https://overpass.private.coffee/api",
        "https://maps.mail.ru/osm/tools/overpass/api"
    )
    private data class MirrorStats(
        var successes: Int = 0,
        var failures: Int = 0,
        var consecutiveFails: Int = 0,
        var cooldownUntilMs: Long = 0L
    ) {
        val score: Double get() = (successes + 1.0) / (successes + failures + 2.0)
    }
    private val mirrorStats = ConcurrentHashMap<String, MirrorStats>()
    private val statsFile = java.nio.file.Paths.get("./data/overpass_mirror_stats.json").toAbsolutePath().normalize()

    init {
        runCatching {
            if (java.nio.file.Files.exists(statsFile)) {
                val root = objectMapper.readTree(statsFile.toFile())
                root.properties().forEach { (url, node) ->
                    mirrorStats[url] = MirrorStats(
                        successes = node.path("successes").asInt(0),
                        failures = node.path("failures").asInt(0)
                    )
                }
                log.info("Loaded Overpass mirror stats for {} endpoints from {}", mirrorStats.size, statsFile)
            }
        }.onFailure { log.warn("Could not load Overpass mirror stats: {}", it.message) }
    }

    private fun saveMirrorStats() {
        runCatching {
            java.nio.file.Files.createDirectories(statsFile.parent)
            val snapshot = mirrorStats.mapValues { (_, st) ->
                mapOf("successes" to st.successes, "failures" to st.failures)
            }
            objectMapper.writeValue(statsFile.toFile(), snapshot)
        }.onFailure { log.debug("Could not save Overpass mirror stats: {}", it.message) }
    }

    fun getMirrorHealth(): List<MirrorHealthDto> {
        val now = System.currentTimeMillis()
        return overpassEndpoints.map { url ->
            val st = mirrorStats[url]
            MirrorHealthDto(
                url = url,
                successes = st?.successes ?: 0,
                failures = st?.failures ?: 0,
                consecutiveFails = st?.consecutiveFails ?: 0,
                inCooldown = (st?.cooldownUntilMs ?: 0L) > now
            )
        }.sortedWith(
            compareBy<MirrorHealthDto> { it.inCooldown }
                .thenByDescending { it.successes }
                .thenBy { it.failures }
        )
    }

    fun importCityStreets(cityName: String, country: String? = null, fastOnly: Boolean = false): OsmImportSummary {
        if (!country.isNullOrBlank()) {
            geofabrikPbfService.importCityFromPbf(cityName, country)?.let { return it }
        }
        val query = """
            [out:json][timeout:60];
            area["name"="${escapeOverpass(cityName)}"]["boundary"="administrative"]->.searchArea;
            (
              way["highway"~"^(residential|living_street|pedestrian|footway|tertiary|secondary|primary|unclassified)$"]["name"](area.searchArea);
            );
            out body;
            >;
            out skel qt;
        """.trimIndent()

        val responseBody = fetchFromOverpassWithFallback(cityName, query, fastOnly, country)

        val root = objectMapper.readTree(responseBody)
        val elements = root.path("elements")

        val nodes = HashMap<Long, Pair<Double, Double>>()
        val ways = mutableListOf<JsonNode>()

        for (el in elements) {
            when (el.path("type").asText()) {
                "node" -> nodes[el.path("id").asLong()] =
                    el.path("lat").asDouble() to el.path("lon").asDouble()
                "way" -> ways.add(el)
            }
        }

        if (ways.isEmpty()) {
            log.info("No streets found in OSM for '{}', skipping city insert", cityName)
            return OsmImportSummary(0L, cityName, 0, 0)
        }

        val cityId = jdbcTemplate.queryForObject(
            "INSERT INTO cities (name, country) VALUES (?, ?) RETURNING id",
            Long::class.java,
            cityName,
            country
        ) ?: error("Failed to insert city")
        log.info("Inserted new city into DB: id={}, name='{}', country='{}'", cityId, cityName, country ?: "?")

        val streetIds = HashMap<String, Long>()
        var segmentsCount = 0

        for (way in ways) {
            val tags = way.path("tags")
            val streetName = tags.path("name").asText("").trim()
            if (streetName.isEmpty()) continue

            val highway = tags.path("highway").asText(null)
            val osmWayId = way.path("id").asLong()

            val coords = way.path("nodes").mapNotNull { nodeId ->
                nodes[nodeId.asLong()]
            }
            if (coords.size < 2) continue

            val streetId = streetIds.getOrPut(streetName) {
                jdbcTemplate.queryForObject(
                    "INSERT INTO streets (city_id, name, highway) VALUES (?, ?, ?) RETURNING id",
                    Long::class.java,
                    cityId,
                    streetName,
                    highway
                ) ?: error("Failed to insert street")
            }

            val wkt = coords.joinToString(prefix = "LINESTRING(", postfix = ")", separator = ",") { (lat, lon) ->
                "$lon $lat"
            }

            jdbcTemplate.update(
                """
                INSERT INTO street_segments (street_id, osm_way_id, geom, length_m)
                VALUES (?, ?, ST_GeomFromText(?, 4326), ST_Length(ST_GeomFromText(?, 4326)::geography))
                """.trimIndent(),
                streetId,
                osmWayId,
                wkt,
                wkt
            )
            segmentsCount++
        }

        jdbcTemplate.update(
            """
            UPDATE streets s
            SET total_length_m = COALESCE((
                SELECT SUM(seg.length_m) FROM street_segments seg WHERE seg.street_id = s.id
            ), 0)
            WHERE s.city_id = ?
            """.trimIndent(),
            cityId
        )

        log.info("OSM import finished for '{}': streets={}, segments={}", cityName, streetIds.size, segmentsCount)
        return OsmImportSummary(cityId, cityName, streetIds.size, segmentsCount)
    }

    private val httpClient = HttpClient.newBuilder()
        .connectTimeout(Duration.ofSeconds(10))
        .build()

    private fun isMirrorEligibleForCountry(baseUrl: String, country: String?): Boolean {
        if (baseUrl == "https://overpass.osm.ch/api") {
            val c = country?.trim()?.lowercase().orEmpty()
            return c.contains("switzerland") || c.contains("schweiz") || c.contains("suisse") || c.contains("svizzera") || c == "liechtenstein"
        }
        return true
    }

    private fun fetchFromOverpassWithFallback(cityName: String, query: String, fastOnly: Boolean = false, country: String? = null): String {
        val errors = mutableListOf<String>()
        val formBody = "data=" + URLEncoder.encode(query, StandardCharsets.UTF_8)
        val now = System.currentTimeMillis()
        val ordered = overpassEndpoints
            .filter { isMirrorEligibleForCountry(it, country) }
            .sortedWith(
            compareBy<String> { (mirrorStats[it]?.cooldownUntilMs ?: 0L) > now }
                .thenByDescending { mirrorStats[it]?.score ?: 0.5 }
        )
        val healthy = ordered.filter { (mirrorStats[it]?.cooldownUntilMs ?: 0L) <= now }
            .ifEmpty { listOf(ordered.first()) }
        val endpoints = if (fastOnly) listOf(healthy.first()) else healthy
        for (baseUrl in endpoints) {
            log.info("Fetching OSM streets for city='{}' from {}...", cityName, baseUrl)
            val result = runCatching {
                val req = HttpRequest.newBuilder()
                    .uri(URI.create("$baseUrl/interpreter"))
                    .timeout(Duration.ofSeconds(20))
                    .header("User-Agent", "StreetsTracker/0.1 (local-first)")
                    .header("Content-Type", "application/x-www-form-urlencoded")
                    .POST(HttpRequest.BodyPublishers.ofString(formBody))
                    .build()
                val resp = httpClient.send(req, HttpResponse.BodyHandlers.ofString(StandardCharsets.UTF_8))
                if (resp.statusCode() !in 200..299) {
                    error("HTTP ${resp.statusCode()}")
                }
                val body = resp.body()
                if (body.trimStart().startsWith("<")) {
                    error("HTML error response (not JSON)")
                }
                body
            }
            if (result.isSuccess) {
                mirrorStats.compute(baseUrl) { _, s ->
                    (s ?: MirrorStats()).apply {
                        successes++
                        consecutiveFails = 0
                        cooldownUntilMs = 0L
                    }
                }
                saveMirrorStats()
                return result.getOrThrow()
            }
            val ex = result.exceptionOrNull()
            val msg = if (ex != null) {
                val cause = ex.cause?.let { " (cause: ${it.javaClass.simpleName}: ${it.message})" }.orEmpty()
                "${ex.javaClass.simpleName}: ${ex.message ?: "no message"}$cause"
            } else {
                "Unknown error"
            }
            mirrorStats.compute(baseUrl) { _, s ->
                val st = s ?: MirrorStats()
                st.failures++
                st.consecutiveFails++
                val backoffMs = when {
                    st.consecutiveFails >= 3 -> 600_000L // 10 min
                    st.consecutiveFails == 2 -> 120_000L // 2 min
                    else -> 30_000L // 30 sec
                }
                st.cooldownUntilMs = System.currentTimeMillis() + backoffMs
                st
            }
            saveMirrorStats()
            log.warn("Overpass endpoint {} failed: {}", baseUrl, msg)
            errors.add("$baseUrl -> $msg")
        }
        error("All Overpass API endpoints failed: ${errors.joinToString("; ")}")
    }

    private fun escapeOverpass(value: String): String =
        value.replace("\\", "\\\\").replace("\"", "\\\"")
}
