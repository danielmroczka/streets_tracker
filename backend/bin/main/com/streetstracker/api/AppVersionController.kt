package com.streetstracker.api

import org.springframework.beans.factory.annotation.Value
import org.springframework.core.io.FileSystemResource
import org.springframework.core.io.Resource
import org.springframework.http.HttpHeaders
import org.springframework.http.MediaType
import org.springframework.http.ResponseEntity
import org.springframework.web.bind.annotation.GetMapping
import org.springframework.web.bind.annotation.RequestMapping
import org.springframework.web.bind.annotation.RestController
import java.nio.file.Files
import java.nio.file.Path

data class AppVersionDto(
    val version: String,
    val buildNumber: Int,
    val apkAvailable: Boolean,
    val apkUrl: String,
    val releaseNotes: String
)

@RestController
@RequestMapping("/api/v1/app")
class AppVersionController(
    @param:Value("\${streets-tracker.app.version:0.6.0}")
    private val appVersion: String,
    @param:Value("\${streets-tracker.app.build-number:6}")
    private val buildNumber: Int,
    @param:Value("\${streets-tracker.app.releases-dir:./data/releases}")
    private val releasesDir: String
) {

    private fun resolveApkPath(): Path {
        val primary = Path.of(releasesDir, "streets-tracker-latest.apk")
        if (Files.isRegularFile(primary)) return primary
        val fallback = Path.of("backend", "data", "releases", "streets-tracker-latest.apk")
        return if (Files.isRegularFile(fallback)) fallback else primary
    }

    @GetMapping("/version")
    fun version(): AppVersionDto {
        val apkPath = resolveApkPath()
        val apkAvailable = Files.isRegularFile(apkPath)
        return AppVersionDto(
            version = appVersion,
            buildNumber = buildNumber,
            apkAvailable = apkAvailable,
            apkUrl = "/api/v1/app/android/latest.apk",
            releaseNotes = "Autonomous import pipeline, Route Optimizer modes, Walked roads overlay, and PWA/APK self-update."
        )
    }

    @GetMapping("/android/latest.apk")
    fun downloadLatestApk(): ResponseEntity<Resource> {
        val apkPath = resolveApkPath()
        if (!Files.isRegularFile(apkPath)) {
            return ResponseEntity.notFound().build()
        }
        return ResponseEntity.ok()
            .header(HttpHeaders.CONTENT_DISPOSITION, "attachment; filename=\"streets-tracker-latest.apk\"")
            .contentType(MediaType.parseMediaType("application/vnd.android.package-archive"))
            .body(FileSystemResource(apkPath))
    }
}
