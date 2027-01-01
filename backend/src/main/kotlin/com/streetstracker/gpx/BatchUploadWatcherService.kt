package com.streetstracker.gpx

import com.streetstracker.events.ActivitiesImportedEvent
import org.slf4j.LoggerFactory
import org.springframework.beans.factory.annotation.Value
import org.springframework.context.ApplicationEventPublisher
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.scheduling.annotation.Scheduled
import org.springframework.stereotype.Service
import java.nio.file.Files
import java.nio.file.Path
import java.nio.file.StandardCopyOption
import java.security.MessageDigest
import java.sql.Timestamp
import java.time.Instant
import java.util.Collections
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.zip.GZIPInputStream
import java.util.zip.ZipInputStream
import kotlin.streams.asSequence

data class BatchUploadStatusDto(
    val enabled: Boolean,
    val running: Boolean,
    val uploadDir: String,
    val pendingCount: Int,
    val processingCount: Int = 0,
    val completedCount: Int,
    val ignoredCount: Int = 0,
    val duplicatedCount: Int = 0,
    val addedCount: Int = 0,
    val errorCount: Int,
    val elapsedMs: Long = 0L,
    val ratePerSec: Double = 0.0,
    val lastProcessedFile: String?,
    val lastError: String?,
    val recentErrors: List<String> = emptyList(),
    val diskUsageBytes: Long = 0L
)

@Service
class BatchUploadWatcherService(
    private val gpxParser: GpxParser,
    private val tcxParser: TcxParser,
    private val jdbcTemplate: JdbcTemplate,
    @Value("\${streets-tracker.batch-upload.enabled:true}")
    initialEnabled: Boolean,
    @param:Value("\${streets-tracker.batch-upload.dir:./batch/upload}")
    private val uploadDirPath: String,
    private val eventPublisher: ApplicationEventPublisher?
) {
    private val log = LoggerFactory.getLogger(javaClass)
    private val fitParser = FitParser()
    private val enabled = AtomicBoolean(initialEnabled)
    private val running = AtomicBoolean(false)
    private val stopRequested = AtomicBoolean(false)
    private val batchTotal = AtomicInteger(0)
    private val batchCompleted = AtomicInteger(0)
    private val batchProcessing = AtomicInteger(0)
    private val batchIgnored = AtomicInteger(0)
    private val batchDuplicated = AtomicInteger(0)
    private val batchAdded = AtomicInteger(0)
    @Volatile private var batchStartedAtMs: Long = 0L
    @Volatile private var batchFinishedAtMs: Long = 0L
    private val currentBatchUserId = java.util.concurrent.atomic.AtomicLong(1L)

    fun setBatchUserId(userId: Long) {
        currentBatchUserId.set(userId)
    }

    fun requestStop(): BatchUploadStatusDto {
        stopRequested.set(true)
        return getStatus()
    }
    private val batchErrors = AtomicInteger(0)
    private val recentErrors = Collections.synchronizedList(mutableListOf<String>())
    @Volatile private var lastProcessedFile: String? = null
    @Volatile private var lastError: String? = null

    private fun recordError(fileName: String, reason: String) {
        val msg = "$fileName: $reason"
        lastError = msg
        synchronized(recentErrors) {
            if (recentErrors.size >= MAX_RECENT_ERRORS) {
                recentErrors.removeAt(0)
            }
            recentErrors.add(msg)
        }
    }

    companion object {
        internal const val MAX_RECENT_ERRORS = 50
        internal const val PARSE_CHUNK_SIZE = 50
    }

    fun setEnabled(value: Boolean): BatchUploadStatusDto {
        enabled.set(value)
        return getStatus()
    }

    @Volatile
    private var cachedDiskUsageBytes: Long = 0L

    @Volatile
    private var cachedPendingCount: Int = 0

    @Volatile
    private var cachedFsStatsExpiresAtMs: Long = 0L

    fun getStatus(): BatchUploadStatusDto {
        val uploadDir = Path.of(uploadDirPath).toAbsolutePath().normalize()
        val now = System.currentTimeMillis()
        if (now >= cachedFsStatsExpiresAtMs) {
            val parentDir = uploadDir.parent ?: uploadDir
            cachedDiskUsageBytes = folderSizeBytes(uploadDir) +
                folderSizeBytes(parentDir.resolve("completed")) +
                folderSizeBytes(parentDir.resolve("error"))
            cachedPendingCount = countGpxFiles(uploadDir)
            cachedFsStatsExpiresAtMs = now + 5_000L
        }
        val totalBytes = cachedDiskUsageBytes
        val pendingCount = cachedPendingCount
        return BatchUploadStatusDto(
            enabled = enabled.get(),
            running = running.get(),
            uploadDir = uploadDir.toString(),
            pendingCount = pendingCount,
            processingCount = batchProcessing.get(),
            completedCount = batchCompleted.get(),
            ignoredCount = batchIgnored.get(),
            duplicatedCount = batchDuplicated.get(),
            addedCount = batchAdded.get(),
            errorCount = batchErrors.get(),
            elapsedMs = if (batchStartedAtMs > 0L) {
                val end = if (running.get() || batchFinishedAtMs == 0L) System.currentTimeMillis() else batchFinishedAtMs
                (end - batchStartedAtMs).coerceAtLeast(0L)
            } else {
                0L
            },
            ratePerSec = if (batchStartedAtMs > 0L) {
                val end = if (running.get() || batchFinishedAtMs == 0L) System.currentTimeMillis() else batchFinishedAtMs
                val sec = (end - batchStartedAtMs) / 1000.0
                if (sec > 0.0) (batchCompleted.get() + batchErrors.get()) / sec else 0.0
            } else {
                0.0
            },
            lastProcessedFile = lastProcessedFile,
            lastError = lastError,
            recentErrors = synchronized(recentErrors) { recentErrors.toList() },
            diskUsageBytes = totalBytes
        )
    }

    fun clearAllFiles(): BatchUploadStatusDto {
        val uploadDir = Path.of(uploadDirPath).toAbsolutePath().normalize()
        val parentDir = uploadDir.parent ?: uploadDir
        listOf(uploadDir, parentDir.resolve("completed"), parentDir.resolve("error")).forEach { dir ->
            if (Files.isDirectory(dir)) {
                Files.list(dir).use { stream ->
                    stream.asSequence().filter { Files.isRegularFile(it) }.forEach { Files.deleteIfExists(it) }
                }
            }
        }
        batchTotal.set(0)
        batchProcessing.set(0)
        batchCompleted.set(0)
        batchIgnored.set(0)
        batchDuplicated.set(0)
        batchAdded.set(0)
        batchErrors.set(0)
        lastProcessedFile = null
        lastError = null
        recentErrors.clear()
        return getStatus()
    }

    private fun folderSizeBytes(dir: Path): Long {
        if (!Files.isDirectory(dir)) return 0L
        return runCatching {
            Files.list(dir).use { stream ->
                stream.asSequence()
                    .filter { Files.isRegularFile(it) }
                    .sumOf { runCatching { Files.size(it) }.getOrDefault(0L) }
            }
        }.getOrDefault(0L)
    }

    fun retryErrors(): BatchUploadStatusDto {
        val uploadDir = Path.of(uploadDirPath).toAbsolutePath().normalize()
        val errorDir = (uploadDir.parent ?: uploadDir).resolve("error")
        if (Files.isDirectory(errorDir)) {
            Files.list(errorDir).use { stream ->
                stream.asSequence().filter { Files.isRegularFile(it) }.forEach { file ->
                    Files.move(file, uploadDir.resolve(file.fileName), StandardCopyOption.REPLACE_EXISTING)
                }
            }
        }
        lastError = null
        Thread.startVirtualThread { processUploadFolder() }
        return getStatus()
    }

    private fun countGpxFiles(dir: Path): Int {
        if (!Files.isDirectory(dir)) return 0
        return Files.list(dir).use { stream ->
            stream.asSequence().count { Files.isRegularFile(it) }
        }
    }

    private data class CandidateFile(
        val path: Path,
        val bytes: ByteArray,
        val parsed: ParsedGpx?,
        val sortTime: Instant
    )

    @Scheduled(fixedDelay = 2_000)
    fun processUploadFolder() {
        if (!enabled.get() || !running.compareAndSet(false, true)) return
        var batchRunStarted = false
        try {

        val uploadDir = Path.of(uploadDirPath).toAbsolutePath().normalize()
        val parentDir = uploadDir.parent ?: uploadDir
        val completedDir = parentDir.resolve("completed")
        val errorDir = parentDir.resolve("error")

        Files.createDirectories(uploadDir)
        Files.createDirectories(completedDir)
        Files.createDirectories(errorDir)

        // Unpack any .zip archives in uploadDir first so entries are resumable & sorted chronologically
        extractZipArchives(uploadDir, completedDir, errorDir)

        val files = Files.list(uploadDir).use { stream ->
            stream.asSequence()
                .filter { Files.isRegularFile(it) }
                .filter { p ->
                    val name = p.fileName.toString().lowercase()
                    name.endsWith(".gpx") || name.endsWith(".tcx") || name.endsWith(".fit") || name.endsWith(".gz")
                }
                .toList()
        }

        if (files.isEmpty()) return

        // Reset counters at the start of each new batch run
        batchRunStarted = true
        stopRequested.set(false)
        batchStartedAtMs = System.currentTimeMillis()
        batchFinishedAtMs = 0L
        batchTotal.set(files.size)
        batchProcessing.set(0)
        batchCompleted.set(0)
        batchIgnored.set(0)
        batchDuplicated.set(0)
        batchAdded.set(0)
        batchErrors.set(0)
        lastProcessedFile = null
        lastError = null
        recentErrors.clear()

        // Parse and import in bounded chunks so we never hold all files/trackpoints in heap at once.
        val maxHeapMb = Runtime.getRuntime().maxMemory() / (1024 * 1024)
        val maxParsers = when {
            maxHeapMb < 512 -> 2
            maxHeapMb < 2048 -> 4
            else -> 8
        }
        val parsePermits = java.util.concurrent.Semaphore(maxParsers)
        val sortedFiles = files.sortedBy { file ->
            runCatching { Files.getLastModifiedTime(file).toInstant() }.getOrDefault(Instant.EPOCH)
        }

        val importedIds = mutableListOf<Long>()
        val batchUserId = currentBatchUserId.get()
        val existingHashes = jdbcTemplate.queryForList(
            "SELECT file_hash FROM activities WHERE user_id = ? AND started_at IS NOT NULL",
            String::class.java,
            batchUserId
        ).toHashSet()

        val executor = java.util.concurrent.Executors.newVirtualThreadPerTaskExecutor()
        try {
        for (chunk in sortedFiles.chunked(PARSE_CHUNK_SIZE)) {
            if (stopRequested.get()) {
                log.info("Batch upload stopped by user request after {} processed file(s)", batchCompleted.get())
                break
            }
            val candidates = chunk.map { file ->
                executor.submit<CandidateFile?> {
                    if (stopRequested.get()) return@submit null
                    parsePermits.acquire()
                    try {
                        if (stopRequested.get()) return@submit null
                        val (bytes, parsed) = parseActivityFile(file)
                        val fallbackTime = runCatching { Files.getLastModifiedTime(file).toInstant() }
                            .getOrDefault(Instant.EPOCH)

                        CandidateFile(
                            path = file,
                            bytes = bytes,
                            parsed = parsed,
                            sortTime = parsed?.startedAt ?: fallbackTime
                        )
                    } finally {
                        parsePermits.release()
                    }
                }
            }.mapNotNull { it.get() }.sortedBy { it.sortTime }
        for (candidate in candidates) {
            if (stopRequested.get()) {
                log.info("Batch upload stopped by user request after {} processed file(s)", batchCompleted.get())
                break
            }
            val file = candidate.path
            val parsed = candidate.parsed
            if (parsed == null || parsed.points.size < 2) {
                val fileName = file.fileName.toString()
                val lower = fileName.lowercase()
                val formatLabel = when {
                    lower.endsWith(".fit.gz") -> "FIT (gzip)"
                    lower.endsWith(".tcx.gz") -> "TCX (gzip)"
                    lower.endsWith(".gpx.gz") -> "GPX (gzip)"
                    lower.endsWith(".fit") -> "FIT"
                    lower.endsWith(".tcx") -> "TCX"
                    lower.endsWith(".gpx") -> "GPX"
                    lower.endsWith(".gz") -> "GZ archive"
                    else -> "GPX/TCX/FIT"
                }
                val reason = if (parsed == null) {
                    "Failed to parse $formatLabel file ($fileName)"
                } else {
                    "Less than 2 trackpoints (${parsed.points.size}) in $formatLabel file"
                }
                log.warn("Batch upload error ({}): {}", reason, fileName)
                batchErrors.incrementAndGet()
                recordError(fileName, reason)
                Files.move(file, errorDir.resolve(file.fileName), StandardCopyOption.REPLACE_EXISTING)
                continue
            }

            batchProcessing.incrementAndGet()
            try {
            runCatching {
                val hash = sha256Hex(candidate.bytes)
                val exists = if (hash in existingHashes) 1 else 0

                var rejectDetails: String? = null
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
                        log.warn(
                            "Activity type '{}' treated as 'walking' for verification (file={}, distance={} km, avgSpeed={} km/h incl. pauses)",
                            parsed.activityType ?: "none",
                            file.fileName,
                            "%.2f".format(distM / 1000.0),
                            if (elapsedSec > 0.0) "%.2f".format(avgKmh) else "unknown"
                        )
                        "walking"
                    } else {
                        val distStr = "%.2f km".format(distM / 1000.0)
                        rejectDetails = if (elapsedSec > 0.0) {
                            val avgKmh = (distM / elapsedSec) * 3.6
                            " (distance=$distStr, elapsed=${"%.1f".format(elapsedSec / 60.0)} min, avgSpeed=${"%.2f".format(avgKmh)} km/h)"
                        } else {
                            " (distance=$distStr, elapsed=unknown)"
                        }
                        null
                    }
                } else {
                    null
                }

                if (resolvedType == null) {
                    val reason = "Unsupported or missing activity type: ${parsed.activityType ?: "none"}${rejectDetails ?: ""}"
                    log.warn("Batch upload skipped ({}): {}", reason, file.fileName)
                    batchIgnored.incrementAndGet()
                    recordError(file.fileName.toString(), reason)
                } else if (exists == 0) {
                    val wkt = parsed.points.joinToString(prefix = "LINESTRING(", postfix = ")", separator = ",") {
                        "${it.lon} ${it.lat}"
                    }
                    val duplicateByTime = if (parsed.startedAt != null) {
                        jdbcTemplate.queryForObject(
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
                            wkt,
                            batchUserId,
                            Timestamp.from(parsed.startedAt),
                            Timestamp.from(parsed.startedAt)
                        ) ?: 0
                    } else 0
                    if (duplicateByTime > 0) {
                        batchDuplicated.incrementAndGet()
                        log.info("Batch upload skipped (fuzzy duplicate near {}): {}", parsed.startedAt, file.fileName)
                    } else {
                        jdbcTemplate.update(
                            "DELETE FROM activities WHERE file_hash = ? AND user_id = ? AND started_at IS NULL",
                            hash,
                            batchUserId
                        )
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
                            parsed.name ?: file.fileName.toString(),
                            resolvedType,
                            parsed.startedAt?.let { Timestamp.from(it) },
                            wkt,
                            wkt,
                            batchUserId
                        )
                        existingHashes.add(hash)
                        if (insertedId != null) {
                            importedIds.add(insertedId)
                            batchAdded.incrementAndGet()
                        }
                    }
                } else {
                    batchDuplicated.incrementAndGet()
                    log.info("Batch upload skipped (duplicate hash): {}", file.fileName)
                }

                Files.move(file, completedDir.resolve(file.fileName), StandardCopyOption.REPLACE_EXISTING)
                batchCompleted.incrementAndGet()
                lastProcessedFile = file.fileName.toString()
                log.info("Batch upload completed: {}", file.fileName)
            }.onFailure { ex ->
                batchErrors.incrementAndGet()
                recordError(file.fileName.toString(), ex.message ?: "Unknown error")
                log.error("Batch upload failed for {}: {}", file.fileName, ex.message)
                runCatching {
                    Files.move(file, errorDir.resolve(file.fileName), StandardCopyOption.REPLACE_EXISTING)
                }
            }
            } finally {
                batchProcessing.decrementAndGet()
            }
        }
        }
        } finally {
            executor.close()
        }
        if (importedIds.isNotEmpty()) {
            eventPublisher?.publishEvent(ActivitiesImportedEvent(importedIds))
        }
        } finally {
            batchProcessing.set(0)
            if (batchRunStarted) {
                batchFinishedAtMs = System.currentTimeMillis()
            }
            running.set(false)
        }
    }

    private fun extractZipArchives(uploadDir: Path, completedDir: Path, errorDir: Path) {
        val zips = Files.list(uploadDir).use { stream ->
            stream.asSequence()
                .filter { Files.isRegularFile(it) && it.fileName.toString().lowercase().endsWith(".zip") }
                .toList()
        }
        for (zipPath in zips) {
            val zipName = zipPath.fileName.toString()
            runCatching {
                var extractedCount = 0
                var skippedEntries = 0
                var entryErrors = 0
                ZipInputStream(Files.newInputStream(zipPath)).use { zis ->
                    var entry = zis.nextEntry
                    while (entry != null) {
                        val rawEntryName = entry.name
                        if (!entry.isDirectory) {
                            val entryName = Path.of(rawEntryName).fileName.toString()
                            val lower = entryName.lowercase()
                            if (lower.endsWith(".gpx") || lower.endsWith(".tcx") || lower.endsWith(".fit") || lower.endsWith(".gz")) {
                                try {
                                    Files.copy(zis, uploadDir.resolve(entryName), StandardCopyOption.REPLACE_EXISTING)
                                    extractedCount++
                                } catch (entryEx: Exception) {
                                    entryErrors++
                                    batchErrors.incrementAndGet()
                                    val msg = "Failed to extract $zipName!$rawEntryName: ${entryEx.message ?: entryEx.javaClass.simpleName}"
                                    log.error("Batch upload zip entry error: {}", msg, entryEx)
                                    recordError("$zipName!$entryName", entryEx.message ?: "Extraction failed")
                                }
                            } else {
                                skippedEntries++
                            }
                        }
                        zis.closeEntry()
                        entry = zis.nextEntry
                    }
                }
                if (extractedCount == 0) {
                    val msg = "No supported activity files (.gpx/.tcx/.fit/.gz) found in archive ($skippedEntries skipped, $entryErrors errors)"
                    log.warn("Batch upload zip warning ({}): {}", zipName, msg)
                    recordError(zipName, msg)
                } else {
                    log.info(
                        "Extracted {} activity file(s) from {} ({} skipped, {} entry error(s))",
                        extractedCount,
                        zipName,
                        skippedEntries,
                        entryErrors
                    )
                }
                Files.move(zipPath, completedDir.resolve(zipPath.fileName), StandardCopyOption.REPLACE_EXISTING)
            }.onFailure { ex ->
                val msg = "Failed to extract ZIP archive: ${ex.message ?: ex.javaClass.simpleName}"
                batchErrors.incrementAndGet()
                recordError(zipName, msg)
                log.error("Batch upload zip extraction failed for {}: {}", zipName, msg, ex)
                runCatching { Files.move(zipPath, errorDir.resolve(zipPath.fileName), StandardCopyOption.REPLACE_EXISTING) }
            }
        }
    }

    private fun parseActivityFile(file: Path): Pair<ByteArray, ParsedGpx?> {
        val bytes = Files.readAllBytes(file)
        val lower = file.fileName.toString().lowercase()
        val parsed = runCatching {
            val rawBytes = if (lower.endsWith(".gz")) {
                GZIPInputStream(bytes.inputStream()).use { it.readAllBytes() }
            } else {
                bytes
            }
            val isFit = lower.endsWith(".fit") || lower.endsWith(".fit.gz") ||
                (rawBytes.size >= 12 && rawBytes[8] == '.'.code.toByte() && rawBytes[9] == 'F'.code.toByte() && rawBytes[10] == 'I'.code.toByte() && rawBytes[11] == 'T'.code.toByte())
            val isTcx = !isFit && (lower.endsWith(".tcx") || lower.endsWith(".tcx.gz") ||
                String(rawBytes, 0, minOf(rawBytes.size, 512), Charsets.UTF_8).contains("<TrainingCenterDatabase"))
            rawBytes.inputStream().use {
                when {
                    isFit -> fitParser.parse(it, null)
                    isTcx -> tcxParser.parse(it)
                    else -> gpxParser.parse(it)
                }
            }
        }.getOrNull()
        return bytes to parsed
    }

    private fun sha256Hex(bytes: ByteArray): String =
        MessageDigest.getInstance("SHA-256")
            .digest(bytes)
            .joinToString("") { "%02x".format(it) }
}
