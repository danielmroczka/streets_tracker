package com.streetstracker.routing

import com.fasterxml.jackson.databind.ObjectMapper
import com.streetstracker.admin.RuntimeConfigService
import com.streetstracker.events.CoverageUpdatedEvent
import com.streetstracker.gpx.TrackPoint
import org.springframework.context.event.EventListener
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.stereotype.Service
import java.util.PriorityQueue
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.PI
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.roundToLong
import kotlin.math.sin
import kotlin.math.sqrt

data class StreetProgressDto(
    val name: String,
    val beforePct: Int,
    val afterPct: Int
)

data class RouteSegmentDto(
    val points: List<TrackPoint>,
    val isRepetition: Boolean
)

data class OptimalRouteDto(
    val totalDistanceKm: Double,
    val newCoverageKm: Double,
    val repetitionKm: Double,
    val newCoverageRatio: Double,
    val streetNames: List<String>,
    val completedStreets: List<String> = emptyList(),
    val progressedStreets: List<String> = emptyList(),
    val progressedStreetDetails: List<StreetProgressDto> = emptyList(),
    val segments: List<RouteSegmentDto> = emptyList(),
    val streetCenters: Map<String, TrackPoint> = emptyMap(),
    val streetPolylines: Map<String, List<List<TrackPoint>>> = emptyMap(),
    val points: List<TrackPoint>
)

data class GraphSegment(
    val id: Long,
    val streetName: String,
    val lengthM: Double,
    val coveredRatio: Double,
    val points: List<TrackPoint>
)

data class GraphNode(
    val key: String,
    val lat: Double,
    val lon: Double
)

data class GraphEdge(
    val segmentId: Long,
    val streetName: String,
    val from: String,
    val to: String,
    val lengthM: Double,
    val coveredRatio: Double,
    val points: List<TrackPoint>
) {
    val uncoveredLengthM: Double
        get() = lengthM * (1.0 - coveredRatio.coerceIn(0.0, 1.0))
}
