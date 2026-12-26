package com.streetstracker.gpx

import org.springframework.stereotype.Component
import java.io.InputStream
import java.time.Instant
import java.time.LocalDateTime
import java.time.OffsetDateTime
import java.time.ZoneOffset
import javax.xml.stream.XMLInputFactory
import javax.xml.stream.XMLStreamConstants

data class TrackPoint(val lat: Double, val lon: Double)

data class ParsedGpx(
    val name: String?,
    val activityType: String?,
    val startedAt: Instant?,
    val points: List<TrackPoint>,
    val endedAt: Instant? = null
)

@Component
class GpxParser {

    private val xmlFactory = XMLInputFactory.newInstance().apply {
        setProperty(XMLInputFactory.IS_SUPPORTING_EXTERNAL_ENTITIES, false)
        setProperty(XMLInputFactory.SUPPORT_DTD, false)
    }

    fun parse(inputStream: InputStream): ParsedGpx {
        val reader = xmlFactory.createXMLStreamReader(inputStream)
        var name: String? = null
        var activityType: String? = null
        var startedAt: Instant? = null
        var endedAt: Instant? = null
        val points = mutableListOf<TrackPoint>()

        var currentElement: String? = null
        var inTrk = false
        var inMetadata = false

        while (reader.hasNext()) {
            when (reader.next()) {
                XMLStreamConstants.START_ELEMENT -> {
                    val localName = reader.localName
                    currentElement = localName
                    when (localName) {
                        "metadata" -> inMetadata = true
                        "trk" -> inTrk = true
                        "trkpt" -> {
                            val lat = reader.getAttributeValue(null, "lat")?.toDoubleOrNull()
                            val lon = reader.getAttributeValue(null, "lon")?.toDoubleOrNull()
                            if (lat != null && lon != null) {
                                points.add(TrackPoint(lat, lon))
                            }
                        }
                    }
                }
                XMLStreamConstants.CHARACTERS -> {
                    val text = reader.text.trim()
                    if (text.isNotEmpty()) {
                        when (currentElement) {
                            "name" -> if (inTrk && name == null) name = text
                            "type" -> if (inTrk && activityType == null) activityType = text
                            "time" -> {
                                val ts = parseTimestamp(text)
                                if (ts != null) {
                                    if ((inMetadata || inTrk) && startedAt == null) {
                                        startedAt = ts
                                    }
                                    if (inTrk) {
                                        endedAt = ts
                                    }
                                }
                            }
                        }
                    }
                }
                XMLStreamConstants.END_ELEMENT -> {
                    when (reader.localName) {
                        "metadata" -> inMetadata = false
                        "trk" -> inTrk = false
                    }
                    currentElement = null
                }
            }
        }
        reader.close()

        return ParsedGpx(
            name = name,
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
