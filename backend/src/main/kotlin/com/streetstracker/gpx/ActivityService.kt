package com.streetstracker.gpx

import com.streetstracker.coverage.StreetCoverageDto
import com.streetstracker.events.ActivitiesDeletedEvent
import com.streetstracker.events.ActivitiesImportedEvent
import org.springframework.context.ApplicationEventPublisher
import org.springframework.context.event.EventListener
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.stereotype.Service
import org.springframework.web.multipart.MultipartFile
import java.io.ByteArrayInputStream
import java.security.MessageDigest
import java.sql.Timestamp
import java.time.Instant
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ConcurrentLinkedDeque
import java.util.zip.GZIPInputStream
import java.util.zip.ZipInputStream

data class IgnoredImportEntryDto(
    val filename: String,
    val reason: String,
    val preview: String,
    val timestamp: Instant
)

data class LifeMapTrackDto(
    val id: Long,
    val name: String?,
    val activityType: String?,
    val startedAt: Instant?,
    val distanceM: Double?,
    val points: List<TrackPoint>
)

data class ActivityDto(
    val id: Long,
    val name: String?,
    val activityType: String?,
    val startedAt: Instant?,
    val distanceM: Double?,
    val importedAt: Instant,
    val cityName: String? = null,
    val userId: Long = 1L
)

@Service
class ActivityService(
    private val jdbcTemplate: JdbcTemplate,
    private val gpxParser: GpxParser,
    private val tcxParser: TcxParser,
    private val eventPublisher: ApplicationEventPublisher?
) {

    private val ignoredLog = ConcurrentLinkedDeque<IgnoredImportEntryDto>()
    private val fitParser = FitParser()
    private val lifeMapCache = ConcurrentHashMap<Long, List<List<TrackPoint>>>()

    @EventListener
    fun onActivitiesImported(event: ActivitiesImportedEvent) {
        lifeMapCache.clear()
    }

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

    fun countActivities(userId: Long? = null, from: String? = null, to: String? = null): Long {
        val clauses = mutableListOf<String>()
        val params = mutableListOf<Any>()
        if (userId != null) {
            clauses.add("user_id = ?")
            params.add(userId)
        }
        val fromTs = from?.trim()?.takeIf { it.isNotEmpty() }?.let {
            runCatching { Timestamp.from(java.time.LocalDate.parse(it.take(10)).atStartOfDay(java.time.ZoneOffset.UTC).toInstant()) }.getOrNull()
        }
        val toTs = to?.trim()?.takeIf { it.isNotEmpty() }?.let {
            runCatching { Timestamp.from(java.time.LocalDate.parse(it.take(10)).plusDays(1).atStartOfDay(java.time.ZoneOffset.UTC).toInstant()) }.getOrNull()
        }
        if (fromTs != null) {
            clauses.add("COALESCE(started_at, imported_at) >= ?")
            params.add(fromTs)
        }
        if (toTs != null) {
            clauses.add("COALESCE(started_at, imported_at) < ?")
            params.add(toTs)
        }
        val where = if (clauses.isEmpty()) "" else " WHERE " + clauses.joinToString(" AND ")
        return jdbcTemplate.queryForObject("SELECT COUNT(*) FROM activities$where", Long::class.java, *params.toTypedArray()) ?: 0L
    }

    fun listActivities(
        limit: Int = 200,
        offset: Int = 0,
        from: String? = null,
        to: String? = null,
        userId: Long? = null
    ): List<ActivityDto> {
        val safeLimit = limit.coerceIn(1, 1000)
        val safeOffset = offset.coerceAtLeast(0)
        val conditions = mutableListOf<String>()
        val params = mutableListOf<Any>()
        if (userId != null) {
            conditions.add("a.user_id = ?")
            params.add(userId)
        }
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
            SELECT a.id, a.name, a.activity_type, a.started_at, a.distance_m, a.imported_at, a.user_id,
                   COALESCE(
                       (SELECT c.name FROM cities c WHERE c.boundary IS NOT NULL AND a.geom IS NOT NULL AND ST_Intersects(c.boundary, ST_StartPoint(a.geom)) LIMIT 1),
                       (SELECT c.name FROM cities c WHERE c.boundary IS NOT NULL AND a.geom IS NOT NULL AND ST_Intersects(c.boundary, a.geom) LIMIT 1)
                   ) AS city_name
            FROM activities a
            $whereClause
            ORDER BY a.started_at DESC NULLS LAST, a.id DESC
            LIMIT ? OFFSET ?
        """.trimIndent()
        params.add(safeLimit)
        params.add(safeOffset)

        return jdbcTemplate.query(sql, { rs, _ ->
            ActivityDto(
                id = rs.getLong("id"),
                name = rs.getString("name"),
                activityType = normalizeActivityType(rs.getString("activity_type")),
                startedAt = rs.getTimestamp("started_at")?.toInstant(),
                distanceM = rs.getObject("distance_m")?.let { (it as Number).toDouble() },
                importedAt = rs.getTimestamp("imported_at").toInstant(),
                cityName = rs.getString("city_name"),
                userId = rs.getLong("user_id")
            )
        }, *params.toTypedArray())
    }

    private fun normalizeActivityType(raw: String?): String? {
        val t = raw?.trim()?.lowercase() ?: return null
        return when (t) {
            "walk" -> "walking"
            "run" -> "running"
            "hike" -> "hiking"
            "trailrun", "trail run" -> "trail_run"
            else -> t
        }
    }

    private val coordPairRegex = Regex("""\[\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)""")

    private fun parseGeoJsonPoints(geoJson: String?): List<TrackPoint> {
        if (geoJson.isNullOrBlank()) return emptyList()
        val coordsIdx = geoJson.indexOf("\"coordinates\"")
        val search = if (coordsIdx >= 0) geoJson.substring(coordsIdx) else geoJson
        return coordPairRegex.findAll(search).map { m ->
            TrackPoint(
                lat = m.groupValues[2].toDouble(),
                lon = m.groupValues[1].toDouble()
            )
        }.toList()
    }

    fun getActivityTracksBatch(ids: List<Long>, tolerance: Double = 0.0002): Map<Long, List<TrackPoint>> {
        val safeIds = ids.distinct().take(200)
        if (safeIds.isEmpty()) return emptyMap()
        val safeTolerance = tolerance.coerceIn(0.00001, 0.005)
        val placeholders = safeIds.joinToString(",") { "?" }
        val sql = """
            SELECT id, ST_AsGeoJSON(ST_SimplifyPreserveTopology(geom, ?)) AS geojson
            FROM activities
            WHERE id IN ($placeholders) AND geom IS NOT NULL
        """.trimIndent()
        val result = LinkedHashMap<Long, List<TrackPoint>>()
        val params = arrayOf<Any>(safeTolerance, *safeIds.toTypedArray())
        jdbcTemplate.query(sql, { rs ->
            result[rs.getLong("id")] = parseGeoJsonPoints(rs.getString("geojson"))
        }, *params)
        return result
    }

    private fun expandUploadedFiles(files: List<MultipartFile>): List<Pair<String, ByteArray>> {
        val result = mutableListOf<Pair<String, ByteArray>>()
        for (file in files) {
            val origName = file.originalFilename ?: "upload.gpx"
            val bytes = file.bytes
            if (origName.lowercase().endsWith(".zip")) {
                runCatching {
                    ZipInputStream(ByteArrayInputStream(bytes)).use { zis ->
                        var entry = zis.nextEntry
                        while (entry != null) {
                            if (!entry.isDirectory) {
                                val entryName = java.nio.file.Path.of(entry.name).fileName?.toString().orEmpty()
                                val lower = entryName.lowercase()
                                if (lower.endsWith(".gpx") || lower.endsWith(".tcx") || lower.endsWith(".fit") || lower.endsWith(".gz")) {
                                    result.add(entryName to zis.readAllBytes())
                                }
                            }
                            zis.closeEntry()
                            entry = zis.nextEntry
                        }
                    }
                }
            } else {
                result.add(origName to bytes)
            }
        }
        return result
    }

    fun uploadFiles(files: List<MultipartFile>, userId: Long = 1L): ImportSummary {
        var imported = 0
        var duplicates = 0
        var invalid = 0
        val importedIds = mutableListOf<Long>()
        val existingHashes = jdbcTemplate.queryForList(
            "SELECT file_hash FROM activities WHERE user_id = ? AND started_at IS NOT NULL",
            String::class.java,
            userId
        ).toHashSet()

        val expanded = expandUploadedFiles(files)

        for ((fileName, bytes) in expanded) {
            val hash = MessageDigest.getInstance("SHA-256")
                .digest(bytes)
                .joinToString("") { "%02x".format(it) }

            val fileName = fileName.ifBlank { "upload.gpx" }
            if (hash in existingHashes) {
                duplicates++
                recordIgnored(fileName, "Duplicate file hash", bytes)
                continue
            }
            jdbcTemplate.update(
                "DELETE FROM activities WHERE file_hash = ? AND user_id = ? AND started_at IS NULL",
                hash,
                userId
            )

            val lower = fileName.lowercase()
            val parsed = runCatching {
                val rawBytes = if (lower.endsWith(".gz")) {
                    GZIPInputStream(ByteArrayInputStream(bytes)).use { it.readAllBytes() }
                } else {
                    bytes
                }
                val isFit = lower.endsWith(".fit") || lower.endsWith(".fit.gz") ||
                    (rawBytes.size >= 12 && rawBytes[8] == '.'.code.toByte() && rawBytes[9] == 'F'.code.toByte() && rawBytes[10] == 'I'.code.toByte() && rawBytes[11] == 'T'.code.toByte())
                val isTcx = !isFit && (lower.endsWith(".tcx") || lower.endsWith(".tcx.gz") ||
                    String(rawBytes, 0, minOf(rawBytes.size, 512), Charsets.UTF_8).contains("<TrainingCenterDatabase"))
                ByteArrayInputStream(rawBytes).use {
                    when {
                        isFit -> fitParser.parse(it, fileName)
                        isTcx -> tcxParser.parse(it)
                        else -> gpxParser.parse(it)
                    }
                }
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
            val resolvedType = if (ActivityTypeFilter.isAllowed(parsed.activityType)) {
                parsed.activityType
            } else if (ActivityTypeFilter.isOtherOrMissing(parsed.activityType)) {
                val distM = ActivityTypeFilter.estimateDistanceMeters(parsed.points)
                val elapsedSec = if (parsed.startedAt != null && parsed.endedAt != null) {
                    java.time.Duration.between(parsed.startedAt, parsed.endedAt).toMillis() / 1000.0
                } else {
                    0.0
                }
                if (ActivityTypeFilter.isLikelyWalking(distM, elapsedSec)) {
                    val avgKmh = if (elapsedSec > 0.0) (distM / elapsedSec) * 3.6 else 0.0
                    org.slf4j.LoggerFactory.getLogger(ActivityService::class.java).warn(
                        "Activity type '{}' treated as 'walking' for verification (file={}, distance={} km, avgSpeed={} km/h incl. pauses)",
                        parsed.activityType ?: "none",
                        fileName,
                        "%.2f".format(distM / 1000.0),
                        if (elapsedSec > 0.0) "%.2f".format(avgKmh) else "unknown"
                    )
                    "walking"
                } else {
                    null
                }
            } else {
                null
            }
            if (resolvedType == null) {
                invalid++
                recordIgnored(fileName, "Non-walking activity type: ${parsed.activityType ?: "unknown"}", bytes)
                continue
            }
            if (parsed.startedAt != null) {
                val wktForLength = parsed.points.joinToString(prefix = "LINESTRING(", postfix = ")", separator = ",") {
                    "${it.lon} ${it.lat}"
                }
                val duplicateByTime = jdbcTemplate.queryForObject(
                    """
                    WITH candidate AS (
                        SELECT g, ST_Length(g::geography) AS len_m
                        FROM (SELECT ST_GeomFromText(?, 4326) AS g) s
                    )
                    SELECT COUNT(*) FROM activities a, candidate c
                    WHERE a.user_id = ?
                      AND a.started_at IS NOT NULL
                      AND a.geom IS NOT NULL
                      AND a.started_at BETWEEN (?::timestamptz - INTERVAL '15 seconds') AND (?::timestamptz + INTERVAL '15 seconds')
                      AND (
                          a.distance_m IS NULL OR a.distance_m = 0
                          OR ABS(a.distance_m - c.len_m) / GREATEST(a.distance_m, c.len_m) <= 0.05
                      )
                      AND ST_DWithin(ST_StartPoint(a.geom)::geography, ST_StartPoint(c.g)::geography, 100)
                      AND ST_HausdorffDistance(a.geom, c.g) <= 0.001
                    """.trimIndent(),
                    Int::class.java,
                    wktForLength,
                    userId,
                    Timestamp.from(parsed.startedAt),
                    Timestamp.from(parsed.startedAt)
                ) ?: 0
                if (duplicateByTime > 0) {
                    org.slf4j.LoggerFactory.getLogger(ActivityService::class.java)
                        .info("Upload skipped (fuzzy duplicate near {}): {}", parsed.startedAt, fileName)
                    duplicates++
                    recordIgnored(fileName, "Duplicate activity within 15s & matching route (${parsed.startedAt})", bytes)
                    continue
                }
            }

            val wkt = parsed.points.joinToString(prefix = "LINESTRING(", postfix = ")", separator = ",") {
                "${it.lon} ${it.lat}"
            }

            val insertedId = jdbcTemplate.queryForObject(
                """
                INSERT INTO activities (file_hash, name, activity_type, started_at, distance_m, geom, user_id)
                VALUES (
                    ?, ?, ?, ?,
                    ST_Length(ST_GeomFromText(?, 4326)::geography),
                    ST_SimplifyPreserveTopology(ST_GeomFromText(?, 4326), 0.000025),
                    ?
                )
                RETURNING id
                """.trimIndent(),
                Long::class.java,
                hash,
                parsed.name ?: fileName,
                resolvedType,
                parsed.startedAt?.let { Timestamp.from(it) },
                wkt,
                wkt,
                userId
            )
            existingHashes.add(hash)
            if (insertedId != null) importedIds.add(insertedId)
            imported++
        }

        if (importedIds.isNotEmpty()) {
            eventPublisher?.publishEvent(ActivitiesImportedEvent(importedIds))
        }
        return ImportSummary(expanded.size, imported, duplicates, invalid)
    }

    fun deleteActivities(ids: List<Long>): Int {
        if (ids.isEmpty()) return 0
        val placeholders = ids.joinToString(",") { "?" }
        val affectedSegmentIds = runCatching {
            jdbcTemplate.query(
                """
                SELECT DISTINCT seg.id
                FROM street_segments seg
                JOIN activities act ON act.id IN ($placeholders)
                WHERE act.geom && ST_Expand(seg.geom, 0.0004)
                  AND ST_DWithin(seg.geom, act.geom, 0.0004)
                """.trimIndent(),
                { rs, _ -> rs.getLong("id") },
                *ids.toTypedArray()
            )
        }.getOrDefault(emptyList())
        val deleted = jdbcTemplate.update(
            "DELETE FROM activities WHERE id IN ($placeholders)",
            *ids.toTypedArray()
        )
        if (deleted > 0) {
            lifeMapCache.clear()
            if (affectedSegmentIds.isNotEmpty()) {
                eventPublisher?.publishEvent(ActivitiesDeletedEvent(affectedSegmentIds))
            }
        }
        return deleted
    }

    fun deleteAllActivities(): Int {
        val deleted = jdbcTemplate.update("DELETE FROM activities")
        jdbcTemplate.update("DELETE FROM street_coverage")
        lifeMapCache.clear()
        return deleted
    }

    fun getLifeMapTracks(userId: Long = 1L): List<List<TrackPoint>> {
        lifeMapCache[userId]?.let { return it }
        val sql = """
            SELECT act.id AS activity_id, ST_Y((dp).geom) AS lat, ST_X((dp).geom) AS lon
            FROM activities act
            CROSS JOIN LATERAL ST_DumpPoints(
                ST_SimplifyPreserveTopology(ST_RemoveRepeatedPoints(act.geom, 0.00005), 0.0005)
            ) AS dp
            WHERE act.user_id = ?
              AND act.geom IS NOT NULL
              AND LOWER(TRIM(COALESCE(act.activity_type, ''))) IN ('walk', 'walking', 'run', 'running', 'hike', 'hiking', 'trail_run', 'trail run', 'trailrun', 'virtualrun')
            ORDER BY act.id, (dp).path
        """.trimIndent()

        val grouped = LinkedHashMap<Long, MutableList<TrackPoint>>()
        jdbcTemplate.query(sql, { rs ->
            val actId = rs.getLong("activity_id")
            val point = TrackPoint(rs.getDouble("lat"), rs.getDouble("lon"))
            grouped.computeIfAbsent(actId) { mutableListOf() }.add(point)
        }, userId)
        val result = grouped.values.toList()
        lifeMapCache[userId] = result
        return result
    }

    fun getLifeMapChunks(limit: Int = 150, offset: Int = 0, userId: Long = 1L): List<LifeMapTrackDto> {
        val safeLimit = limit.coerceIn(10, 500)
        val safeOffset = offset.coerceAtLeast(0)
        val sql = """
            SELECT id, name, activity_type, started_at, distance_m,
                   ST_AsGeoJSON(
                       ST_Simplify(ST_RemoveRepeatedPoints(geom, 0.00005), 0.0008),
                       5
                   ) AS geojson
            FROM activities
            WHERE user_id = ?
              AND geom IS NOT NULL
              AND LOWER(TRIM(COALESCE(activity_type, ''))) IN ('walk', 'walking', 'run', 'running', 'hike', 'hiking', 'trail_run', 'trail run', 'trailrun', 'virtualrun')
            ORDER BY started_at DESC NULLS LAST, id DESC
            LIMIT ? OFFSET ?
        """.trimIndent()

        return jdbcTemplate.query(sql, { rs, _ ->
            LifeMapTrackDto(
                id = rs.getLong("id"),
                name = rs.getString("name"),
                activityType = normalizeActivityType(rs.getString("activity_type")),
                startedAt = rs.getTimestamp("started_at")?.toInstant(),
                distanceM = rs.getObject("distance_m")?.let { (it as Number).toDouble() },
                points = parseGeoJsonPoints(rs.getString("geojson"))
            )
        }, userId, safeLimit, safeOffset)
    }

    fun trimActivitySpikes(id: Long, maxJumpKm: Double = 20.0): Map<String, Any> {
        val rawPts = getActivityTrack(id, tolerance = 0.00001)
        if (rawPts.size < 2) return mapOf("activityId" to id, "removedPoints" to 0, "remainingPoints" to rawPts.size)
        val maxJumpM = maxJumpKm.coerceIn(1.0, 500.0) * 1000.0
        val kept = mutableListOf(rawPts.first())
        var removed = 0
        for (i in 1 until rawPts.size) {
            val prev = kept.last()
            val cur = rawPts[i]
            val dLat = Math.toRadians(cur.lat - prev.lat)
            val dLon = Math.toRadians(cur.lon - prev.lon)
            val a = Math.sin(dLat / 2) * Math.sin(dLat / 2) +
                Math.cos(Math.toRadians(prev.lat)) * Math.cos(Math.toRadians(cur.lat)) *
                Math.sin(dLon / 2) * Math.sin(dLon / 2)
            val distM = 6_371_000.0 * 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a))
            if (distM > maxJumpM) {
                removed++
            } else {
                kept.add(cur)
            }
        }
        if (removed > 0 && kept.size >= 2) {
            val wkt = "LINESTRING(${kept.joinToString(",") { "${it.lon} ${it.lat}" }})"
            jdbcTemplate.update(
                """
                UPDATE activities
                SET geom = ST_GeomFromText(?, 4326),
                    distance_m = ST_Length(ST_GeomFromText(?, 4326)::geography)
                WHERE id = ?
                """.trimIndent(),
                wkt, wkt, id
            )
            lifeMapCache.clear()
        }
        return mapOf("activityId" to id, "removedPoints" to removed, "remainingPoints" to kept.size)
    }

    fun getActivityTrack(id: Long, tolerance: Double = 0.00005): List<TrackPoint> {
        val safeTolerance = tolerance.coerceIn(0.00001, 0.005)
        val sql = """
            SELECT ST_Y((dp).geom) AS lat, ST_X((dp).geom) AS lon
            FROM (
                SELECT ST_DumpPoints(ST_Simplify(geom, ?)) AS dp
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

    fun getActivityStreets(id: Long): List<StreetCoverageDto> {
        val sql = """
            WITH act AS (
                SELECT
                    geom,
                    ST_Buffer(geom::geography, 35.0)::geometry AS buf_geom
                FROM activities
                WHERE id = ?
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
                                        ST_Intersection(seg.geom, act.buf_geom),
                                        2
                                    )::geography
                                ),
                                0.0
                            )
                        )
                    ) AS covered_length_m
                FROM act
                JOIN street_segments seg
                    ON seg.geom && act.buf_geom
                   AND ST_DWithin(seg.geom::geography, act.geom::geography, 35.0)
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
