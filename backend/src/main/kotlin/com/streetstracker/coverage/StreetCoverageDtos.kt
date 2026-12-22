package com.streetstracker.coverage

import com.streetstracker.gpx.TrackPoint

data class StreetCoverageDto(
    val streetId: Long,
    val streetName: String,
    val highway: String?,
    val totalLengthM: Double,
    val coveredLengthM: Double,
    val remainingLengthM: Double,
    val coveredRatio: Double,
    val distanceToUserM: Double? = null
)

data class RecalculateSummary(
    val segmentsUpdated: Int
)

data class RecalculateStatusDto(
    val running: Boolean,
    val totalSegments: Int,
    val processedSegments: Int,
    val updatedSegments: Int,
    val lastError: String?
)

data class CityCoverageDto(
    val cityId: Long,
    val cityName: String,
    val country: String?,
    val totalStreets: Int,
    val coveredStreets: Int,
    val totalLengthM: Double,
    val coveredLengthM: Double,
    val coveredRatio: Double
)

data class GeocodeResultDto(
    val lat: Double,
    val lon: Double,
    val displayName: String
)

data class StreetGeometryDto(
    val segments: List<List<TrackPoint>>,
    val coveredSegments: List<List<TrackPoint>>
)

data class CityStreetProgressDto(
    val name: String,
    val coveredPercent: Int,
    val coveredKm: Double = 0.0,
    val totalKm: Double = 0.0
)

data class CityActivitySummaryDto(
    val id: Long,
    val name: String?,
    val startedAt: String?,
    val distanceKm: Double? = null
)

data class CityDetailsDto(
    val boundary: List<TrackPoint>,
    val completedStreets: List<String>,
    val inProgressStreets: List<CityStreetProgressDto>,
    val activities: List<CityActivitySummaryDto> = emptyList(),
    val unwalkedStreets: List<String> = emptyList(),
    val completedStreetsInfo: List<CityStreetProgressDto> = emptyList()
)

data class CityIncompleteSegmentsDto(
    val inProgress: List<List<TrackPoint>>,
    val unwalked: List<List<TrackPoint>>
)

data class CityTimelinePointDto(
    val date: String,
    val activitiesCount: Int,
    val cumulativeActivities: Int,
    val distanceKm: Double,
    val cumulativeDistanceKm: Double
)

data class CityYearlyStatsDto(
    val year: Int,
    val activitiesCount: Int,
    val distanceKm: Double
)
