package com.streetstracker.coverage

import com.fasterxml.jackson.databind.ObjectMapper
import com.streetstracker.gpx.TrackPoint
import org.slf4j.LoggerFactory
import org.springframework.beans.factory.annotation.Value
import org.springframework.http.client.SimpleClientHttpRequestFactory
import org.springframework.stereotype.Service
import org.springframework.web.client.RestClient
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.roundToInt

@Service
class ValhallaMapMatchingService(
    private val objectMapper: ObjectMapper,
    @param:Value("\${valhalla.url:http://localhost:8002}")
    private val valhallaUrl: String
) {
    private val log = LoggerFactory.getLogger(javaClass)
    private val restClient: RestClient = RestClient.builder()
        .baseUrl(valhallaUrl)
        .requestFactory(
            SimpleClientHttpRequestFactory().apply {
                setConnectTimeout(2_500)
                setReadTimeout(30_000)
            }
        )
        .build()

    private data class TileCacheEntry(val hasTiles: Boolean, val expiresAtMs: Long)
    private val tileCache = ConcurrentHashMap<String, TileCacheEntry>()

    /**
     * Checks whether Valhalla has routing tiles covering the given coordinates
     * via the lightweight `/locate` endpoint (cached briefly per ~11km cell).
     */
    fun hasTilesAt(lat: Double, lon: Double): Boolean {
        val key = "${(lat * 10.0).roundToInt()},${(lon * 10.0).roundToInt()}"
        val now = System.currentTimeMillis()
        val cached = tileCache[key]
        if (cached != null && cached.expiresAtMs > now) return cached.hasTiles

        val result = runCatching {
            val payload = mapOf(
                "locations" to listOf(mapOf("lat" to lat, "lon" to lon)),
                "costing" to "pedestrian"
            )
            val response = restClient
                .post()
                .uri("/locate")
                .body(payload)
                .retrieve()
                .body(String::class.java) ?: return@runCatching false
            val root = objectMapper.readTree(response)
            val first = if (root.isArray && !root.isEmpty) root[0] else root
            val edges = first.path("edges")
            val hasEdges = edges.isArray && !edges.isEmpty
            if (!hasEdges) {
                log.warn("Valhalla /locate returned no tiles near ({}, {}) at {}", lat, lon, valhallaUrl)
            }
            hasEdges
        }.getOrDefault(false)

        val ttlMs = if (result) 60_000L else 15_000L
        if (tileCache.size > 512) tileCache.clear()
        tileCache[key] = TileCacheEntry(result, now + ttlMs)
        return result
    }

    /**
     * Routes through the given waypoints using Valhalla's `/route` endpoint with
     * `pedestrian` costing tuned to prefer footpaths, forest trails, tracks, and bridges.
     * Returns null if Valhalla is unavailable or fails to compute a route.
     */
    fun routePedestrian(waypoints: List<TrackPoint>): List<TrackPoint>? {
        if (waypoints.size < 2) return null
        val maxChunkSize = 18
        if (waypoints.size <= maxChunkSize) {
            return requestPedestrianRoute(waypoints, radiusMeters = 1000)
                ?: requestPedestrianRoute(waypoints, radiusMeters = 2000)?.also {
                    log.info("Valhalla pedestrian /route succeeded on 2000m retry ({} waypoints)", waypoints.size)
                }
        }

        val combined = mutableListOf<TrackPoint>()
        var start = 0
        var chunkIndex = 0
        while (start < waypoints.size - 1) {
            val end = minOf(waypoints.size, start + maxChunkSize)
            val chunk = waypoints.subList(start, end)
            val legPoints = requestPedestrianRoute(chunk, radiusMeters = 1000)
                ?: requestPedestrianRoute(chunk, radiusMeters = 2000)?.also {
                    log.info("Valhalla pedestrian /route chunk {} succeeded on 2000m retry ({} waypoints)", chunkIndex, chunk.size)
                }
                ?: return null
            chunkIndex++
            if (combined.isNotEmpty() && legPoints.isNotEmpty() && combined.last() == legPoints.first()) {
                combined.addAll(legPoints.drop(1))
            } else {
                combined.addAll(legPoints)
            }
            if (end == waypoints.size) break
            start = end - 1
        }
        return combined.takeIf { it.size >= 2 }
    }

    private fun requestPedestrianRoute(
        waypoints: List<TrackPoint>,
        radiusMeters: Int
    ): List<TrackPoint>? {
        val locations = waypoints.mapIndexed { idx, pt ->
            val type = if (idx == 0 || idx == waypoints.lastIndex) "break" else "through"
            mapOf("lat" to pt.lat, "lon" to pt.lon, "type" to type, "radius" to radiusMeters)
        }
        val payload = mapOf(
            "locations" to locations,
            "costing" to "pedestrian",
            "costing_options" to mapOf(
                "pedestrian" to mapOf(
                    "use_tracks" to 0.95,
                    "use_paths" to 0.95,
                    "walkway_factor" to 0.85,
                    "sidewalk_factor" to 0.9,
                    "use_roads" to 0.7
                )
            ),
            "directions_options" to mapOf("units" to "kilometers")
        )

        return runCatching {
            val response = restClient
                .post()
                .uri("/route")
                .body(payload)
                .retrieve()
                .body(String::class.java) ?: return null

            val root = objectMapper.readTree(response)
            val legs = root.path("trip").path("legs")
            if (!legs.isArray || legs.isEmpty) return null
            val allPoints = mutableListOf<TrackPoint>()
            for (leg in legs) {
                val shape = leg.path("shape").asText("")
                if (shape.isNotBlank()) {
                    val decoded = decodePolyline6(shape)
                    if (allPoints.isNotEmpty() && decoded.isNotEmpty() && allPoints.last() == decoded.first()) {
                        allPoints.addAll(decoded.drop(1))
                    } else {
                        allPoints.addAll(decoded)
                    }
                }
            }
            allPoints.takeIf { it.size >= 2 }
        }.onFailure { ex ->
            log.warn("Valhalla pedestrian /route failed (radius={}m, {}): {}", radiusMeters, valhallaUrl, ex.message)
        }.getOrNull()
    }

    private fun decodePolyline6(encoded: String): List<TrackPoint> {
        val points = mutableListOf<TrackPoint>()
        var index = 0
        var lat = 0
        var lon = 0
        val factor = 1e6
        while (index < encoded.length) {
            var b: Int
            var shift = 0
            var result = 0
            do {
                if (index >= encoded.length) return points
                b = encoded[index++].code - 63
                result = result or ((b and 0x1f) shl shift)
                shift += 5
            } while (b >= 0x20)
            lat += if (result and 1 != 0) (result shr 1).inv() else result shr 1

            shift = 0
            result = 0
            do {
                if (index >= encoded.length) return points
                b = encoded[index++].code - 63
                result = result or ((b and 0x1f) shl shift)
                shift += 5
            } while (b >= 0x20)
            lon += if (result and 1 != 0) (result shr 1).inv() else result shr 1

            points.add(TrackPoint(lat / factor, lon / factor))
        }
        return points
    }

    /**
     * Sends a GPS track to Valhalla's `/trace_attributes` HMM map-matching endpoint
     * and returns the matched OpenStreetMap way IDs.
     * Returns null if Valhalla is unavailable.
     */
    fun matchOsmWayIds(points: List<TrackPoint>): Set<Long>? {
        if (points.size < 2) return emptySet()

        val shape = points.map { mapOf("lat" to it.lat, "lon" to it.lon) }
        val payload = mapOf(
            "shape" to shape,
            "costing" to "pedestrian",
            "shape_match" to "map_snap",
            "filters" to mapOf(
                "attributes" to listOf("edge.way_id"),
                "action" to "include"
            )
        )

        return runCatching {
            val response = restClient
                .post()
                .uri("/trace_attributes")
                .header("Content-Type", "application/json")
                .body(objectMapper.writeValueAsString(payload))
                .retrieve()
                .body(String::class.java)
                ?: return null

            val root = objectMapper.readTree(response)
            val edges = root.path("edges")
            val wayIds = mutableSetOf<Long>()
            for (edge in edges) {
                val wayId = edge.path("way_id").asLong(0L)
                if (wayId > 0L) wayIds.add(wayId)
            }
            wayIds
        }.onFailure { ex ->
            log.debug("Valhalla unavailable ({}): {}", valhallaUrl, ex.message)
        }.getOrNull()
    }
}
