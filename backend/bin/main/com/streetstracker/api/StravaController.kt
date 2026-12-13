package com.streetstracker.api

import com.streetstracker.strava.StravaSyncService
import com.streetstracker.strava.StravaSyncStatusDto
import org.springframework.http.MediaType
import org.springframework.http.ResponseEntity
import org.springframework.web.bind.annotation.GetMapping
import org.springframework.web.bind.annotation.PostMapping
import org.springframework.web.bind.annotation.RequestBody
import org.springframework.web.bind.annotation.RequestMapping
import org.springframework.web.bind.annotation.RequestParam
import org.springframework.web.bind.annotation.RestController

data class StravaConfigRequest(
    val clientId: String? = null,
    val clientSecret: String? = null,
    val refreshToken: String? = null,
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
        stravaSyncService.updateConfig(
            clientId = request.clientId,
            clientSecret = request.clientSecret,
            refreshToken = request.refreshToken,
            accessToken = request.accessToken,
            autoSyncEnabled = request.autoSyncEnabled
        )
        return stravaSyncService.getStatus()
    }

    @GetMapping("/oauth/callback", produces = [MediaType.TEXT_HTML_VALUE])
    fun oauthCallback(@RequestParam(required = false) code: String?): ResponseEntity<String> {
        if (code.isNullOrBlank()) {
            return ResponseEntity.badRequest().body("<h3>Missing authorization code from Strava.</h3>")
        }
        val ok = stravaSyncService.exchangeAuthorizationCode(code)
        return if (ok) {
            ResponseEntity.ok("<h3>Strava connected! You can close this tab and return to Streets Tracker.</h3>")
        } else {
            ResponseEntity.badRequest().body("<h3>Failed to exchange Strava code. Check Client ID & Secret.</h3>")
        }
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
