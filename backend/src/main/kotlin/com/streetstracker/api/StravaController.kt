package com.streetstracker.api

import com.streetstracker.strava.StravaSyncService
import com.streetstracker.strava.StravaSyncStatusDto
import org.springframework.web.bind.annotation.GetMapping
import org.springframework.web.bind.annotation.PostMapping
import org.springframework.web.bind.annotation.RequestBody
import org.springframework.web.bind.annotation.RequestMapping
import org.springframework.web.bind.annotation.RestController

data class StravaConfigRequest(
    val accessToken: String? = null,
    val autoSyncEnabled: Boolean = false
)

@RestController
@RequestMapping("/api/v1/strava")
class StravaController(
    private val stravaSyncService: StravaSyncService
) {

    @GetMapping("/status")
    fun status(): StravaSyncStatusDto = stravaSyncService.getStatus()

    @PostMapping("/config")
    fun config(@RequestBody request: StravaConfigRequest): StravaSyncStatusDto {
        stravaSyncService.updateConfig(request.accessToken, request.autoSyncEnabled)
        return stravaSyncService.getStatus()
    }

    @PostMapping("/sync/start")
    fun start(): StravaSyncStatusDto = stravaSyncService.startOrResume()

    @PostMapping("/sync/pause")
    fun pause(): StravaSyncStatusDto = stravaSyncService.pause()

    @PostMapping("/sync/restart")
    fun restart(): StravaSyncStatusDto = stravaSyncService.restart()

    @PostMapping("/sync/retry")
    fun retry(): StravaSyncStatusDto = stravaSyncService.retry()
}
