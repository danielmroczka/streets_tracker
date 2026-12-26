package com.streetstracker.gpx

import com.streetstracker.events.ActivitiesDeletedEvent
import com.streetstracker.events.ActivitiesImportedEvent
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.mockito.ArgumentMatchers.any
import org.mockito.ArgumentMatchers.anyString
import org.mockito.ArgumentMatchers.eq
import org.mockito.Mockito.mock
import org.mockito.Mockito.never
import org.mockito.Mockito.verify
import org.mockito.Mockito.`when`
import org.springframework.context.ApplicationEventPublisher
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.jdbc.core.RowMapper
import org.springframework.mock.web.MockMultipartFile
import java.io.ByteArrayOutputStream
import java.util.zip.GZIPOutputStream

class ActivityServiceTest {

    private fun validGpx(type: String = "walking", pointCount: Int = 2): ByteArray {
        val pts = (0 until pointCount).joinToString("\n                  ") { i ->
            """<trkpt lat="52.230$i" lon="21.010$i"/>"""
        }
        return """
            <?xml version="1.0" encoding="UTF-8"?>
            <gpx version="1.1">
              <trk>
                <name>Test Walk</name>
                <type>$type</type>
                <trkseg>
                  $pts
                </trkseg>
              </trk>
            </gpx>
        """.trimIndent().toByteArray()
    }

    @Test
    fun `uploadFiles imports valid GPX and publishes ActivitiesImportedEvent`() {
        val jdbc = mock(JdbcTemplate::class.java)
        val publisher = mock(ApplicationEventPublisher::class.java)
        val service = ActivityService(jdbc, GpxParser(), TcxParser(), publisher)

        `when`(
            jdbc.queryForObject(
                eq("SELECT COUNT(*) FROM activities WHERE file_hash = ? AND user_id = ? AND started_at IS NOT NULL"),
                eq(Int::class.java),
                anyString(),
                any()
            )
        ).thenReturn(0)

        `when`(
            jdbc.queryForObject(
                org.mockito.ArgumentMatchers.contains("INSERT INTO activities"),
                eq(Long::class.java),
                any(), any(), any(), any(), any(), any(), any()
            )
        ).thenReturn(101L)

        val file = MockMultipartFile("files", "walk.gpx", "application/gpx+xml", validGpx())
        val summary = service.uploadFiles(listOf(file))

        assertEquals(1, summary.imported)
        assertEquals(0, summary.skippedDuplicates)
        assertEquals(0, summary.skippedInvalid)
        verify(publisher).publishEvent(ActivitiesImportedEvent(listOf(101L)))
    }

    @Test
    fun `uploadFiles skips duplicates, cycling activities, and insufficient trackpoints with ignored log`() {
        val jdbc = mock(JdbcTemplate::class.java)
        val publisher = mock(ApplicationEventPublisher::class.java)
        val service = ActivityService(jdbc, GpxParser(), TcxParser(), publisher)

        val dupBytes = validGpx()
        val dupHash = java.security.MessageDigest.getInstance("SHA-256")
            .digest(dupBytes)
            .joinToString("") { "%02x".format(it) }
        `when`(
            jdbc.queryForList(
                eq("SELECT file_hash FROM activities WHERE user_id = ? AND started_at IS NOT NULL"),
                eq(String::class.java),
                any()
            )
        ).thenReturn(listOf(dupHash))

        val dupFile = MockMultipartFile("files", "dup.gpx", "application/gpx+xml", dupBytes)
        val bikeFile = MockMultipartFile("files", "ride.gpx", "application/gpx+xml", validGpx(type = "cycling"))
        val shortFile = MockMultipartFile("files", "short.gpx", "application/gpx+xml", validGpx(pointCount = 1))

        val summary = service.uploadFiles(listOf(dupFile, bikeFile, shortFile))

        assertEquals(0, summary.imported)
        assertEquals(1, summary.skippedDuplicates)
        assertEquals(2, summary.skippedInvalid)
        verify(publisher, never()).publishEvent(any())

        val ignored = service.getIgnoredImportLog()
        assertEquals(3, ignored.size)
        assertTrue(ignored.any { it.filename == "dup.gpx" && it.reason.contains("Duplicate") })
        assertTrue(ignored.any { it.filename == "ride.gpx" && it.reason.contains("cycling") })
        assertTrue(ignored.any { it.filename == "short.gpx" && it.reason.contains("Insufficient") })

        service.clearIgnoredImportLog()
        assertTrue(service.getIgnoredImportLog().isEmpty())
    }

    @Test
    fun `uploadFiles decompresses gpx gz files before parsing`() {
        val jdbc = mock(JdbcTemplate::class.java)
        val publisher = mock(ApplicationEventPublisher::class.java)
        val service = ActivityService(jdbc, GpxParser(), TcxParser(), publisher)

        `when`(
            jdbc.queryForObject(
                eq("SELECT COUNT(*) FROM activities WHERE file_hash = ? AND user_id = ? AND started_at IS NOT NULL"),
                eq(Int::class.java),
                anyString(),
                any()
            )
        ).thenReturn(0)
        `when`(
            jdbc.queryForObject(
                org.mockito.ArgumentMatchers.contains("INSERT INTO activities"),
                eq(Long::class.java),
                any(), any(), any(), any(), any(), any(), any()
            )
        ).thenReturn(202L)

        val gzipped = ByteArrayOutputStream().use { out ->
            GZIPOutputStream(out).use { gz -> gz.write(validGpx(type = "running")) }
            out.toByteArray()
        }
        val gzFile = MockMultipartFile("files", "morning.gpx.gz", "application/gzip", gzipped)
        val summary = service.uploadFiles(listOf(gzFile))

        assertEquals(1, summary.imported)
        verify(publisher).publishEvent(ActivitiesImportedEvent(listOf(202L)))
    }

    @Test
    fun `deleteActivities handles empty list and batch IDs`() {
        val jdbc = mock(JdbcTemplate::class.java)
        val service = ActivityService(jdbc, GpxParser(), TcxParser(), null)

        assertEquals(0, service.deleteActivities(emptyList()))
        verify(jdbc, never()).update(anyString())

        `when`(jdbc.update(eq("DELETE FROM activities WHERE id IN (?,?)"), eq(10L), eq(20L))).thenReturn(2)
        assertEquals(2, service.deleteActivities(listOf(10L, 20L)))
    }

    @Test
    fun `deleteActivities publishes ActivitiesDeletedEvent when segments are affected`() {
        val jdbc = mock(JdbcTemplate::class.java)
        val publisher = mock(ApplicationEventPublisher::class.java)
        val service = ActivityService(jdbc, GpxParser(), TcxParser(), publisher)

        `when`(
            jdbc.query(
                anyString(),
                any<RowMapper<Long>>(),
                eq(10L)
            )
        ).thenReturn(listOf(100L, 200L))
        `when`(jdbc.update(eq("DELETE FROM activities WHERE id IN (?)"), eq(10L))).thenReturn(1)

        assertEquals(1, service.deleteActivities(listOf(10L)))
        verify(publisher).publishEvent(ActivitiesDeletedEvent(listOf(100L, 200L)))
    }

    @Test
    fun `getActivityTrack clamps tolerance to safe range`() {
        val jdbc = mock(JdbcTemplate::class.java)
        val service = ActivityService(jdbc, GpxParser(), TcxParser(), null)

        `when`(
            jdbc.query(
                anyString(),
                any<RowMapper<TrackPoint>>(),
                eq(0.005),
                eq(7L)
            )
        ).thenReturn(listOf(TrackPoint(52.2, 21.0)))

        val result = service.getActivityTrack(7L, tolerance = 1.0)
        assertEquals(1, result.size)
        verify(jdbc).query(anyString(), any<RowMapper<TrackPoint>>(), eq(0.005), eq(7L))
    }

    @Test
    fun `trimActivitySpikes removes isolated GPS spike points`() {
        val jdbc = mock(JdbcTemplate::class.java)
        val service = ActivityService(jdbc, GpxParser(), TcxParser(), null)

        `when`(
            jdbc.query(
                anyString(),
                any<RowMapper<TrackPoint>>(),
                eq(0.00001),
                eq(42L)
            )
        ).thenReturn(
            listOf(
                TrackPoint(50.044, 19.827),
                TrackPoint(50.045, 19.828),
                TrackPoint(62.000, 12.000), // GPS spike > 1000 km
                TrackPoint(50.046, 19.829)
            )
        )

        val result = service.trimActivitySpikes(42L, maxJumpKm = 20.0)
        assertEquals(42L, result["activityId"])
        assertEquals(1, result["removedPoints"])
        assertEquals(3, result["remainingPoints"])
        verify(jdbc).update(anyString(), anyString(), anyString(), eq(42L))
    }
}
