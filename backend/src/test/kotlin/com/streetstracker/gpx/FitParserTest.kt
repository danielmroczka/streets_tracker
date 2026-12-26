package com.streetstracker.gpx

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder

class FitParserTest {

    private fun toSemicircles(deg: Double): Int =
        (deg * (2147483648.0 / 180.0)).toInt()

    @Test
    fun `parses valid FIT binary with record points and sport`() {
        val data = ByteArrayOutputStream()

        // Definition for local 0 -> global 20 (Record): field 0 (lat, 4B), field 1 (lon, 4B)
        data.write(0x40) // def local 0
        data.write(0x00) // reserved
        data.write(0x00) // little-endian
        data.write(byteArrayOf(20, 0)) // global 20
        data.write(2) // 2 fields
        data.write(byteArrayOf(0, 4, 0x85.toByte())) // position_lat
        data.write(byteArrayOf(1, 4, 0x85.toByte())) // position_long

        // Data 1
        data.write(0x00)
        data.write(ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN).putInt(toSemicircles(50.0614)).putInt(toSemicircles(19.9366)).array())
        // Data 2
        data.write(0x00)
        data.write(ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN).putInt(toSemicircles(50.0624)).putInt(toSemicircles(19.9376)).array())

        val payload = data.toByteArray()
        val header = ByteBuffer.allocate(14).order(ByteOrder.LITTLE_ENDIAN)
            .put(14.toByte())
            .put(0x10.toByte())
            .putShort(2100.toShort())
            .putInt(payload.size)
            .put(".FIT".toByteArray(Charsets.US_ASCII))
            .putShort(0.toShort())
            .array()

        val fitBytes = header + payload
        val parsed = FitParser().parse(ByteArrayInputStream(fitBytes), "Morning Walk")

        assertEquals("Morning Walk", parsed.name)
        assertEquals(2, parsed.points.size)
        assertEquals(50.0614, parsed.points[0].lat, 0.0001)
        assertEquals(19.9366, parsed.points[0].lon, 0.0001)
        // Missing sport stays null so ActivityTypeFilter decides instead of bypassing as "walking".
        assertEquals(null, parsed.activityType)
    }
}
