package com.streetstracker.api

import com.streetstracker.auth.AuthRequestHelper
import com.streetstracker.strava.StravaSyncService
import com.streetstracker.strava.StravaSyncStatusDto
import jakarta.servlet.http.HttpServletRequest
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
    fun status(request: HttpServletRequest): StravaSyncStatusDto =
        stravaSyncService.getStatus(AuthRequestHelper.currentUser(request)?.id ?: 1L)

    @PostMapping("/config")
    fun config(@RequestBody requestBody: StravaConfigRequest, request: HttpServletRequest): StravaSyncStatusDto {
        val userId = AuthRequestHelper.currentUser(request)?.id ?: 1L
        stravaSyncService.updateConfig(
            userId = userId,
            clientId = requestBody.clientId,
            clientSecret = requestBody.clientSecret,
            refreshToken = requestBody.refreshToken,
            accessToken = requestBody.accessToken,
            autoSyncEnabled = requestBody.autoSyncEnabled
        )
        return stravaSyncService.getStatus(userId)
    }

    @PostMapping("/oauth/state")
    fun createOAuthState(request: HttpServletRequest): Map<String, String> {
        val userId = AuthRequestHelper.currentUser(request)?.id ?: 1L
        return mapOf("state" to stravaSyncService.createOAuthState(userId))
    }

    @GetMapping("/oauth/callback", produces = [MediaType.TEXT_HTML_VALUE])
    fun oauthCallback(
        @RequestParam(required = false) code: String?,
        @RequestParam(required = false) state: String?
    ): ResponseEntity<String> {
        if (code.isNullOrBlank()) {
            return ResponseEntity.badRequest().body("<h3>Missing authorization code from Strava.</h3>")
        }
        val ok = stravaSyncService.exchangeAuthorizationCode(code, state)
        return if (ok) {
            ResponseEntity.ok("<h3>Strava connected! You can close this tab and return to Streets Tracker.</h3>")
        } else {
            ResponseEntity.badRequest().body("<h3>Failed to exchange Strava code. Check Client ID, Secret, and try connecting again.</h3>")
        }
    }

    @PostMapping("/sync/start")
    fun start(request: HttpServletRequest): StravaSyncStatusDto =
        stravaSyncService.startOrResume(AuthRequestHelper.currentUser(request)?.id ?: 1L)

    @PostMapping("/sync/pause")
    fun pause(request: HttpServletRequest): StravaSyncStatusDto =
        stravaSyncService.pause(AuthRequestHelper.currentUser(request)?.id ?: 1L)

    @PostMapping("/sync/restart")
    fun restart(request: HttpServletRequest): StravaSyncStatusDto =
        stravaSyncService.restart(AuthRequestHelper.currentUser(request)?.id ?: 1L)

    @PostMapping("/sync/retry")
    fun retry(request: HttpServletRequest): StravaSyncStatusDto =
        stravaSyncService.retry(AuthRequestHelper.currentUser(request)?.id ?: 1L)
}
