package com.streetstracker.gpx

import com.streetstracker.events.ActivitiesImportedEvent
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test
import org.mockito.ArgumentMatchers.any
import org.mockito.ArgumentMatchers.anyString
import org.mockito.ArgumentMatchers.eq
import org.mockito.Mockito.mock
import org.mockito.Mockito.verify
import org.mockito.Mockito.`when`
import org.springframework.context.ApplicationEventPublisher
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.mock.web.MockMultipartFile

class ActivityServiceTest {

    @Test
    fun `uploadFiles imports valid GPX and publishes ActivitiesImportedEvent`() {
        val jdbc = mock(JdbcTemplate::class.java)
        val publisher = mock(ApplicationEventPublisher::class.java)
        val service = ActivityService(jdbc, GpxParser(), TcxParser(), publisher)

        val gpxXml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <gpx version="1.1">
              <trk>
                <name>Test Walk</name>
                <type>walking</type>
                <trkseg>
                  <trkpt lat="52.2300" lon="21.0100"/>
                  <trkpt lat="52.2310" lon="21.0110"/>
                </trkseg>
              </trk>
            </gpx>
        """.trimIndent()

        `when`(
            jdbc.queryForObject(
                eq("SELECT COUNT(*) FROM activities WHERE file_hash = ?"),
                eq(Int::class.java),
                anyString()
            )
        ).thenReturn(0)

        `when`(
            jdbc.queryForObject(
                org.mockito.ArgumentMatchers.contains("INSERT INTO activities"),
                eq(Long::class.java),
                any(), any(), any(), any(), any(), any()
            )
        ).thenReturn(101L)

        val file = MockMultipartFile("files", "walk.gpx", "application/gpx+xml", gpxXml.toByteArray())
        val summary = service.uploadFiles(listOf(file))

        assertEquals(1, summary.imported)
        assertEquals(0, summary.skippedDuplicates)
        assertEquals(0, summary.skippedInvalid)
        verify(publisher).publishEvent(ActivitiesImportedEvent(listOf(101L)))
    }
}
