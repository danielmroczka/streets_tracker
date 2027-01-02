package com.streetstracker.gpx

import org.springframework.stereotype.Component
import java.io.BufferedInputStream
import java.io.InputStream
import java.time.Instant
import java.time.LocalDateTime
import java.time.OffsetDateTime
import java.time.ZoneOffset
import javax.xml.stream.XMLInputFactory
import javax.xml.stream.XMLStreamConstants

@Component
class TcxParser {

    private val xmlFactory = XMLInputFactory.newInstance().apply {
        setProperty(XMLInputFactory.IS_SUPPORTING_EXTERNAL_ENTITIES, false)
        setProperty(XMLInputFactory.SUPPORT_DTD, false)
    }

    fun parse(inputStream: InputStream): ParsedGpx {
        // Some TCX exports have leading whitespace before <?xml ...?>
        val buffered = BufferedInputStream(inputStream)
        buffered.mark(64)
        var b = buffered.read()
        while (b != -1 && b.toChar().isWhitespace()) {
            buffered.mark(64)
            b = buffered.read()
        }
        if (b != -1) buffered.reset()

        val reader = xmlFactory.createXMLStreamReader(buffered)
        var activityType: String? = null
        var startedAt: Instant? = null
        var endedAt: Instant? = null
        val points = mutableListOf<TrackPoint>()

        var currentElement: String? = null
        var inPosition = false
        var lat: Double? = null
        var lon: Double? = null

        try {
            while (reader.hasNext()) {
            when (reader.next()) {
                XMLStreamConstants.START_ELEMENT -> {
                    val localName = reader.localName
                    currentElement = localName
                    when (localName) {
                        "Activity" -> {
                            activityType = reader.getAttributeValue(null, "Sport")
                        }
                        "Lap" -> {
                            if (startedAt == null) {
                                startedAt = reader.getAttributeValue(null, "StartTime")
                                    ?.let { parseTimestamp(it) }
                            }
                        }
                        "Position" -> {
                            inPosition = true
                            lat = null
                            lon = null
                        }
                    }
                }
                XMLStreamConstants.CHARACTERS -> {
                    val text = reader.text.trim()
                    if (text.isNotEmpty()) {
                        when (currentElement) {
                            "Id" -> if (startedAt == null) {
                                startedAt = parseTimestamp(text)
                            }
                            "Time" -> {
                                val ts = parseTimestamp(text)
                                if (ts != null) {
                                    if (startedAt == null) startedAt = ts
                                    endedAt = ts
                                }
                            }
                            "LatitudeDegrees" -> if (inPosition) lat = text.toDoubleOrNull()
                            "LongitudeDegrees" -> if (inPosition) lon = text.toDoubleOrNull()
                        }
                    }
                }
                XMLStreamConstants.END_ELEMENT -> {
                    if (reader.localName == "Position") {
                        val la = lat
                        val lo = lon
                        if (la != null && lo != null && la.isFinite() && lo.isFinite() && la in -90.0..90.0 && lo in -180.0..180.0) {
                            points.add(TrackPoint(la, lo))
                        }
                        inPosition = false
                    }
                    currentElement = null
                }
            }
        }
        } finally {
            runCatching { reader.close() }
        }

        val genericName = activityType?.let { "TCX $it" }
        return ParsedGpx(
            name = ActivityNameGenerator.suggestName(genericName, activityType, startedAt),
            activityType = activityType,
            startedAt = startedAt,
            points = points,
            endedAt = endedAt
        )
    }

    private fun parseTimestamp(text: String): Instant? =
        runCatching { Instant.parse(text) }.getOrNull()
            ?: runCatching { OffsetDateTime.parse(text).toInstant() }.getOrNull()
            ?: runCatching { LocalDateTime.parse(text).toInstant(ZoneOffset.UTC) }.getOrNull()
}
