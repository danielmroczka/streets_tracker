package com.streetstracker.gpx

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Test
import java.time.Instant

class GpxParserTest {

    private val parser = GpxParser()

    @Test
    fun `parses valid GPX trackpoints and metadata`() {
        val gpx = """
            <?xml version="1.0" encoding="UTF-8"?>
            <gpx version="1.1" creator="StravaGPX">
              <metadata>
                <time>2026-10-15T08:30:00Z</time>
              </metadata>
              <trk>
                <name>Morning Walk</name>
                <type>walking</type>
                <trkseg>
                  <trkpt lat="52.2297" lon="21.0122"><ele>100</ele></trkpt>
                  <trkpt lat="52.2300" lon="21.0130"><ele>101</ele></trkpt>
                  <trkpt lat="52.2305" lon="21.0140"><ele>102</ele></trkpt>
                </trkseg>
              </trk>
            </gpx>
        """.trimIndent()

        val result = parser.parse(gpx.byteInputStream())

        assertEquals("Morning Walk", result.name)
        assertEquals("walking", result.activityType)
        assertEquals(Instant.parse("2026-10-15T08:30:00Z"), result.startedAt)
        assertEquals(3, result.points.size)
        assertNotNull(result.points.first())
        assertEquals(52.2297, result.points[0].lat)
        assertEquals(21.0122, result.points[0].lon)
    }

    @Test
    fun `maps Strava numeric activity types and drops out-of-range coordinates`() {
        val gpx = """
            <?xml version="1.0" encoding="UTF-8"?>
            <gpx version="1.1" creator="StravaGPX">
              <trk>
                <name>Numeric Walk</name>
                <type>10</type>
                <trkseg>
                  <trkpt lat="50.0647" lon="19.9450" />
                  <trkpt lat="95.0" lon="19.9450" />
                  <trkpt lat="50.0650" lon="19.9460" />
                </trkseg>
              </trk>
            </gpx>
        """.trimIndent()

        val result = parser.parse(gpx.byteInputStream())
        assertEquals("walk", result.activityType)
        assertEquals(2, result.points.size)
        assertEquals("run", parser.parse("<gpx><trk><type>9</type></trk></gpx>".byteInputStream()).activityType)
        assertEquals("hike", parser.parse("<gpx><trk><type>4</type></trk></gpx>".byteInputStream()).activityType)
        assertEquals("ride", parser.parse("<gpx><trk><type>1</type></trk></gpx>".byteInputStream()).activityType)
        assertEquals("virtualrun", parser.parse("<gpx><trk><type>53</type></trk></gpx>".byteInputStream()).activityType)
    }
}
