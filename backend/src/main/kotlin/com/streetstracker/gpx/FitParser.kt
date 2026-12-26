package com.streetstracker.gpx

import org.springframework.stereotype.Component
import java.io.InputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.time.Instant
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.sqrt

@Component
class FitParser {

    private data class FieldDef(val num: Int, val size: Int, val baseType: Int)
    private data class MesgDef(
        val globalMesgNum: Int,
        val littleEndian: Boolean,
        val fields: List<FieldDef>,
        val devDataSize: Int = 0
    )

    companion object {
        private const val FIT_EPOCH_SECONDS = 631065600L // 1989-12-31T00:00:00Z
        private const val SEMICIRCLES_TO_DEGREES = 180.0 / 2147483648.0
    }

    fun parse(input: InputStream, defaultName: String? = null): ParsedGpx {
        val bytes = input.readAllBytes()
        require(bytes.size >= 14) { "Invalid FIT file: too short" }
        val headerSize = bytes[0].toInt() and 0xFF
        require(headerSize >= 12 && bytes.size >= headerSize) { "Invalid FIT header size" }
        require(
            bytes[8] == '.'.code.toByte() &&
                bytes[9] == 'F'.code.toByte() &&
                bytes[10] == 'I'.code.toByte() &&
                bytes[11] == 'T'.code.toByte()
        ) { "Invalid FIT signature" }

        val dataSize = ByteBuffer.wrap(bytes, 4, 4).order(ByteOrder.LITTLE_ENDIAN).int.toLong() and 0xFFFFFFFFL
        val endOffset = minOf(bytes.size.toLong(), headerSize.toLong() + dataSize).toInt()

        val defs = HashMap<Int, MesgDef>()
        val points = mutableListOf<TrackPoint>()
        var startedAt: Instant? = null
        var endedAt: Instant? = null
        var activityType: String? = null

        var pos = headerSize
        while (pos < endOffset) {
            val header = bytes[pos++].toInt() and 0xFF
            if ((header and 0x80) != 0) {
                // Compressed timestamp header
                val localNum = (header ushr 5) and 0x03
                val def = defs[localNum] ?: break
                pos = readDataMessage(bytes, pos, endOffset, def, points, { ts ->
                    if (startedAt == null) startedAt = ts
                    if (endedAt == null || ts.isAfter(endedAt)) endedAt = ts
                }, { sport ->
                    if (activityType == null) activityType = sport
                })
            } else if ((header and 0x40) != 0) {
                // Definition message
                val hasDevFields = (header and 0x20) != 0
                val localNum = header and 0x0F
                if (pos + 5 > endOffset) break
                pos++ // reserved
                val arch = bytes[pos++].toInt() and 0xFF
                val littleEndian = arch == 0
                val globalMesgNum = readUInt16(bytes, pos, littleEndian)
                pos += 2
                val numFields = bytes[pos++].toInt() and 0xFF
                val fields = ArrayList<FieldDef>(numFields)
                for (i in 0 until numFields) {
                    if (pos + 3 > endOffset) break
                    val fNum = bytes[pos++].toInt() and 0xFF
                    val fSize = bytes[pos++].toInt() and 0xFF
                    val fType = bytes[pos++].toInt() and 0xFF
                    fields.add(FieldDef(fNum, fSize, fType))
                }
                var devDataSize = 0
                if (hasDevFields && pos < endOffset) {
                    val devCount = bytes[pos++].toInt() and 0xFF
                    for (i in 0 until devCount) {
                        if (pos + 3 > endOffset) break
                        devDataSize += bytes[pos + 1].toInt() and 0xFF
                        pos += 3
                    }
                }
                defs[localNum] = MesgDef(globalMesgNum, littleEndian, fields, devDataSize)
            } else {
                // Data message
                val localNum = header and 0x0F
                val def = defs[localNum] ?: break
                pos = readDataMessage(bytes, pos, endOffset, def, points, { ts ->
                    if (startedAt == null) startedAt = ts
                    if (endedAt == null || ts.isAfter(endedAt)) endedAt = ts
                }, { sport ->
                    if (activityType == null) activityType = sport
                })
            }
        }

        return ParsedGpx(
            name = ActivityNameGenerator.suggestName(defaultName ?: "FIT Activity", activityType ?: "activity", startedAt),
            activityType = activityType,
            startedAt = startedAt,
            points = points,
            endedAt = endedAt
        )
    }

    private fun readDataMessage(
        bytes: ByteArray,
        startPos: Int,
        endOffset: Int,
        def: MesgDef,
        points: MutableList<TrackPoint>,
        onTimestamp: (Instant) -> Unit,
        onSport: (String) -> Unit
    ): Int {
        var pos = startPos
        var latRaw: Int? = null
        var lonRaw: Int? = null

        for (field in def.fields) {
            if (pos + field.size > endOffset) return endOffset
            if (def.globalMesgNum == 20) {
                when (field.num) {
                    0 -> if (field.size == 4) latRaw = readInt32(bytes, pos, def.littleEndian)
                    1 -> if (field.size == 4) lonRaw = readInt32(bytes, pos, def.littleEndian)
                    253 -> if (field.size == 4) {
                        val ts = readUInt32(bytes, pos, def.littleEndian)
                        if (ts > 0 && ts != 0xFFFFFFFFL) {
                            onTimestamp(Instant.ofEpochSecond(FIT_EPOCH_SECONDS + ts))
                        }
                    }
                }
            } else if ((def.globalMesgNum == 18 && field.num == 5) || (def.globalMesgNum == 12 && field.num == 0)) {
                if (field.size == 1) {
                    val sportCode = bytes[pos].toInt() and 0xFF
                    mapSport(sportCode)?.let(onSport)
                }
            }
            pos += field.size
        }
        pos = (pos + def.devDataSize).coerceAtMost(endOffset)

        if (def.globalMesgNum == 20 && latRaw != null && lonRaw != null &&
            latRaw != 0x7FFFFFFF && lonRaw != 0x7FFFFFFF
        ) {
            val lat = latRaw * SEMICIRCLES_TO_DEGREES
            val lon = lonRaw * SEMICIRCLES_TO_DEGREES
            if (lat in -90.0..90.0 && lon in -180.0..180.0) {
                points.add(TrackPoint(lat, lon))
            }
        }
        return pos
    }

    private fun mapSport(code: Int): String? = when (code) {
        1 -> "run"
        2 -> "cycling"
        11 -> "walk"
        17 -> "hike"
        else -> null
    }

    private fun readUInt16(bytes: ByteArray, pos: Int, littleEndian: Boolean): Int {
        val order = if (littleEndian) ByteOrder.LITTLE_ENDIAN else ByteOrder.BIG_ENDIAN
        return ByteBuffer.wrap(bytes, pos, 2).order(order).short.toInt() and 0xFFFF
    }

    private fun readInt32(bytes: ByteArray, pos: Int, littleEndian: Boolean): Int {
        val order = if (littleEndian) ByteOrder.LITTLE_ENDIAN else ByteOrder.BIG_ENDIAN
        return ByteBuffer.wrap(bytes, pos, 4).order(order).int
    }

    private fun readUInt32(bytes: ByteArray, pos: Int, littleEndian: Boolean): Long {
        return readInt32(bytes, pos, littleEndian).toLong() and 0xFFFFFFFFL
    }

    private fun totalDistanceMeters(points: List<TrackPoint>): Double {
        if (points.size < 2) return 0.0
        var sum = 0.0
        for (i in 1 until points.size) {
            sum += haversineMeters(points[i - 1], points[i])
        }
        return sum
    }

    private fun haversineMeters(a: TrackPoint, b: TrackPoint): Double {
        val r = 6371000.0
        val dLat = Math.toRadians(b.lat - a.lat)
        val dLon = Math.toRadians(b.lon - a.lon)
        val s1 = sin(dLat / 2).pow(2)
        val s2 = cos(Math.toRadians(a.lat)) * cos(Math.toRadians(b.lat)) * sin(dLon / 2).pow(2)
        return 2 * r * atan2(sqrt(s1 + s2), sqrt(1 - (s1 + s2)))
    }
}
