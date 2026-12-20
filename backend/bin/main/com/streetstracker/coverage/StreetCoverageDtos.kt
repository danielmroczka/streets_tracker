package com.streetstracker.coverage

import com.fasterxml.jackson.databind.ObjectMapper
import com.streetstracker.admin.RuntimeConfigService
import com.streetstracker.events.ActivitiesDeletedEvent
import com.streetstracker.events.ActivitiesImportedEvent
import com.streetstracker.events.CoverageUpdatedEvent
import com.streetstracker.gpx.TrackPoint
import jakarta.annotation.PreDestroy
import org.slf4j.LoggerFactory
import org.springframework.context.ApplicationEventPublisher
import org.springframework.context.event.EventListener
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.stereotype.Service
import org.springframework.web.client.RestClient
import java.net.URLEncoder
import java.nio.charset.StandardCharsets
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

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
