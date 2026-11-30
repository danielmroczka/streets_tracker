package com.streetstracker.api

import com.streetstracker.gpx.ActivityDto
import com.streetstracker.gpx.ActivityService
import com.streetstracker.gpx.ImportSummary
import org.springframework.web.bind.annotation.DeleteMapping
import org.springframework.web.bind.annotation.GetMapping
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

    @PostMapping("/upload")
    fun upload(@RequestParam("files") files: List<MultipartFile>): ImportSummary =
        activityService.uploadFiles(files)

    @DeleteMapping
    fun deleteBatch(@RequestBody request: BatchDeleteRequest): Map<String, Int> =
        mapOf("deleted" to activityService.deleteActivities(request.ids))
}
