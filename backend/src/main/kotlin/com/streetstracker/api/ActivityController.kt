package com.streetstracker.api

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
    private val activityService: ActivityService
) {

    @GetMapping
    fun list(): List<ActivityDto> = activityService.listActivities()

    @GetMapping("/{id}/track")
    fun track(@PathVariable id: Long): List<TrackPoint> =
        activityService.getActivityTrack(id)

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
}
