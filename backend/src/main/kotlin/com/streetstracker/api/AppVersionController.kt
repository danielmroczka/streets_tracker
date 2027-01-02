package com.streetstracker.api

import org.slf4j.LoggerFactory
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
    @param:Value("\${streets-tracker.app.version:0.9.3}")
    private val appVersion: String,
    @param:Value("\${streets-tracker.app.build-number:12}")
    private val buildNumber: Int,
    @param:Value("\${streets-tracker.app.releases-dir:./data/releases}")
    private val releasesDir: String
) {

    private val log = LoggerFactory.getLogger(javaClass)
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
    fun triggerApkBuild(
        @org.springframework.web.bind.annotation.RequestParam(required = false) apiUrl: String?,
        request: jakarta.servlet.http.HttpServletRequest
    ): ResponseEntity<Any> {
        val user = com.streetstracker.auth.AuthRequestHelper.currentUser(request)
        if (user == null || (user.id != 1L && !user.role.equals("ADMIN", ignoreCase = true))) {
            log.warn("APK build denied (user={} remoteAddr={} apiUrlParam={})", user?.username ?: "anonymous", request.remoteAddr, apiUrl)
            return ResponseEntity.status(403).body(mapOf("error" to "Admin access required"))
        }
        val inferredApiUrl = "${request.scheme}://${request.serverName}:${request.serverPort}/api/v1"
        val targetApiUrl = apiUrl?.trim()
            ?.takeIf { it.startsWith("http://") || it.startsWith("https://") }
            ?: inferredApiUrl
        log.info("APK build requested (user={} remoteAddr={} apiUrlParam={} targetApiUrl={})", user.username, request.remoteAddr, apiUrl, targetApiUrl)
        if (!apkBuilding.compareAndSet(false, true)) {
            log.warn("APK build requested while another build is already running (version={} build={})", appVersion, buildNumber)
            return ResponseEntity.ok(ApkBuildStatusDto(running = true, lastError = lastBuildError.get()))
        }
        lastBuildError.set(null)
        val startedAtMs = System.currentTimeMillis()
        Thread.startVirtualThread {
            try {
                val script = if (Files.isRegularFile(Path.of("scripts/build_android_apk.sh"))) {
                    "scripts/build_android_apk.sh"
                } else {
                    "../scripts/build_android_apk.sh"
                }
                log.info("APK build started (version={} build={} apiUrl={} script={})", appVersion, buildNumber, targetApiUrl, script)
                val proc = ProcessBuilder("bash", script, appVersion, buildNumber.toString(), targetApiUrl)
                    .redirectErrorStream(true)
                    .start()
                val tailBuf = ArrayDeque<String>(60)
                val readerThread = Thread.ofVirtual().start {
                    runCatching {
                        proc.inputStream.bufferedReader().useLines { lines ->
                            lines.forEach { line ->
                                synchronized(tailBuf) {
                                    if (tailBuf.size >= 60) tailBuf.removeFirst()
                                    tailBuf.addLast(line)
                                }
                            }
                        }
                    }
                }
                val finished = proc.waitFor(20, java.util.concurrent.TimeUnit.MINUTES)
                if (!finished) {
                    proc.destroyForcibly()
                    readerThread.join(2000)
                    lastBuildError.set("Build timed out after 20 minutes")
                    log.warn("APK build timed out (version={} build={})", appVersion, buildNumber)
                    return@startVirtualThread
                }
                readerThread.join(5000)
                val code = proc.exitValue()
                val elapsedMs = System.currentTimeMillis() - startedAtMs
                if (code != 0) {
                    val tail = synchronized(tailBuf) { tailBuf.joinToString("\n").takeLast(300) }
                    lastBuildError.set("Build failed (exit $code): $tail")
                    log.warn("APK build failed (version={} build={} exit={} duration={}ms): {}", appVersion, buildNumber, code, elapsedMs, tail)
                } else {
                    log.info("APK build finished successfully (version={} build={} duration={}ms)", appVersion, buildNumber, elapsedMs)
                }
            } catch (e: Exception) {
                val elapsedMs = System.currentTimeMillis() - startedAtMs
                lastBuildError.set("Build failed: ${e.message}")
                log.error("APK build aborted with exception (version={} build={} duration={}ms): {}", appVersion, buildNumber, elapsedMs, e.message)
            } finally {
                apkBuilding.set(false)
            }
        }
        return ResponseEntity.ok(ApkBuildStatusDto(running = true, lastError = null))
    }

    @GetMapping("/android/build/status")
    fun apkBuildStatus(): ApkBuildStatusDto =
        ApkBuildStatusDto(running = apkBuilding.get(), lastError = lastBuildError.get())
}
