package com.streetstracker.api

import com.streetstracker.admin.RuntimeConfigService
import com.streetstracker.auth.AuthRequestHelper
import com.streetstracker.auth.AuthService
import com.streetstracker.coverage.StreetCoverageService
import com.streetstracker.coverage.StreetCoverageDto
import jakarta.servlet.http.HttpServletRequest
import com.streetstracker.gpx.ActivityDto
import com.streetstracker.gpx.ActivityService
import com.streetstracker.gpx.ImportSummary
import com.streetstracker.gpx.TrackPoint
import org.springframework.http.HttpStatus
import org.springframework.http.ResponseEntity
import org.springframework.web.bind.annotation.DeleteMapping
import org.springframework.web.bind.annotation.GetMapping
import org.springframework.web.bind.annotation.PathVariable
import org.springframework.web.bind.annotation.PostMapping
import org.springframework.web.bind.annotation.RequestBody
import org.springframework.web.bind.annotation.RequestMapping
import org.springframework.web.bind.annotation.RequestParam
import org.springframework.web.bind.annotation.RestController
import org.springframework.web.multipart.MultipartFile

data class BatchDeleteRequest(
    val ids: List<Long>
)

@RestController
@RequestMapping("/api/v1/activities")
class ActivityController(
    private val activityService: ActivityService,
    private val runtimeConfigService: RuntimeConfigService,
    private val authService: AuthService? = null,
    private val streetCoverageService: StreetCoverageService? = null
) {

    private fun currentUserId(request: HttpServletRequest): Long? {
        val token = AuthRequestHelper.extractToken(request) ?: return null
        return authService?.findUserByToken(token)?.id
    }

    @GetMapping("/count")
    fun count(request: HttpServletRequest): Map<String, Long> =
        mapOf("count" to activityService.countActivities(userId = currentUserId(request)))

    @GetMapping
    fun list(
        @RequestParam(required = false) limit: Int?,
        @RequestParam(defaultValue = "0") offset: Int,
        @RequestParam(required = false) from: String?,
        @RequestParam(required = false) to: String?,
        request: HttpServletRequest
    ): List<ActivityDto> = activityService.listActivities(
        limit = limit ?: runtimeConfigService.getActivityListDefaultLimit(),
        offset = offset,
        from = from,
        to = to,
        userId = currentUserId(request)
    )

    @GetMapping("/lifemap")
    fun lifeMap(request: HttpServletRequest): List<List<TrackPoint>> =
        activityService.getLifeMapTracks(userId = currentUserId(request) ?: 1L)

    @GetMapping("/lifemap/chunks")
    fun lifeMapChunks(
        @RequestParam(defaultValue = "150") limit: Int,
        @RequestParam(defaultValue = "0") offset: Int,
        request: HttpServletRequest
    ): List<com.streetstracker.gpx.LifeMapTrackDto> =
        activityService.getLifeMapChunks(limit, offset, userId = currentUserId(request) ?: 1L)

    @GetMapping("/tracks/batch")
    fun tracksBatch(
        @RequestParam ids: String,
        @RequestParam(defaultValue = "0.0002") tolerance: Double
    ): Map<Long, List<TrackPoint>> {
        val parsedIds = ids.split(",").mapNotNull { it.trim().toLongOrNull() }
        return activityService.getActivityTracksBatch(parsedIds, tolerance)
    }

    @PostMapping("/{id}/trim-spikes")
    fun trimSpikes(
        @PathVariable id: Long,
        @RequestParam(defaultValue = "20.0") maxJumpKm: Double
    ): Map<String, Any> = activityService.trimActivitySpikes(id, maxJumpKm)

    @GetMapping("/{id}/track")
    fun track(
        @PathVariable id: Long,
        @RequestParam(defaultValue = "0.00005") tolerance: Double
    ): List<TrackPoint> =
        activityService.getActivityTrack(id, tolerance)

    @GetMapping("/{id}/streets")
    fun streets(@PathVariable id: Long): List<StreetCoverageDto> =
        activityService.getActivityStreets(id)

    @PostMapping("/{id}/recalculate")
    fun recalculateActivity(@PathVariable id: Long): Map<String, Int> {
        val updated = streetCoverageService?.recalculateNearActivityIds(listOf(id)) ?: 0
        return mapOf("updatedSegments" to updated)
    }

    @PostMapping("/upload")
    fun upload(
        @RequestParam("files") files: List<MultipartFile>,
        request: HttpServletRequest
    ): ResponseEntity<ImportSummary> {
        val summary = activityService.uploadFiles(files, userId = currentUserId(request) ?: 1L)
        return if (summary.imported == 0 && summary.skippedDuplicates > 0) {
            ResponseEntity.status(HttpStatus.CONFLICT).body(summary)
        } else {
            ResponseEntity.ok(summary)
        }
    }

    @DeleteMapping
    fun deleteBatch(@RequestBody request: BatchDeleteRequest): Map<String, Int> =
        mapOf("deleted" to activityService.deleteActivities(request.ids))

    @DeleteMapping("/all")
    fun deleteAll(): Map<String, Int> =
        mapOf("deleted" to activityService.deleteAllActivities())
}
