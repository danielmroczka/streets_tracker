package com.streetstracker.gpx

import org.slf4j.LoggerFactory
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.stereotype.Service
import java.nio.file.Files
import java.nio.file.Path
import java.security.MessageDigest
import java.sql.Timestamp
import java.util.zip.GZIPInputStream
import kotlin.streams.asSequence

data class ImportSummary(
    val totalFilesScanned: Int,
    val imported: Int,
    val skippedDuplicates: Int,
    val skippedInvalid: Int
)

@Service
class GpxImportService(
    private val gpxParser: GpxParser,
    private val tcxParser: TcxParser,
    private val jdbcTemplate: JdbcTemplate
) {
    private val log = LoggerFactory.getLogger(javaClass)
    private val fitParser = FitParser()

    fun importDirectory(directory: Path): ImportSummary {
        require(Files.isDirectory(directory)) { "Not a valid directory: $directory" }

        var total = 0
        var imported = 0
        var duplicates = 0
        var invalid = 0

        Files.walk(directory).use { stream ->
            stream.asSequence()
                .filter { Files.isRegularFile(it) }
                .filter { path ->
                    val name = path.fileName.toString().lowercase()
                    name.endsWith(".gpx") || name.endsWith(".gpx.gz") ||
                        name.endsWith(".tcx") || name.endsWith(".tcx.gz") ||
                        name.endsWith(".fit") || name.endsWith(".fit.gz")
                }
                .sorted()
                .forEach { file ->
                    total++
                    when (importSingleFile(file)) {
                        ImportResult.IMPORTED -> imported++
                        ImportResult.DUPLICATE -> duplicates++
                        ImportResult.INVALID -> invalid++
                    }
                }
        }

        log.info("GPX import finished: total={}, imported={}, duplicates={}, invalid={}",
            total, imported, duplicates, invalid)
        return ImportSummary(total, imported, duplicates, invalid)
    }

    private enum class ImportResult { IMPORTED, DUPLICATE, INVALID }

    private fun importSingleFile(file: Path, userId: Long = 1L): ImportResult {
        val bytes = Files.readAllBytes(file)
        val hash = sha256Hex(bytes)

        val exists = jdbcTemplate.queryForObject(
            "SELECT COUNT(*) FROM activities WHERE file_hash = ? AND user_id = ?",
            Int::class.java,
            hash,
            userId
        ) ?: 0

        if (exists > 0) return ImportResult.DUPLICATE

        val parsed = runCatching {
            val fileName = file.fileName.toString().lowercase()
            val rawStream = bytes.inputStream()
            val inputStream = if (fileName.endsWith(".gz")) {
                GZIPInputStream(rawStream)
            } else {
                rawStream
            }
            val isTcx = fileName.endsWith(".tcx") || fileName.endsWith(".tcx.gz")
            val isFit = fileName.endsWith(".fit") || fileName.endsWith(".fit.gz")
            inputStream.use {
                when {
                    isFit -> fitParser.parse(it, fileName)
                    isTcx -> tcxParser.parse(it)
                    else -> gpxParser.parse(it)
                }
            }
        }.getOrElse { ex ->
            log.warn("Failed to parse GPX file {}: {}", file, ex.message)
            return ImportResult.INVALID
        }

        if (parsed.points.size < 2 || !ActivityTypeFilter.isAllowed(parsed.activityType)) {
            return ImportResult.INVALID
        }

        val wkt = buildLineStringWkt(parsed.points)

        // Simplify geometry with ~2.5m tolerance (0.000025 deg) for disk-optimal storage
        jdbcTemplate.update(
            """
            INSERT INTO activities (file_hash, name, activity_type, started_at, distance_m, geom, user_id)
            VALUES (
                ?,
                ?,
                ?,
                ?,
                ST_Length(ST_GeomFromText(?, 4326)::geography),
                ST_SimplifyPreserveTopology(ST_GeomFromText(?, 4326), 0.000025),
                ?
            )
            """.trimIndent(),
            hash,
            parsed.name ?: file.fileName.toString(),
            parsed.activityType,
            parsed.startedAt?.let { Timestamp.from(it) },
            wkt,
            wkt,
            userId
        )

        return ImportResult.IMPORTED
    }

    private fun buildLineStringWkt(points: List<TrackPoint>): String =
        points.joinToString(prefix = "LINESTRING(", postfix = ")", separator = ",") {
            "${it.lon} ${it.lat}"
        }

    private fun sha256Hex(bytes: ByteArray): String =
        MessageDigest.getInstance("SHA-256")
            .digest(bytes)
            .joinToString("") { "%02x".format(it) }
}
