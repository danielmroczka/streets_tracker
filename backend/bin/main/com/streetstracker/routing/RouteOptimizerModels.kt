package com.streetstracker.routing

import com.streetstracker.gpx.TrackPoint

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

    val edgeKey: String
        get() = if (from <= to) "$segmentId:$from:$to" else "$segmentId:$to:$from"
}
