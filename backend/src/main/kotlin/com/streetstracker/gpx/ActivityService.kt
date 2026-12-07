package com.streetstracker.gpx

import com.streetstracker.coverage.StreetCoverageDto
import com.streetstracker.coverage.ValhallaMapMatchingService
import org.springframework.context.ApplicationEventPublisher
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.stereotype.Service
import org.springframework.web.multipart.MultipartFile
import java.io.ByteArrayInputStream
import java.security.MessageDigest
import java.sql.Timestamp
import java.time.Instant
import java.util.concurrent.ConcurrentLinkedDeque
import java.util.zip.GZIPInputStream

data class IgnoredImportEntryDto(
    val filename: String,
    val reason: String,
    val preview: String,
    val timestamp: Instant
)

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
    private val gpxParser: GpxParser,
    private val tcxParser: TcxParser,
    private val valhallaMapMatchingService: ValhallaMapMatchingService,
    private val eventPublisher: ApplicationEventPublisher
) {

    private val ignoredLog = ConcurrentLinkedDeque<IgnoredImportEntryDto>()

    fun getIgnoredImportLog(): List<IgnoredImportEntryDto> = ignoredLog.toList()

    fun clearIgnoredImportLog() = ignoredLog.clear()

    private fun recordIgnored(filename: String, reason: String, bytes: ByteArray) {
        val preview = runCatching {
            String(bytes, 0, minOf(bytes.size, 2000), Charsets.UTF_8)
        }.getOrDefault("")
        ignoredLog.addFirst(IgnoredImportEntryDto(filename, reason, preview, Instant.now()))
        while (ignoredLog.size > 500) {
            ignoredLog.pollLast()
        }
    }

    fun countActivities(): Long =
        jdbcTemplate.queryForObject("SELECT COUNT(*) FROM activities", Long::class.java) ?: 0L

    fun listActivities(limit: Int = 200, offset: Int = 0, from: String? = null, to: String? = null): List<ActivityDto> {
        val safeLimit = limit.coerceIn(1, 1000)
        val safeOffset = offset.coerceAtLeast(0)
        val conditions = mutableListOf<String>()
        val params = mutableListOf<Any>()
        if (!from.isNullOrBlank()) {
            conditions.add("COALESCE(started_at, imported_at) >= ?::date")
            params.add(from.trim())
        }
        if (!to.isNullOrBlank()) {
            conditions.add("COALESCE(started_at, imported_at) < (?::date + INTERVAL '1 day')")
            params.add(to.trim())
        }
        val whereClause = if (conditions.isEmpty()) "" else "WHERE " + conditions.joinToString(" AND ")
        val sql = """
            SELECT id, name, activity_type, started_at, distance_m, imported_at
            FROM activities
            $whereClause
            ORDER BY started_at DESC NULLS LAST, id DESC
            LIMIT ? OFFSET ?
        """.trimIndent()
        params.add(safeLimit)
        params.add(safeOffset)

        return jdbcTemplate.query(sql, { rs, _ ->
            ActivityDto(
                id = rs.getLong("id"),
                name = rs.getString("name"),
                activityType = rs.getString("activity_type"),
                startedAt = rs.getTimestamp("started_at")?.toInstant(),
                distanceM = rs.getObject("distance_m")?.let { (it as Number).toDouble() },
                importedAt = rs.getTimestamp("imported_at").toInstant()
            )
        }, *params.toTypedArray())
    }

    fun uploadFiles(files: List<MultipartFile>): ImportSummary {
        var imported = 0
        var duplicates = 0
        var invalid = 0
        val insertedIds = mutableListOf<Long>()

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

            val fileName = file.originalFilename ?: "upload.gpx"
            if (exists > 0) {
                duplicates++
                recordIgnored(fileName, "Duplicate file hash", bytes)
                continue
            }

            val lower = fileName.lowercase()
            val parsed = runCatching {
                val raw = ByteArrayInputStream(bytes)
                val stream = if (lower.endsWith(".gz")) GZIPInputStream(raw) else raw
                val isTcx = lower.endsWith(".tcx") || lower.endsWith(".tcx.gz")
                stream.use { if (isTcx) tcxParser.parse(it) else gpxParser.parse(it) }
            }.getOrNull()

            if (parsed == null) {
                invalid++
                recordIgnored(fileName, "Parse error", bytes)
                continue
            }
            if (parsed.points.size < 2) {
                invalid++
                recordIgnored(fileName, "Insufficient trackpoints (${parsed.points.size} < 2)", bytes)
                continue
            }
            if (!ActivityTypeFilter.isAllowed(parsed.activityType)) {
                invalid++
                recordIgnored(fileName, "Non-walking activity type: ${parsed.activityType ?: "unknown"}", bytes)
                continue
            }

            val wkt = parsed.points.joinToString(prefix = "LINESTRING(", postfix = ")", separator = ",") {
                "${it.lon} ${it.lat}"
            }

            val newId = jdbcTemplate.queryForObject(
                """
                INSERT INTO activities (file_hash, name, activity_type, started_at, distance_m, geom)
                VALUES (
                    ?, ?, ?, ?,
                    ST_Length(ST_GeomFromText(?, 4326)::geography),
                    ST_SimplifyPreserveTopology(ST_GeomFromText(?, 4326), 0.000025)
                ) RETURNING id
                """.trimIndent(),
                Long::class.java,
                hash,
                parsed.name ?: fileName,
                parsed.activityType,
                parsed.startedAt?.let { Timestamp.from(it) },
                wkt,
                wkt
            )
            if (newId != null) {
                insertedIds.add(newId)
            }
            imported++
        }

        if (insertedIds.isNotEmpty()) {
            eventPublisher.publishEvent(ActivitiesImportedEvent(insertedIds))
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

    fun getLifeMapTracks(): List<List<TrackPoint>> {
        val sql = """
            SELECT act.id AS activity_id, ST_Y((dp).geom) AS lat, ST_X((dp).geom) AS lon
            FROM activities act
            CROSS JOIN LATERAL ST_DumpPoints(ST_SimplifyPreserveTopology(act.geom, 0.0005)) AS dp
            WHERE LOWER(TRIM(COALESCE(act.activity_type, ''))) IN ('walk', 'walking', 'run', 'running', 'hike', 'hiking', 'trail_run', 'trail run', 'trailrun', 'virtualrun')
            ORDER BY act.id, (dp).path
        """.trimIndent()

        val grouped = LinkedHashMap<Long, MutableList<TrackPoint>>()
        jdbcTemplate.query(sql) { rs ->
            val actId = rs.getLong("activity_id")
            val point = TrackPoint(rs.getDouble("lat"), rs.getDouble("lon"))
            grouped.computeIfAbsent(actId) { mutableListOf() }.add(point)
        }
        return grouped.values.toList()
    }

    fun getActivityTrack(id: Long, tolerance: Double = 0.00005): List<TrackPoint> {
        val safeTolerance = tolerance.coerceIn(0.00001, 0.005)
        val sql = """
            SELECT ST_Y((dp).geom) AS lat, ST_X((dp).geom) AS lon
            FROM (
                SELECT ST_DumpPoints(ST_SimplifyPreserveTopology(geom, ?)) AS dp
                FROM activities
                WHERE id = ?
            ) pts
        """.trimIndent()

        return jdbcTemplate.query(sql, { rs, _ ->
            TrackPoint(
                lat = rs.getDouble("lat"),
                lon = rs.getDouble("lon")
            )
        }, safeTolerance, id)
    }

    fun matchActivityWithValhalla(id: Long): Set<Long>? {
        val pts = getActivityTrack(id, tolerance = 0.00002)
        if (pts.size < 2) return emptySet()
        return valhallaMapMatchingService.matchOsmWayIds(pts)
    }

    fun getActivityStreets(id: Long): List<StreetCoverageDto> {
        val sql = """
            WITH act AS (
                SELECT geom FROM activities WHERE id = ?
            ),
            matched AS (
                SELECT
                    s.id AS street_id,
                    s.name AS street_name,
                    s.highway,
                    s.total_length_m,
                    SUM(
                        LEAST(
                            seg.length_m,
                            COALESCE(
                                ST_Length(
                                    ST_CollectionExtract(
                                        ST_Intersection(
                                            seg.geom,
                                            ST_Buffer(
                                                ST_Collect(
                                                    ST_SimplifyPreserveTopology(
                                                        ST_ClipByBox2D(act.geom, ST_Expand(seg.geom, 0.0004)),
                                                        0.00003
                                                    )
                                                ),
                                                0.00025,
                                                2
                                            )
                                        ),
                                        2
                                    )::geography
                                ),
                                0.0
                            )
                        )
                    ) AS covered_length_m
                FROM act
                JOIN street_segments seg ON seg.geom && ST_Expand(act.geom, 0.0004)
                                        AND ST_DWithin(seg.geom, act.geom, 0.0003)
                JOIN streets s ON s.id = seg.street_id
                GROUP BY s.id, s.name, s.highway, s.total_length_m
            )
            SELECT *
            FROM matched
            WHERE covered_length_m > 0
            ORDER BY (covered_length_m / NULLIF(total_length_m, 0.0)) DESC, covered_length_m DESC
        """.trimIndent()

        return jdbcTemplate.query(sql, { rs, _ ->
            val total = rs.getDouble("total_length_m")
            val covered = rs.getDouble("covered_length_m").coerceAtMost(total)
            StreetCoverageDto(
                streetId = rs.getLong("street_id"),
                streetName = rs.getString("street_name"),
                highway = rs.getString("highway"),
                totalLengthM = total,
                coveredLengthM = covered,
                remainingLengthM = (total - covered).coerceAtLeast(0.0),
                coveredRatio = if (total > 0) covered / total else 0.0
            )
        }, id)
    }
}
