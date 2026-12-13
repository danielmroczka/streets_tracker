package com.streetstracker.coverage

import com.fasterxml.jackson.databind.ObjectMapper
import com.streetstracker.gpx.TrackPoint
import org.slf4j.LoggerFactory
import org.springframework.beans.factory.annotation.Value
import org.springframework.stereotype.Service
import org.springframework.web.client.RestClient

@Service
class ValhallaMapMatchingService(
    private val objectMapper: ObjectMapper,
    @param:Value("\${valhalla.url:http://localhost:8002}")
    private val valhallaUrl: String
) {
    private val log = LoggerFactory.getLogger(javaClass)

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
            val response = RestClient.create(valhallaUrl)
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
