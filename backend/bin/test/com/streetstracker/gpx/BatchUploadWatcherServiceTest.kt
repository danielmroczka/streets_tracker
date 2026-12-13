package com.streetstracker.gpx

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import org.mockito.Mockito.mock
import org.springframework.jdbc.core.JdbcTemplate
import java.nio.file.Files
import java.nio.file.Path

class BatchUploadWatcherServiceTest {

    @TempDir
    lateinit var tempDir: Path

    @Test
    fun `retryErrors moves files from error dir back to upload dir`() {
        val uploadDir = tempDir.resolve("upload")
        val errorDir = tempDir.resolve("error")
        Files.createDirectories(uploadDir)
        Files.createDirectories(errorDir)
        val failedFile = errorDir.resolve("bad_activity.gpx")
        Files.writeString(failedFile, "<gpx/>")

        val service = BatchUploadWatcherService(
            gpxParser = GpxParser(),
            tcxParser = TcxParser(),
            jdbcTemplate = mock(JdbcTemplate::class.java),
            initialEnabled = false,
            uploadDirPath = uploadDir.toString(),
            eventPublisher = null
        )

        val status = service.retryErrors()
        assertTrue(Files.exists(uploadDir.resolve("bad_activity.gpx")))
        assertTrue(!Files.exists(failedFile))
        assertEquals(1, status.pendingCount)
    }

    @Test
    fun `clearAllFiles removes files from upload, completed, and error dirs`() {
        val uploadDir = tempDir.resolve("upload")
        val completedDir = tempDir.resolve("completed")
        val errorDir = tempDir.resolve("error")
        Files.createDirectories(uploadDir)
        Files.createDirectories(completedDir)
        Files.createDirectories(errorDir)
        Files.writeString(uploadDir.resolve("a.gpx"), "<gpx/>")
        Files.writeString(completedDir.resolve("b.gpx"), "<gpx/>")
        Files.writeString(errorDir.resolve("c.gpx"), "<gpx/>")

        val service = BatchUploadWatcherService(
            gpxParser = GpxParser(),
            tcxParser = TcxParser(),
            jdbcTemplate = mock(JdbcTemplate::class.java),
            initialEnabled = false,
            uploadDirPath = uploadDir.toString(),
            eventPublisher = null
        )

        val status = service.clearAllFiles()
        assertEquals(0, status.pendingCount)
        assertEquals(0L, status.diskUsageBytes)
    }
}
