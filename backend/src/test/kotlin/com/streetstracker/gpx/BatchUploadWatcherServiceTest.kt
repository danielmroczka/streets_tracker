package com.streetstracker.gpx

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import org.mockito.ArgumentMatchers.any
import org.mockito.ArgumentMatchers.anyLong
import org.mockito.ArgumentMatchers.anyString
import org.mockito.ArgumentMatchers.contains
import org.mockito.ArgumentMatchers.eq
import org.mockito.Mockito.mock
import org.mockito.Mockito.verify
import org.mockito.Mockito.`when`
import org.springframework.jdbc.core.JdbcTemplate
import java.nio.file.Files
import java.nio.file.Path
import java.security.MessageDigest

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

    @Test
    fun `inserts resolved walking type for rescued OTHER activity and freezes elapsedMs after finish`() {
        val uploadDir = tempDir.resolve("upload")
        Files.createDirectories(uploadDir)
        val gpx = """
            <?xml version="1.0" encoding="UTF-8"?>
            <gpx version="1.1">
              <trk>
                <name>Mystery Walk</name>
                <type>OTHER</type>
                <trkseg>
                  <trkpt lat="50.0647" lon="19.9450"><time>2026-10-15T08:00:00Z</time></trkpt>
                  <trkpt lat="50.0700" lon="19.9500"><time>2026-10-15T08:15:00Z</time></trkpt>
                </trkseg>
              </trk>
            </gpx>
        """.trimIndent()
        Files.writeString(uploadDir.resolve("other_walk.gpx"), gpx)

        val jdbc = mock(JdbcTemplate::class.java)
        `when`(jdbc.queryForList(anyString(), eq(String::class.java), anyLong())).thenReturn(emptyList())
        `when`(
            jdbc.queryForObject(
                contains("ST_HausdorffDistance"),
                eq(Int::class.java),
                any(), any(), any(), any(), any(), any(), any()
            )
        ).thenReturn(0)
        `when`(
            jdbc.queryForObject(
                contains("INSERT INTO activities"),
                eq(Long::class.java),
                any(), any(), eq("walking"), any(), any(), any(), any()
            )
        ).thenReturn(42L)

        val service = BatchUploadWatcherService(
            gpxParser = GpxParser(),
            tcxParser = TcxParser(),
            jdbcTemplate = jdbc,
            initialEnabled = true,
            uploadDirPath = uploadDir.toString(),
            eventPublisher = null
        )

        service.processUploadFolder()
        val afterFirst = service.getStatus()
        assertEquals(1, afterFirst.addedCount)
        assertEquals(0, afterFirst.processingCount)
        assertEquals(0, afterFirst.errorCount)
        verify(jdbc).queryForObject(
            contains("INSERT INTO activities"),
            eq(Long::class.java),
            any(), any(), eq("walking"), any(), any(), any(), any()
        )
        Thread.sleep(30)
        val afterWait = service.getStatus()
        assertEquals(afterFirst.elapsedMs, afterWait.elapsedMs)
    }

    @Test
    fun `counts exact-hash duplicates and caps recentErrors`() {
        val uploadDir = tempDir.resolve("upload")
        Files.createDirectories(uploadDir)
        val dupGpx = """
            <gpx><trk><type>walking</type><trkseg>
              <trkpt lat="50.0" lon="19.9" /><trkpt lat="50.01" lon="19.91" />
            </trkseg></trk></gpx>
        """.trimIndent()
        val dupBytes = dupGpx.toByteArray(Charsets.UTF_8)
        val dupHash = MessageDigest.getInstance("SHA-256").digest(dupBytes).joinToString("") { "%02x".format(it) }
        Files.write(uploadDir.resolve("dup.gpx"), dupBytes)
        for (i in 0 until BatchUploadWatcherService.MAX_RECENT_ERRORS + 10) {
            Files.writeString(uploadDir.resolve("bad_$i.gpx"), "<gpx/>")
        }

        val jdbc = mock(JdbcTemplate::class.java)
        `when`(jdbc.queryForList(anyString(), eq(String::class.java), anyLong())).thenReturn(listOf(dupHash))

        val service = BatchUploadWatcherService(
            gpxParser = GpxParser(),
            tcxParser = TcxParser(),
            jdbcTemplate = jdbc,
            initialEnabled = true,
            uploadDirPath = uploadDir.toString(),
            eventPublisher = null
        )

        service.processUploadFolder()
        val status = service.getStatus()
        assertEquals(1, status.duplicatedCount)
        assertEquals(0, status.addedCount)
        assertEquals(BatchUploadWatcherService.MAX_RECENT_ERRORS + 10, status.errorCount)
        assertEquals(BatchUploadWatcherService.MAX_RECENT_ERRORS, status.recentErrors.size)
    }

    @Test
    fun `processes files across multiple chunks without losing deduplication`() {
        val uploadDir = tempDir.resolve("upload")
        Files.createDirectories(uploadDir)
        val totalFiles = BatchUploadWatcherService.PARSE_CHUNK_SIZE + 5
        val gpx = """
            <gpx><trk><type>walking</type><trkseg>
              <trkpt lat="50.0" lon="19.9" /><trkpt lat="50.01" lon="19.91" />
            </trkseg></trk></gpx>
        """.trimIndent()
        for (i in 0 until totalFiles) {
            Files.writeString(uploadDir.resolve("same_$i.gpx"), gpx)
        }

        val jdbc = mock(JdbcTemplate::class.java)
        `when`(jdbc.queryForList(anyString(), eq(String::class.java), anyLong())).thenReturn(emptyList())
        `when`(
            jdbc.queryForObject(
                contains("INSERT INTO activities"),
                eq(Long::class.java),
                any(), any(), eq("walking"), any(), any(), any(), any()
            )
        ).thenReturn(100L)

        val service = BatchUploadWatcherService(
            gpxParser = GpxParser(),
            tcxParser = TcxParser(),
            jdbcTemplate = jdbc,
            initialEnabled = true,
            uploadDirPath = uploadDir.toString(),
            eventPublisher = null
        )

        service.processUploadFolder()
        val status = service.getStatus()
        assertEquals(totalFiles, status.completedCount)
        assertEquals(1, status.addedCount)
        assertEquals(totalFiles - 1, status.duplicatedCount)
        assertEquals(0, status.errorCount)
    }
}
