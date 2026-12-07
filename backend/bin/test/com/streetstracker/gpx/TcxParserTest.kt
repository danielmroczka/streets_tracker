package com.streetstracker.gpx

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test
import java.time.Instant

class TcxParserTest {

    private val parser = TcxParser()

    @Test
    fun `parses TCX with leading whitespace and trackpoints`() {
        val tcx = """
                      <?xml version="1.0" encoding="UTF-8"?>
            <TrainingCenterDatabase xmlns="http://www.garmin.com/xmlschemas/TrainingCenterDatabase/v2">
              <Activities>
                <Activity Sport="WALKING">
                  <Id>2013-04-20T18:22:36Z</Id>
                  <Lap StartTime="2013-04-20T17:44:57Z">
                    <Track>
                      <Trackpoint>
                        <Position>
                          <LatitudeDegrees>54.703053</LatitudeDegrees>
                          <LongitudeDegrees>18.664299</LongitudeDegrees>
                        </Position>
                      </Trackpoint>
                      <Trackpoint>
                        <Position>
                          <LatitudeDegrees>54.702985</LatitudeDegrees>
                          <LongitudeDegrees>18.66484</LongitudeDegrees>
                        </Position>
                      </Trackpoint>
                    </Track>
                  </Lap>
                </Activity>
              </Activities>
            </TrainingCenterDatabase>
        """.trimIndent()

        val result = parser.parse("          $tcx".byteInputStream())

        assertEquals("WALKING", result.activityType)
        assertEquals(Instant.parse("2013-04-20T18:22:36Z"), result.startedAt)
        assertEquals(2, result.points.size)
        assertEquals(54.703053, result.points[0].lat)
        assertEquals(18.664299, result.points[0].lon)
    }
}
