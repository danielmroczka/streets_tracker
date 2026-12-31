package com.streetstracker.api

import com.streetstracker.coverage.CityCoverageDto
import com.streetstracker.coverage.CityDetailsDto
import com.streetstracker.coverage.CityTimelinePointDto
import com.streetstracker.coverage.CityYearlyStatsDto
import com.streetstracker.coverage.GeocodeResultDto
import com.streetstracker.coverage.RecalculateStatusDto
import com.streetstracker.coverage.StreetCoverageDto
import com.streetstracker.coverage.StreetCoverageService
import com.streetstracker.coverage.StreetGeometryDto
import com.streetstracker.gpx.TrackPoint
import com.streetstracker.osm.CityAutoDiscoveryService
import com.streetstracker.osm.CityDiscoveryStatusDto
import com.streetstracker.auth.AuthRequestHelper
import com.streetstracker.auth.AuthService
import jakarta.servlet.http.HttpServletRequest
import org.springframework.http.ResponseEntity
import org.springframework.web.bind.annotation.DeleteMapping
import org.springframework.web.bind.annotation.GetMapping
import org.springframework.web.bind.annotation.PathVariable
import org.springframework.web.bind.annotation.PostMapping
import org.springframework.web.bind.annotation.RequestMapping
import org.springframework.web.bind.annotation.RequestParam
import org.springframework.web.bind.annotation.RestController

@RestController
@RequestMapping("/api/v1")
class StreetController(
    private val streetCoverageService: StreetCoverageService,
    private val cityAutoDiscoveryService: CityAutoDiscoveryService,
    private val authService: AuthService? = null
) {

    private fun currentUserId(request: HttpServletRequest): Long =
        AuthRequestHelper.extractToken(request)
            ?.let { authService?.findUserByToken(it)?.id }
            ?: 1L

    @PostMapping("/coverage/recalculate")
    fun recalculate(
        @RequestParam(required = false) cityId: Long?,
        @RequestParam(defaultValue = "false") resume: Boolean,
        @RequestParam(defaultValue = "false") onlyMissing: Boolean
    ): RecalculateStatusDto {
        invalidateCoverageCaches()
        return streetCoverageService.startRecalculateAsync(cityId, resume, onlyMissing)
    }

    @PostMapping("/coverage/stop")
    fun stopRecalculate(): RecalculateStatusDto =
        streetCoverageService.stopRecalculate()

    @GetMapping("/coverage/status")
    fun recalculateStatus(): RecalculateStatusDto =
        streetCoverageService.getRecalculateStatus()

    @GetMapping("/streets/current")
    fun currentStreet(
        @RequestParam lat: Double,
        @RequestParam lon: Double
    ): ResponseEntity<StreetCoverageDto> {
        val street = streetCoverageService.getCurrentStreet(lat, lon)
            ?: return ResponseEntity.notFound().build()
        return ResponseEntity.ok(street)
    }

    @GetMapping("/streets/nearby")
    fun nearbyStreets(
        @RequestParam lat: Double,
        @RequestParam lon: Double,
        @RequestParam(defaultValue = "300") radius: Double
    ): List<StreetCoverageDto> =
        streetCoverageService.getNearbyStreets(lat, lon, radius)

    private data class CacheEntry<T>(val value: T, val expiresAtMs: Long)

    private val cityCoverageCache = java.util.concurrent.ConcurrentHashMap<Long, CacheEntry<List<CityCoverageDto>>>()
    private val cityTracksCache = java.util.concurrent.ConcurrentHashMap<String, CacheEntry<List<List<TrackPoint>>>>()
    private val coverageCacheTtlMs = 300_000L
    private val tracksCacheTtlMs = 60_000L

    private fun invalidateCoverageCaches() {
        cityCoverageCache.clear()
        cityTracksCache.clear()
    }

    @GetMapping("/cities/coverage")
    fun cityCoverage(request: HttpServletRequest): List<CityCoverageDto> {
        val userId = currentUserId(request)
        val now = System.currentTimeMillis()
        cityCoverageCache[userId]?.takeIf { it.expiresAtMs > now }?.let { return it.value }
        val result = streetCoverageService.getCityCoverageSummaries(userId = userId)
        cityCoverageCache[userId] = CacheEntry(result, now + coverageCacheTtlMs)
        return result
    }

    @GetMapping("/cities/favorites")
    fun favoriteCities(request: HttpServletRequest): List<Long> =
        streetCoverageService.getFavoriteCityIds(currentUserId(request))

    @PostMapping("/cities/{cityId}/favorite")
    fun addFavoriteCity(
        @PathVariable cityId: Long,
        request: HttpServletRequest
    ): ResponseEntity<Void> {
        streetCoverageService.addFavoriteCity(currentUserId(request), cityId)
        cityCoverageCache.remove(currentUserId(request))
        return ResponseEntity.noContent().build()
    }

    @DeleteMapping("/cities/{cityId}/favorite")
    fun removeFavoriteCity(
        @PathVariable cityId: Long,
        request: HttpServletRequest
    ): ResponseEntity<Void> {
        streetCoverageService.removeFavoriteCity(currentUserId(request), cityId)
        cityCoverageCache.remove(currentUserId(request))
        return ResponseEntity.noContent().build()
    }

    @PostMapping("/cities/discover")
    fun discoverCities(): CityDiscoveryStatusDto {
        Thread.startVirtualThread { cityAutoDiscoveryService.discoverAndImportMissingCities() }
        return cityAutoDiscoveryService.getStatus()
    }

    @GetMapping("/cities/discover/status")
    fun discoverCitiesStatus(): CityDiscoveryStatusDto =
        cityAutoDiscoveryService.getStatus()

    @GetMapping("/cities/{cityId}/tracks")
    fun cityTracks(
        @PathVariable cityId: Long,
        @RequestParam(defaultValue = "0.0001") tolerance: Double,
        request: HttpServletRequest
    ): List<List<TrackPoint>> {
        val userId = currentUserId(request)
        val cacheKey = "$userId:$cityId:$tolerance"
        val now = System.currentTimeMillis()
        cityTracksCache[cacheKey]?.takeIf { it.expiresAtMs > now }?.let { return it.value }
        val result = streetCoverageService.getCityActivityTracks(cityId, tolerance, userId = userId)
        cityTracksCache[cacheKey] = CacheEntry(result, now + tracksCacheTtlMs)
        return result
    }

    @GetMapping("/cities/{cityId}/details")
    fun cityDetails(
        @PathVariable cityId: Long,
        request: HttpServletRequest
    ): CityDetailsDto =
        streetCoverageService.getCityDetails(cityId, userId = currentUserId(request))

    @GetMapping("/cities/{cityId}/timeline")
    fun cityTimeline(@PathVariable cityId: Long): List<CityTimelinePointDto> =
        streetCoverageService.getCityTimeline(cityId)

    @GetMapping("/cities/{cityId}/yearly-stats")
    fun cityYearlyStats(
        @PathVariable cityId: Long,
        @RequestParam(required = false) year: Int?
    ): List<CityYearlyStatsDto> =
        streetCoverageService.getCityYearlyStats(cityId, year)

    @GetMapping("/cities/{cityId}/incomplete-segments")
    fun cityIncompleteSegments(@PathVariable cityId: Long, request: HttpServletRequest) =
        streetCoverageService.getCityIncompleteSegments(cityId, AuthRequestHelper.currentUser(request)?.id ?: 1L)

    @GetMapping("/cities/{cityId}/street-geometry")
    fun cityStreetGeometry(@PathVariable cityId: Long, @RequestParam name: String) =
        streetCoverageService.getCityStreetGeometry(cityId, name)

    @org.springframework.web.bind.annotation.PatchMapping("/cities/{cityId}/streets/exclude")
    fun excludeStreet(
        @PathVariable cityId: Long,
        @RequestParam name: String,
        @RequestParam(defaultValue = "true") excluded: Boolean,
        @RequestParam(required = false) reason: String?
    ): Map<String, Any> = mapOf(
        "cityId" to cityId,
        "name" to name,
        "excluded" to excluded,
        "updated" to streetCoverageService.setStreetExcluded(cityId, name, excluded, reason)
    )

    @GetMapping("/streets/almost-finished")
    fun almostFinishedStreets() = streetCoverageService.getAlmostFinishedStreets()

    @GetMapping("/geocode")
    fun geocode(@RequestParam q: String): ResponseEntity<GeocodeResultDto> {
        val result = streetCoverageService.geocodeAddress(q)
            ?: return ResponseEntity.notFound().build()
        return ResponseEntity.ok(result)
    }

    @GetMapping("/streets/{streetId}/geometry")
    fun streetGeometry(@PathVariable streetId: Long): StreetGeometryDto =
        streetCoverageService.getStreetGeometry(streetId)
}
