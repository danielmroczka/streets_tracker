package com.streetstracker.api

import com.streetstracker.gpx.BatchUploadStatusDto
import com.streetstracker.gpx.BatchUploadWatcherService
import com.streetstracker.gpx.GpxImportService
import com.streetstracker.gpx.ImportSummary
import jakarta.validation.Valid
import jakarta.validation.constraints.NotBlank
import org.springframework.web.bind.annotation.DeleteMapping
import org.springframework.web.bind.annotation.GetMapping
import org.springframework.web.bind.annotation.PostMapping
import org.springframework.web.bind.annotation.RequestBody
import org.springframework.web.bind.annotation.RequestMapping
import org.springframework.web.bind.annotation.RequestParam
import org.springframework.web.bind.annotation.RestController
import org.springframework.web.multipart.MultipartFile
import java.nio.file.Files
import java.nio.file.Path

data class GpxImportRequest(
    @field:NotBlank
    val directoryPath: String
)

@RestController
@RequestMapping("/api/v1")
class ImportController(
    private val gpxImportService: GpxImportService,
    private val batchUploadWatcherService: BatchUploadWatcherService
) {

    @PostMapping("/import/gpx")
    fun importGpxDirectory(@Valid @RequestBody request: GpxImportRequest): ImportSummary =
        gpxImportService.importDirectory(Path.of(request.directoryPath))

    @GetMapping("/batch-upload/status")
    fun batchStatus(): BatchUploadStatusDto = batchUploadWatcherService.getStatus()

    @PostMapping("/batch-upload/toggle")
    fun batchToggle(@RequestParam enabled: Boolean): BatchUploadStatusDto =
        batchUploadWatcherService.setEnabled(enabled)

    @PostMapping("/batch-upload/trigger")
    fun batchTrigger(): BatchUploadStatusDto {
        Thread.startVirtualThread { batchUploadWatcherService.processUploadFolder() }
        return batchUploadWatcherService.getStatus()
    }

    @PostMapping("/batch-upload/retry-errors")
    fun batchRetryErrors(): BatchUploadStatusDto = batchUploadWatcherService.retryErrors()

    @PostMapping("/batch-upload/stop")
    fun batchStop(): BatchUploadStatusDto = batchUploadWatcherService.requestStop()

    @PostMapping("/batch-upload/enqueue")
    fun batchEnqueue(
        @RequestParam("files") files: List<MultipartFile>,
        request: jakarta.servlet.http.HttpServletRequest
    ): org.springframework.http.ResponseEntity<Any> {
        val user = com.streetstracker.auth.AuthRequestHelper.currentUser(request)
        if (user != null) {
            batchUploadWatcherService.setBatchUserId(user.id)
        }
        val uploadDir = Path.of(batchUploadWatcherService.getStatus().uploadDir)
        return try {
            Files.createDirectories(uploadDir)
            for (file in files) {
                val name = sanitizeUploadFilename(file.originalFilename)
                Files.write(uploadDir.resolve(name), file.bytes)
            }
            org.springframework.http.ResponseEntity.ok(batchUploadWatcherService.getStatus())
        } catch (ex: java.nio.file.AccessDeniedException) {
            org.springframework.http.ResponseEntity.status(org.springframework.http.HttpStatus.FORBIDDEN)
                .body(mapOf("error" to "Batch upload directory is not writable: ${ex.message}"))
        } catch (ex: java.io.IOException) {
            org.springframework.http.ResponseEntity.status(org.springframework.http.HttpStatus.INTERNAL_SERVER_ERROR)
                .body(mapOf("error" to "Failed to store uploaded file: ${ex.message}"))
        }
    }

    internal fun sanitizeUploadFilename(originalFilename: String?): String {
        val raw = originalFilename?.trim().orEmpty()
        val baseName = raw.substringAfterLast('/').substringAfterLast('\\').trim()
        return if (baseName.isBlank() || baseName == "." || baseName == "..") {
            "upload_${System.currentTimeMillis()}.gpx"
        } else {
            baseName
        }
    }

    @DeleteMapping("/batch-upload/files")
    fun batchClearFiles(): BatchUploadStatusDto = batchUploadWatcherService.clearAllFiles()
}
