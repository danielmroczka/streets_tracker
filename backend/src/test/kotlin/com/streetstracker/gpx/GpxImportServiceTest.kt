package com.streetstracker.gpx

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import org.mockito.ArgumentMatchers.any
import org.mockito.ArgumentMatchers.anyString
import org.mockito.ArgumentMatchers.eq
import org.mockito.Mockito.mock
import org.mockito.Mockito.`when`
import org.springframework.jdbc.core.JdbcTemplate
import java.io.ByteArrayOutputStream
import java.nio.file.Files
import java.nio.file.Path
import java.util.zip.GZIPOutputStream

class GpxImportServiceTest {

    @TempDir
    lateinit var tempDir: Path

    @Test
    fun `importDirectory rejects non-directory paths`() {
        val file = tempDir.resolve("not-a-dir.txt")
        Files.writeString(file, "hello")
        val service = GpxImportService(GpxParser(), TcxParser(), mock(JdbcTemplate::class.java))

        assertThrows(IllegalArgumentException::class.java) {
            service.importDirectory(file)
        }
    }

    @Test
    fun `importDirectory classifies imported, duplicate, and invalid files accurately`() {
        val jdbc = mock(JdbcTemplate::class.java)
        val service = GpxImportService(GpxParser(), TcxParser(), jdbc)

        val validGpx = """
            <?xml version="1.0" encoding="UTF-8"?>
            <gpx version="1.1"><trk><name>Walk</name><type>walking</type><trkseg>
              <trkpt lat="52.230" lon="21.010"/><trkpt lat="52.231" lon="21.011"/>
            </trkseg></trk></gpx>
        """.trimIndent()

        val validTcx = """
            <?xml version="1.0" encoding="UTF-8"?>
            <TrainingCenterDatabase><Activities><Activity Sport="Running">
              <Id>2026-12-01T10:00:00Z</Id>
              <Lap><Track>
                <Trackpoint><Position><LatitudeDegrees>52.240</LatitudeDegrees><LongitudeDegrees>21.020</LongitudeDegrees></Position></Trackpoint>
                <Trackpoint><Position><LatitudeDegrees>52.241</LatitudeDegrees><LongitudeDegrees>21.021</LongitudeDegrees></Position></Trackpoint>
              </Track></Lap>
            </Activity></Activities></TrainingCenterDatabase>
        """.trimIndent()

        val rideGpx = validGpx.replace("<type>walking</type>", "<type>cycling</type>")

        Files.writeString(tempDir.resolve("a_valid.gpx"), validGpx)
        val tcxGz = ByteArrayOutputStream().use { out ->
            GZIPOutputStream(out).use { it.write(validTcx.toByteArray()) }
            out.toByteArray()
        }
        Files.write(tempDir.resolve("b_run.tcx.gz"), tcxGz)
        Files.writeString(tempDir.resolve("c_duplicate.gpx"), validGpx)
        Files.writeString(tempDir.resolve("d_cycling.gpx"), rideGpx)
        Files.writeString(tempDir.resolve("e_corrupt.gpx"), "<not-xml")
        Files.writeString(tempDir.resolve("ignored.txt"), "not a track")

        `when`(
            jdbc.queryForObject(
                eq("SELECT COUNT(*) FROM activities WHERE file_hash = ?"),
                eq(Int::class.java),
                anyString()
            )
        ).thenAnswer { invocation ->
            // Simulate first insert succeeds, duplicate fails check, others pass hash check
            0
        }

        // First call returns 0, second 0, third 1 (duplicate), fourth 0, fifth 0
        `when`(
            jdbc.queryForObject(
                eq("SELECT COUNT(*) FROM activities WHERE file_hash = ? AND user_id = ?"),
                eq(Int::class.java),
                anyString(),
                any()
            )
        ).thenReturn(0, 0, 1, 0, 0)

        `when`(
            jdbc.update(
                org.mockito.ArgumentMatchers.contains("INSERT INTO activities"),
                any(), any(), any(), any(), any(), any()
            )
        ).thenReturn(1)

        val summary = service.importDirectory(tempDir)
        assertEquals(5, summary.totalFilesScanned)
        assertEquals(2, summary.imported)
        assertEquals(1, summary.skippedDuplicates)
        assertEquals(2, summary.skippedInvalid)
    }
}
