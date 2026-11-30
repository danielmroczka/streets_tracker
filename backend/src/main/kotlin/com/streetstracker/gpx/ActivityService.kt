package com.streetstracker.gpx

import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.stereotype.Service
import org.springframework.web.multipart.MultipartFile
import java.io.ByteArrayInputStream
import java.security.MessageDigest
import java.sql.Timestamp
import java.time.Instant
import java.util.zip.GZIPInputStream

data class ActivityDto(
    val id: Long,
    val name: String?,
    val activityType: String?,
    val startedAt: Instant?,
    val distanceM: Double?,
    val importedAt: Instant
)

@Service
class ActivityService(
    private val jdbcTemplate: JdbcTemplate,
    private val gpxParser: GpxParser
) {

    fun listActivities(): List<ActivityDto> {
        val sql = """
            SELECT id, name, activity_type, started_at, distance_m, imported_at
            FROM activities
            ORDER BY started_at DESC NULLS LAST, id DESC
        """.trimIndent()

        return jdbcTemplate.query(sql) { rs, _ ->
            ActivityDto(
                id = rs.getLong("id"),
                name = rs.getString("name"),
                activityType = rs.getString("activity_type"),
                startedAt = rs.getTimestamp("started_at")?.toInstant(),
                distanceM = rs.getObject("distance_m")?.let { (it as Number).toDouble() },
                importedAt = rs.getTimestamp("imported_at").toInstant()
            )
        }
    }

    fun uploadFiles(files: List<MultipartFile>): ImportSummary {
        var imported = 0
        var duplicates = 0
        var invalid = 0

        for (file in files) {
            val bytes = file.bytes
            val hash = MessageDigest.getInstance("SHA-256")
                .digest(bytes)
                .joinToString("") { "%02x".format(it) }

            val exists = jdbcTemplate.queryForObject(
                "SELECT COUNT(*) FROM activities WHERE file_hash = ?",
                Int::class.java,
                hash
            ) ?: 0

            if (exists > 0) {
                duplicates++
                continue
            }

            val fileName = file.originalFilename ?: "upload.gpx"
            val parsed = runCatching {
                val raw = ByteArrayInputStream(bytes)
                val stream = if (fileName.lowercase().endsWith(".gz")) GZIPInputStream(raw) else raw
                stream.use { gpxParser.parse(it) }
            }.getOrNull()

            if (parsed == null || parsed.points.size < 2) {
                invalid++
                continue
            }

            val wkt = parsed.points.joinToString(prefix = "LINESTRING(", postfix = ")", separator = ",") {
                "${it.lon} ${it.lat}"
            }

            jdbcTemplate.update(
                """
                INSERT INTO activities (file_hash, name, activity_type, started_at, distance_m, geom)
                VALUES (
                    ?, ?, ?, ?,
                    ST_Length(ST_GeomFromText(?, 4326)::geography),
                    ST_SimplifyPreserveTopology(ST_GeomFromText(?, 4326), 0.000025)
                )
                """.trimIndent(),
                hash,
                parsed.name ?: fileName,
                parsed.activityType,
                parsed.startedAt?.let { Timestamp.from(it) },
                wkt,
                wkt
            )
            imported++
        }

        return ImportSummary(files.size, imported, duplicates, invalid)
    }

    fun deleteActivities(ids: List<Long>): Int {
        if (ids.isEmpty()) return 0
        val placeholders = ids.joinToString(",") { "?" }
        return jdbcTemplate.update(
            "DELETE FROM activities WHERE id IN ($placeholders)",
            *ids.toTypedArray()
        )
    }
}
