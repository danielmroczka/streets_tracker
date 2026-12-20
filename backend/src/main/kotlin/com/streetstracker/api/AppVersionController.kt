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
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

data class AppVersionDto(
    val version: String,
    val buildNumber: Int,
    val apkAvailable: Boolean,
    val apkUrl: String,
    val releaseNotes: String,
    val apkBuiltAt: String? = null
)

data class ApkBuildStatusDto(
    val running: Boolean,
    val lastError: String? = null
)

@RestController
@RequestMapping("/api/v1/app")
class AppVersionController(
    @param:Value("\${streets-tracker.app.version:0.8.0}")
    private val appVersion: String,
    @param:Value("\${streets-tracker.app.build-number:8}")
    private val buildNumber: Int,
    @param:Value("\${streets-tracker.app.releases-dir:./data/releases}")
    private val releasesDir: String
) {

    private val apkBuilding = AtomicBoolean(false)
    private val lastBuildError = AtomicReference<String?>(null)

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
        val builtAt = if (apkAvailable) {
            runCatching { Files.getLastModifiedTime(apkPath).toInstant().toString() }.getOrNull()
        } else null
        return AppVersionDto(
            version = appVersion,
            buildNumber = buildNumber,
            apkAvailable = apkAvailable,
            apkUrl = "/api/v1/app/android/latest.apk",
            releaseNotes = "Autonomous import pipeline, Route Optimizer modes, Walked roads overlay, and PWA/APK self-update.",
            apkBuiltAt = builtAt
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

    @org.springframework.web.bind.annotation.PostMapping("/android/build")
    fun triggerApkBuild(): ApkBuildStatusDto {
        if (!apkBuilding.compareAndSet(false, true)) {
            return ApkBuildStatusDto(running = true, lastError = lastBuildError.get())
        }
        lastBuildError.set(null)
        Thread.startVirtualThread {
            try {
                val script = if (Files.isRegularFile(Path.of("scripts/build_android_apk.sh"))) {
                    "scripts/build_android_apk.sh"
                } else {
                    "../scripts/build_android_apk.sh"
                }
                val proc = ProcessBuilder("bash", script, appVersion, buildNumber.toString())
                    .redirectErrorStream(true)
                    .start()
                val output = proc.inputStream.bufferedReader().readText()
                val code = proc.waitFor()
                if (code != 0) {
                    lastBuildError.set("Build failed (exit $code): ${output.takeLast(300)}")
                }
            } catch (e: Exception) {
                lastBuildError.set("Build failed: ${e.message}")
            } finally {
                apkBuilding.set(false)
            }
        }
        return ApkBuildStatusDto(running = true, lastError = null)
    }

    @GetMapping("/android/build/status")
    fun apkBuildStatus(): ApkBuildStatusDto =
        ApkBuildStatusDto(running = apkBuilding.get(), lastError = lastBuildError.get())
}
