package com.streetstracker.api

import com.streetstracker.admin.RuntimeConfigService
import com.streetstracker.coverage.StreetCoverageDto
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
    private val runtimeConfigService: RuntimeConfigService
) {

    @GetMapping("/count")
    fun count(): Map<String, Long> = mapOf("count" to activityService.countActivities())

    @GetMapping
    fun list(
        @RequestParam(required = false) limit: Int?,
        @RequestParam(defaultValue = "0") offset: Int,
        @RequestParam(required = false) from: String?,
        @RequestParam(required = false) to: String?
    ): List<ActivityDto> = activityService.listActivities(
        limit = limit ?: runtimeConfigService.getActivityListDefaultLimit(),
        offset = offset,
        from = from,
        to = to
    )

    @GetMapping("/lifemap")
    fun lifeMap(): List<List<TrackPoint>> = activityService.getLifeMapTracks()

    @GetMapping("/lifemap/chunks")
    fun lifeMapChunks(
        @RequestParam(defaultValue = "150") limit: Int,
        @RequestParam(defaultValue = "0") offset: Int
    ): List<com.streetstracker.gpx.LifeMapTrackDto> =
        activityService.getLifeMapChunks(limit, offset)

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

    @PostMapping("/upload")
    fun upload(@RequestParam("files") files: List<MultipartFile>): ResponseEntity<ImportSummary> {
        val summary = activityService.uploadFiles(files)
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
