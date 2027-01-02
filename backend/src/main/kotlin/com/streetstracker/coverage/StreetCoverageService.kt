package com.streetstracker.coverage

import com.fasterxml.jackson.databind.ObjectMapper
import com.streetstracker.admin.RuntimeConfigService
import com.streetstracker.events.ActivitiesDeletedEvent
import com.streetstracker.events.ActivitiesImportedEvent
import com.streetstracker.events.CoverageUpdatedEvent
import com.streetstracker.gpx.TrackPoint
import jakarta.annotation.PreDestroy
import org.slf4j.LoggerFactory
import org.springframework.context.ApplicationEventPublisher
import org.springframework.context.event.EventListener
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.stereotype.Service
import org.springframework.web.client.RestClient
import java.net.URLEncoder
import java.nio.charset.StandardCharsets
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger


@Service
class StreetCoverageService(
    private val jdbcTemplate: JdbcTemplate,
    private val objectMapper: ObjectMapper,
    private val runtimeConfigService: RuntimeConfigService,
    private val eventPublisher: ApplicationEventPublisher?
) {
    private val log = LoggerFactory.getLogger(javaClass)
    private val recalculating = AtomicBoolean(false)
    private val recalcPaused = AtomicBoolean(false)

    fun isRecalculatePaused(): Boolean = recalcPaused.get()
    fun getCurrentRecalcCity(): String? = currentRecalcCity
    fun getCurrentRecalcSegmentId(): Long? = currentRecalcSegmentId

    fun pauseRecalculate(): RecalculateStatusDto {
        recalcPaused.set(true)
        return getRecalculateStatus()
    }

    fun resumeRecalculate(): RecalculateStatusDto {
        recalcPaused.set(false)
        return getRecalculateStatus()
    }
    private val totalSegments = AtomicInteger(0)
    private val processedSegments = AtomicInteger(0)
    private val updatedSegments = AtomicInteger(0)
    @Volatile private var lastRecalcError: String? = null
    @Volatile private var currentRecalcCity: String? = null
    @Volatile private var currentRecalcSegmentId: Long? = null
    @Volatile private var lastCompletedSegmentId: Long = 0L

    fun getRecalculateStatus(): RecalculateStatusDto = RecalculateStatusDto(
        running = recalculating.get(),
        totalSegments = totalSegments.get(),
        processedSegments = processedSegments.get(),
        updatedSegments = updatedSegments.get(),
        lastError = lastRecalcError
    )

    @PreDestroy
    fun onShutdown() {
        recalculating.set(false)
    }

    fun stopRecalculate(): RecalculateStatusDto {
        recalculating.set(false)
        return getRecalculateStatus()
    }

    companion object {
        const val COMPLETION_THRESHOLD = 0.99
        private const val FOOT_ACTIVITY_TYPES_SQL =
            "LOWER(TRIM(COALESCE(act.activity_type, ''))) IN ('walk', 'walking', 'run', 'running', 'hike', 'hiking', 'trail_run', 'trail run', 'trailrun', 'virtualrun')"
    }

    /**
     * Node-based coverage calculation (CityStrides-style) using true-meter geography distance.
     * Immune to PostGIS TopologyException and avoids expensive polygon ST_Buffer/ST_UnaryUnion/ST_Intersection.
     */
    private fun buildCoverageUpsertSql(whereClause: String): String = """
        WITH params AS (
            SELECT
                LEAST(50.0, GREATEST(10.0, ? * 74500.0)) AS radius_m,
                (? >= 0) AS _unused_quad_segs,
                ? AS dwithin_deg
        ),
        seg_candidates AS (
            SELECT
                seg.id AS segment_id,
                seg.geom,
                seg.length_m,
                a.user_id,
                ST_ClipByBox2D(a.geom, ST_Expand(seg.geom, GREATEST(0.0012, p.dwithin_deg))) AS clipped_geom
            FROM street_segments seg
            CROSS JOIN params p
            JOIN activities a
              ON a.geom && ST_Expand(seg.geom, GREATEST(0.0012, p.dwithin_deg))
             AND ST_DWithin(seg.geom, a.geom, GREATEST(p.dwithin_deg, 0.0012))
             AND ${FOOT_ACTIVITY_TYPES_SQL.replace("act.", "a.")}
            $whereClause
        ),
        seg_users AS (
            SELECT DISTINCT segment_id, geom, length_m, user_id
            FROM seg_candidates
        ),
        sampled_pts AS (
            SELECT
                su.user_id,
                su.segment_id,
                su.geom,
                gs.i,
                EXISTS (
                    SELECT 1
                    FROM seg_candidates sc, params p
                    WHERE sc.segment_id = su.segment_id
                      AND sc.user_id = su.user_id
                      AND ST_DWithin(
                          ST_LineInterpolatePoint(su.geom, gs.i::double precision / GREATEST(1, gs.max_i))::geography,
                          sc.clipped_geom::geography,
                          p.radius_m
                      )
                ) AS is_hit,
                EXISTS (
                    SELECT 1
                    FROM seg_candidates sc, params p
                    WHERE sc.segment_id = su.segment_id
                      AND sc.user_id = su.user_id
                      AND ST_DWithin(
                          ST_LineInterpolatePoint(su.geom, gs.i::double precision / GREATEST(1, gs.max_i))::geography,
                          sc.clipped_geom::geography,
                          LEAST(120.0, p.radius_m * 3.0)
                      )
                ) AS is_near
            FROM seg_users su
            CROSS JOIN LATERAL (
                SELECT
                    generate_series(0, GREATEST(1, LEAST(100, CEIL(COALESCE(su.length_m, 10.0) / 5.0)::int))) AS i,
                    GREATEST(1, LEAST(100, CEIL(COALESCE(su.length_m, 10.0) / 5.0)::int)) AS max_i
            ) gs
        ),
        bridged_pts AS (
            SELECT
                user_id,
                segment_id,
                geom,
                i,
                is_hit,
                is_near,
                MIN(i) FILTER (WHERE is_hit) OVER (PARTITION BY user_id, segment_id) AS first_hit_i,
                MAX(i) FILTER (WHERE is_hit) OVER (PARTITION BY user_id, segment_id) AS last_hit_i
            FROM sampled_pts
        ),
        sampled_hits AS (
            SELECT
                user_id,
                segment_id,
                geom,
                COUNT(*)::double precision AS total_pts,
                COUNT(*) FILTER (
                    WHERE is_hit
                       OR (is_near AND first_hit_i IS NOT NULL AND last_hit_i IS NOT NULL AND i > first_hit_i AND i < last_hit_i)
                )::double precision AS hit_pts
            FROM bridged_pts
            GROUP BY user_id, segment_id, geom
        )
        INSERT INTO street_coverage (user_id, segment_id, covered_ratio, covered_geom, updated_at)
        SELECT
            user_id,
            segment_id,
            LEAST(1.0, hit_pts / NULLIF(total_pts, 0.0)) AS covered_ratio,
            CASE
                WHEN (hit_pts / NULLIF(total_pts, 0.0)) >= $COMPLETION_THRESHOLD THEN ST_Multi(geom)
                ELSE NULL
            END AS covered_geom,
            NOW()
        FROM sampled_hits
        ON CONFLICT (user_id, segment_id) DO UPDATE SET
            covered_ratio = EXCLUDED.covered_ratio,
            covered_geom = EXCLUDED.covered_geom,
            updated_at = NOW()
    """.trimIndent()

    fun recalculateNearActivityIds(activityIds: List<Long>): Int {
        if (activityIds.isEmpty()) return 0
        val placeholders = activityIds.joinToString(",") { "?" }
        val bufferDeg = runtimeConfigService.getRecalcBufferDeg()
        val quadSegs = runtimeConfigService.getRecalcQuadSegs()
        val dWithinDeg = runtimeConfigService.getRecalcDWithinDeg()
        val sql = buildCoverageUpsertSql(
            """
            WHERE EXISTS (
                SELECT 1 FROM activities a
                WHERE a.id IN ($placeholders)
                  AND seg.geom && ST_Expand(a.geom, 0.0004)
                  AND ST_DWithin(seg.geom, a.geom, ?)
            )
            """.trimIndent()
        )
        val params = arrayOf<Any>(bufferDeg, quadSegs, dWithinDeg, *activityIds.toTypedArray(), dWithinDeg)
        val updated = jdbcTemplate.update(sql, *params)
        refreshCityCoverageSummaryView()
        return updated
    }

    fun startRecalculateAsync(
        cityId: Long? = null,
        resume: Boolean = false,
        onlyMissing: Boolean = false
    ): RecalculateStatusDto {
        if (recalculating.compareAndSet(false, true)) {
            Thread.startVirtualThread {
                try {
                    lastRecalcError = null
                    val resumeFromId = if (resume) lastCompletedSegmentId else 0L
                    if (!resume) {
                        processedSegments.set(0)
                        updatedSegments.set(0)
                        lastCompletedSegmentId = 0L
                    }
                    val ids = if (cityId != null) {
                        jdbcTemplate.queryForList(
                            "SELECT seg.id FROM street_segments seg JOIN streets s ON s.id = seg.street_id WHERE s.city_id = ? AND seg.id > ? ORDER BY seg.id",
                            Long::class.java,
                            cityId,
                            resumeFromId
                        )
                    } else if (onlyMissing) {
                        jdbcTemplate.queryForList(
                            "SELECT seg.id FROM street_segments seg LEFT JOIN street_coverage cov ON cov.segment_id = seg.id WHERE cov.segment_id IS NULL AND seg.id > ? ORDER BY seg.id",
                            Long::class.java,
                            resumeFromId
                        )
                    } else {
                        jdbcTemplate.queryForList(
                            "SELECT id FROM street_segments WHERE id > ? ORDER BY id",
                            Long::class.java,
                            resumeFromId
                        )
                    }
                    totalSegments.set(ids.size)
                    log.info("Starting async coverage recalculation for cityId={} ({} segments)", cityId, ids.size)

                    val batchSize = runtimeConfigService.getRecalcBatchSize()
                    val chunks = ids.chunked(batchSize)
                    val workerCount = runtimeConfigService.getRecalcWorkers()
                    val executor = java.util.concurrent.Executors.newFixedThreadPool(workerCount)
                    try {
                        val deferredChunks = java.util.concurrent.ConcurrentLinkedQueue<List<Long>>()
                        val futures = chunks.map { chunk ->
                            executor.submit {
                                while (recalcPaused.get() && recalculating.get()) {
                                    Thread.sleep(250)
                                }
                                if (!recalculating.get()) return@submit
                                val bufferDeg = runtimeConfigService.getRecalcBufferDeg()
                                val dWithinDeg = runtimeConfigService.getRecalcDWithinDeg()
                                val quadSegs = runtimeConfigService.getRecalcQuadSegs()
                                val placeholders = chunk.joinToString(",") { "?" }
                                val sql = buildCoverageUpsertSql("WHERE seg.id IN ($placeholders)")
                                val params = arrayOf<Any>(bufferDeg, quadSegs, dWithinDeg, *chunk.toTypedArray())
                                val firstId = chunk.firstOrNull()
                                if (firstId != null) {
                                    currentRecalcSegmentId = firstId
                                    currentRecalcCity = runCatching {
                                        jdbcTemplate.query(
                                            "SELECT c.name FROM street_segments seg JOIN streets s ON s.id = seg.street_id JOIN cities c ON c.id = s.city_id WHERE seg.id = ? LIMIT 1",
                                            { rs, _ -> rs.getString("name") },
                                            firstId
                                        ).firstOrNull()
                                    }.getOrNull()
                                }
                                val runChunkWithTimeout = {
                                    jdbcTemplate.execute(org.springframework.jdbc.core.ConnectionCallback { conn ->
                                        conn.createStatement().use {
                                            it.execute("SET lock_timeout = 5000")
                                            it.execute("SET statement_timeout = 10000")
                                        }
                                        try {
                                            conn.prepareStatement(sql).use { ps ->
                                                params.forEachIndexed { idx, v -> ps.setObject(idx + 1, v) }
                                                ps.executeUpdate()
                                            }
                                        } finally {
                                            runCatching {
                                                conn.createStatement().use {
                                                    it.execute("RESET statement_timeout")
                                                    it.execute("RESET lock_timeout")
                                                }
                                            }
                                        }
                                    }) ?: 0
                                }
                                val chunkStartMs = System.currentTimeMillis()
                                val updated = try {
                                    runChunkWithTimeout()
                                } catch (ex: Exception) {
                                    if (ex.message?.contains("statement timeout", ignoreCase = true) == true) {
                                        log.warn("Recalc chunk {}..{} timed out, deferring to end", chunk.first(), chunk.last())
                                        deferredChunks.add(chunk)
                                        0
                                    } else {
                                        log.warn("Recalc chunk failed ({}), retrying once...", ex.message)
                                        Thread.sleep(500)
                                        try {
                                            runChunkWithTimeout()
                                        } catch (ex2: Exception) {
                                            log.warn("Recalc chunk retry failed ({}), deferring chunk {}..{} to end", ex2.message, chunk.first(), chunk.last())
                                            deferredChunks.add(chunk)
                                            0
                                        }
                                    }
                                }
                                val chunkElapsedMs = System.currentTimeMillis() - chunkStartMs
                                if (chunkElapsedMs > 5000L) {
                                    log.warn(
                                        "Slow recalc chunk: city='{}', segments={}..{}, took {} ms",
                                        currentRecalcCity ?: "?",
                                        chunk.first(),
                                        chunk.last(),
                                        chunkElapsedMs
                                    )
                                }
                                updatedSegments.addAndGet(updated)
                                val proc = processedSegments.addAndGet(chunk.size)
                                if (proc % 1000 < chunk.size) {
                                    log.info(
                                        "Coverage recalc progress: {}/{} segments ({} updated), currentCity='{}'",
                                        proc,
                                        totalSegments.get(),
                                        updatedSegments.get(),
                                        currentRecalcCity ?: "?"
                                    )
                                }
                                chunk.maxOrNull()?.let { maxId ->
                                    if (maxId > lastCompletedSegmentId) lastCompletedSegmentId = maxId
                                }
                            }
                        }
                        futures.forEach { it.get() }
                        if (deferredChunks.isNotEmpty() && recalculating.get()) {
                            currentRecalcCity = "Retrying ${deferredChunks.size} deferred chunks..."
                            log.info("Processing {} deferred recalc chunks adaptively (50 -> 10 -> 1)...", deferredChunks.size)
                            val bufferDeg = runtimeConfigService.getRecalcBufferDeg()
                            val dWithinDeg = runtimeConfigService.getRecalcDWithinDeg()
                            val bufferQuadSegs = runtimeConfigService.getRecalcQuadSegs()
                            val pending = ArrayDeque<List<Long>>()
                            deferredChunks.forEach { bigChunk ->
                                val splitSize = nextAdaptiveChunkSize(bigChunk.size)
                                if (splitSize > 0) {
                                    bigChunk.chunked(splitSize).forEach { pending.addLast(it) }
                                } else {
                                    pending.addLast(bigChunk)
                                }
                            }
                            val totalDeferredSegments = pending.sumOf { it.size }
                            var processedDeferredSegments = 0
                            while (pending.isNotEmpty()) {
                                if (!recalculating.get()) break
                                val sub = pending.removeFirst()
                                currentRecalcCity = "Retrying deferred: $processedDeferredSegments/$totalDeferredSegments seg (${pending.size} queued, size=${sub.size}, id=${sub.first()}..${sub.last()})"
                                val subPlaceholders = sub.joinToString(",") { "?" }
                                val subSql = buildCoverageUpsertSql("WHERE seg.id IN ($subPlaceholders)")
                                val subParams = arrayOf<Any>(bufferDeg, bufferQuadSegs, dWithinDeg, *sub.toTypedArray())
                                try {
                                    val timeoutMs = if (sub.size > 1) 20000 else 60000
                                    val u = jdbcTemplate.execute(org.springframework.jdbc.core.ConnectionCallback { conn ->
                                        conn.createStatement().use { it.execute("SET statement_timeout = $timeoutMs") }
                                        try {
                                            conn.prepareStatement(subSql).use { ps ->
                                                subParams.forEachIndexed { idx, v -> ps.setObject(idx + 1, v) }
                                                ps.executeUpdate()
                                            }
                                        } finally {
                                            runCatching { conn.createStatement().use { it.execute("RESET statement_timeout") } }
                                        }
                                    }) ?: 0
                                    updatedSegments.addAndGet(u)
                                    processedDeferredSegments += sub.size
                                } catch (ex: Exception) {
                                    val nextSize = nextAdaptiveChunkSize(sub.size)
                                    val msg = ex.message ?: ""
                                    val shouldSplit = msg.contains("statement timeout", ignoreCase = true) ||
                                        msg.contains("I/O error", ignoreCase = true) ||
                                        msg.contains("connection has been closed", ignoreCase = true)
                                    if (shouldSplit && nextSize > 0) {
                                        log.warn(
                                            "Deferred recalc sub-chunk {}..{} (size={}) failed ({}); splitting to size={}",
                                            sub.first(),
                                            sub.last(),
                                            sub.size,
                                            msg,
                                            nextSize
                                        )
                                        sub.chunked(nextSize).forEach { pending.addLast(it) }
                                    } else {
                                        processedDeferredSegments += sub.size
                                        log.warn(
                                            "Deferred recalc sub-chunk {}..{} (size={}) failed: {}",
                                            sub.first(),
                                            sub.last(),
                                            sub.size,
                                            ex.message
                                        )
                                    }
                                }
                            }
                        }
                    } finally {
                        executor.shutdownNow()
                    }
                    log.info("Finished async coverage recalculation: processed={}, updated={}", processedSegments.get(), updatedSegments.get())
                    currentRecalcCity = "Refreshing city coverage summary..."
                    refreshCityCoverageSummaryView()
                } catch (ex: Exception) {
                    lastRecalcError = ex.message
                    log.error("Async coverage recalculation failed: {}", ex.message, ex)
                } finally {
                    currentRecalcCity = null
                    currentRecalcSegmentId = null
                    recalculating.set(false)
                }
            }
        }
        return getRecalculateStatus()
    }

    /**
     * Computes segment-level street coverage by buffering GPS activity tracks
     * (~20m tolerance for GPS drift) and intersecting them with OSM street segments.
     */
    fun recalculateCoverage(cityId: Long? = null): RecalculateSummary {
        val cityFilter = if (cityId != null) "WHERE s.city_id = ?" else ""
        val sql = """
            INSERT INTO street_coverage (segment_id, covered_ratio, covered_geom, updated_at)
            SELECT
                seg.id AS segment_id,
                LEAST(1.0, COALESCE(ST_Length(ST_CollectionExtract(ST_Intersection(seg.geom, buffered.union_geom), 2)::geography), 0.0) / NULLIF(seg.length_m, 0.0)) AS covered_ratio,
                ST_Multi(ST_CollectionExtract(ST_Intersection(seg.geom, buffered.union_geom), 2)) AS covered_geom,
                NOW()
            FROM street_segments seg
            JOIN streets s ON s.id = seg.street_id
            JOIN LATERAL (
                SELECT ST_Union(ST_Buffer(act.geom::geography, 35.0)::geometry) AS union_geom
                FROM activities act
                WHERE ST_DWithin(seg.geom::geography, act.geom::geography, 35.0)
            ) buffered ON buffered.union_geom IS NOT NULL
            $cityFilter
            ON CONFLICT (segment_id) DO UPDATE SET
                covered_ratio = EXCLUDED.covered_ratio,
                covered_geom = EXCLUDED.covered_geom,
                updated_at = NOW()
        """.trimIndent()

        val updated = if (cityId != null) {
            jdbcTemplate.update(sql, cityId)
        } else {
            jdbcTemplate.update(sql)
        }

        log.info("Recalculated street coverage: {} segments updated", updated)
        return RecalculateSummary(updated)
    }

    fun getCurrentStreet(lat: Double, lon: Double, userId: Long = 1L): StreetCoverageDto? {
        val sql = """
            WITH nearest AS (
                SELECT seg.street_id,
                       ST_Distance(seg.geom::geography, ST_SetSRID(ST_MakePoint(?, ?), 4326)::geography) AS dist_m
                FROM street_segments seg
                WHERE ST_DWithin(seg.geom::geography, ST_SetSRID(ST_MakePoint(?, ?), 4326)::geography, 50.0)
                ORDER BY dist_m ASC
                LIMIT 1
            )
            SELECT
                s.id AS street_id,
                s.name AS street_name,
                s.highway,
                s.total_length_m,
                COALESCE(SUM(seg.length_m * COALESCE(cov.covered_ratio, 0.0)), 0.0) AS covered_length_m,
                n.dist_m AS distance_to_user_m
            FROM nearest n
            JOIN streets s ON s.id = n.street_id
            JOIN street_segments seg ON seg.street_id = s.id
            LEFT JOIN street_coverage cov ON cov.segment_id = seg.id AND cov.user_id = ?
            GROUP BY s.id, s.name, s.highway, s.total_length_m, n.dist_m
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
                coveredRatio = if (total > 0) covered / total else 0.0,
                distanceToUserM = rs.getDouble("distance_to_user_m")
            )
        }, lon, lat, lon, lat, userId).firstOrNull()
    }

    fun getNearbyStreets(lat: Double, lon: Double, radiusMeters: Double = 300.0, userId: Long = 1L): List<StreetCoverageDto> {
        val sql = """
            WITH nearby AS (
                SELECT
                    seg.street_id,
                    MIN(ST_Distance(seg.geom::geography, ST_SetSRID(ST_MakePoint(?, ?), 4326)::geography)) AS distance_to_user_m
                FROM street_segments seg
                WHERE ST_DWithin(seg.geom::geography, ST_SetSRID(ST_MakePoint(?, ?), 4326)::geography, ?)
                GROUP BY seg.street_id
            )
            SELECT
                s.id AS street_id,
                s.name AS street_name,
                s.highway,
                s.total_length_m,
                COALESCE(SUM(seg.length_m * COALESCE(cov.covered_ratio, 0.0)), 0.0) AS covered_length_m,
                n.distance_to_user_m
            FROM nearby n
            JOIN streets s ON s.id = n.street_id
            JOIN street_segments seg ON seg.street_id = s.id
            LEFT JOIN street_coverage cov ON cov.segment_id = seg.id AND cov.user_id = ?
            GROUP BY s.id, s.name, s.highway, s.total_length_m, n.distance_to_user_m
            ORDER BY n.distance_to_user_m ASC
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
                coveredRatio = if (total > 0) covered / total else 0.0,
                distanceToUserM = rs.getDouble("distance_to_user_m")
            )
        }, lon, lat, lon, lat, radiusMeters, userId)
    }

    @Volatile private var cachedCitySummaries: List<CityCoverageDto>? = null
    @Volatile private var cachedCitySummariesExpiresAtMs: Long = 0L

    private data class CachedEntry<T>(val value: T, val expiresAtMs: Long)
    private val cityDetailsCache: MutableMap<String, CachedEntry<CityDetailsDto>> =
        java.util.Collections.synchronizedMap(
            object : LinkedHashMap<String, CachedEntry<CityDetailsDto>>(16, 0.75f, true) {
                override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, CachedEntry<CityDetailsDto>>?): Boolean =
                    size > 16
            }
        )
    private val cityTracksCache: MutableMap<String, CachedEntry<List<List<TrackPoint>>>> =
        java.util.Collections.synchronizedMap(
            object : LinkedHashMap<String, CachedEntry<List<List<TrackPoint>>>>(16, 0.75f, true) {
                override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, CachedEntry<List<List<TrackPoint>>>>?): Boolean =
                    size > 16
            }
        )

    fun refreshCityCoverageSummaryView() {
        runCatching {
            jdbcTemplate.execute("REFRESH MATERIALIZED VIEW CONCURRENTLY city_coverage_summary")
        }.onFailure { err ->
            log.warn("Concurrent MV refresh failed, falling back to non-concurrent: {}", err.message)
            runCatching { jdbcTemplate.execute("REFRESH MATERIALIZED VIEW city_coverage_summary") }
                .onFailure { fallbackErr -> log.warn("Non-concurrent MV refresh failed: {}", fallbackErr.message) }
        }
        runCatching {
            jdbcTemplate.update(
                """
                INSERT INTO city_coverage_snapshots (city_id, snapshot_date, total_streets, covered_streets, total_length_m, covered_length_m)
                SELECT city_id, CURRENT_DATE, total_streets, covered_streets, total_length_m, covered_length_m
                FROM city_coverage_summary
                ON CONFLICT (city_id, snapshot_date) DO UPDATE SET
                    total_streets = EXCLUDED.total_streets,
                    covered_streets = EXCLUDED.covered_streets,
                    total_length_m = EXCLUDED.total_length_m,
                    covered_length_m = EXCLUDED.covered_length_m
                """.trimIndent()
            )
        }.onFailure { err -> log.warn("Failed to upsert city coverage snapshot: {}", err.message) }
        cachedCitySummaries = null
        cityDetailsCache.clear()
        cityTracksCache.clear()
        eventPublisher?.publishEvent(CoverageUpdatedEvent)
    }

    @EventListener
    fun onActivitiesDeleted(event: ActivitiesDeletedEvent) {
        if (event.affectedSegmentIds.isEmpty()) return
        Thread.startVirtualThread {
            if (!recalculating.compareAndSet(false, true)) return@startVirtualThread
            try {
                val dWithinDeg = runtimeConfigService.getRecalcDWithinDeg()
                val bufferDeg = runtimeConfigService.getRecalcBufferDeg()
                val quadSegs = runtimeConfigService.getRecalcQuadSegs()
                for (chunk in event.affectedSegmentIds.chunked(200)) {
                    val placeholders = chunk.joinToString(",") { "?" }
                    jdbcTemplate.update(
                        "DELETE FROM street_coverage WHERE segment_id IN ($placeholders)",
                        *chunk.toTypedArray()
                    )
                    jdbcTemplate.update(
                        buildCoverageUpsertSql("WHERE seg.id IN ($placeholders)"),
                        bufferDeg, quadSegs, dWithinDeg, *chunk.toTypedArray()
                    )
                }
                refreshCityCoverageSummaryView()
            } finally {
                recalculating.set(false)
            }
        }
    }

    fun recalculateForActivityIdsAsync(activityIds: List<Long>) {
        if (activityIds.isEmpty()) return
        Thread.startVirtualThread {
            if (!recalculating.compareAndSet(false, true)) return@startVirtualThread
            try {
                val dWithinDeg = runtimeConfigService.getRecalcDWithinDeg()
                val bufferDeg = runtimeConfigService.getRecalcBufferDeg()
                val quadSegs = runtimeConfigService.getRecalcQuadSegs()
                val placeholders = activityIds.joinToString(",") { "?" }
                val segArgs = (activityIds.map { it as Any } + dWithinDeg).toTypedArray()
                val segIds = jdbcTemplate.queryForList(
                    """
                    SELECT DISTINCT seg.id
                    FROM street_segments seg
                    JOIN activities act ON act.id IN ($placeholders)
                    WHERE act.geom && ST_Expand(seg.geom, 0.0004)
                      AND ST_DWithin(seg.geom, act.geom, ?)
                    ORDER BY seg.id
                    """.trimIndent(),
                    Long::class.java,
                    *segArgs
                )
                if (segIds.isEmpty()) return@startVirtualThread
                totalSegments.set(segIds.size)
                processedSegments.set(0)
                updatedSegments.set(0)
                log.info("Incremental coverage recalc for {} newly imported activities -> {} segments", activityIds.size, segIds.size)

                val batchSize = runtimeConfigService.getRecalcBatchSize()
                for (chunk in segIds.chunked(batchSize)) {
                    if (!recalculating.get()) break
                    val segPlaceholders = chunk.joinToString(",") { "?" }
                    val sql = buildCoverageUpsertSql("WHERE seg.id IN ($segPlaceholders)")
                    val args = (listOf<Any>(bufferDeg, quadSegs, dWithinDeg) + chunk).toTypedArray()
                    val updated = jdbcTemplate.update(sql, *args)
                    updatedSegments.addAndGet(updated)
                    processedSegments.addAndGet(chunk.size)
                }
                refreshCityCoverageSummaryView()
            } catch (ex: Exception) {
                lastRecalcError = ex.message
                log.warn("Incremental coverage recalc failed: {}", ex.message)
            } finally {
                recalculating.set(false)
            }
        }
    }

    fun getCityCoverageSummaries(userId: Long = 1L): List<CityCoverageDto> {
        if (true) {
            val userSql = """
                WITH per_street AS (
                    SELECT
                        c.id AS city_id,
                        c.name AS city_name,
                        c.country AS country,
                        s.id AS street_id,
                        COALESCE(SUM(seg.length_m), 0.0) AS street_total_m,
                        COALESCE(SUM(seg.length_m * COALESCE(cov.covered_ratio, 0.0)), 0.0) AS street_covered_m
                    FROM cities c
                    LEFT JOIN streets s ON s.city_id = c.id AND COALESCE(s.excluded, FALSE) = FALSE
                    LEFT JOIN street_segments seg ON seg.street_id = s.id
                    LEFT JOIN street_coverage cov ON cov.segment_id = seg.id AND cov.user_id = ?
                    GROUP BY c.id, c.name, c.country, s.id
                )
                SELECT
                    city_id,
                    city_name,
                    country,
                    COUNT(street_id) AS total_streets,
                    COUNT(street_id) FILTER (
                        WHERE street_total_m > 0.0 AND (street_covered_m / street_total_m) >= $COMPLETION_THRESHOLD
                    ) AS covered_streets,
                    COALESCE(SUM(street_total_m), 0.0) AS total_length_m,
                    COALESCE(SUM(street_covered_m), 0.0) AS covered_length_m
                FROM per_street
                GROUP BY city_id, city_name, country
                ORDER BY city_name ASC
            """.trimIndent()
            return jdbcTemplate.query(userSql, { rs, _ ->
                val total = rs.getDouble("total_length_m")
                val covered = rs.getDouble("covered_length_m").coerceAtMost(total)
                CityCoverageDto(
                    cityId = rs.getLong("city_id"),
                    cityName = rs.getString("city_name"),
                    country = rs.getString("country"),
                    totalStreets = rs.getInt("total_streets"),
                    coveredStreets = rs.getInt("covered_streets"),
                    totalLengthM = total,
                    coveredLengthM = covered,
                    coveredRatio = if (total > 0) covered / total else 0.0
                )
            }, userId)
        }
        val now = System.currentTimeMillis()
        val cached = cachedCitySummaries
        if (cached != null && now < cachedCitySummariesExpiresAtMs) {
            return cached
        }
        val sql = """
            SELECT city_id, city_name, country, total_streets, covered_streets, total_length_m, covered_length_m
            FROM city_coverage_summary
            ORDER BY city_name ASC
        """.trimIndent()

        return jdbcTemplate.query(sql) { rs, _ ->
            val total = rs.getDouble("total_length_m")
            val covered = rs.getDouble("covered_length_m").coerceAtMost(total)
            CityCoverageDto(
                cityId = rs.getLong("city_id"),
                cityName = rs.getString("city_name"),
                country = rs.getString("country"),
                totalStreets = rs.getInt("total_streets"),
                coveredStreets = rs.getInt("covered_streets"),
                totalLengthM = total,
                coveredLengthM = covered,
                coveredRatio = if (total > 0) covered / total else 0.0
            )
        }.also { result ->
            cachedCitySummaries = result
            cachedCitySummariesExpiresAtMs = System.currentTimeMillis() + 300_000L
        }
    }

    fun getCityActivityTracks(
        cityId: Long,
        tolerance: Double = 0.0001,
        userId: Long = 1L
    ): List<List<TrackPoint>> {
        val safeTolerance = tolerance.coerceIn(0.00001, 0.005)
        val cacheKey = "$cityId:$userId:$safeTolerance"
        val nowMs = System.currentTimeMillis()
        cityTracksCache[cacheKey]?.takeIf { it.expiresAtMs > nowMs }?.let { return it.value }
        val sql = """
            WITH city_box AS (
                SELECT COALESCE(
                    (SELECT boundary FROM cities WHERE id = ?),
                    (SELECT ST_SetSRID(ST_Extent(seg.geom), 4326)
                     FROM street_segments seg
                     JOIN streets s ON s.id = seg.street_id
                     WHERE s.city_id = ?)
                ) AS geom
            )
            SELECT act.id AS activity_id, ST_Y((dp).geom) AS lat, ST_X((dp).geom) AS lon
            FROM activities act
            CROSS JOIN city_box
            CROSS JOIN LATERAL ST_DumpPoints(ST_Simplify(act.geom, ?)) AS dp
            WHERE city_box.geom IS NOT NULL
              AND act.user_id = ?
              AND act.geom IS NOT NULL
              AND $FOOT_ACTIVITY_TYPES_SQL
              AND act.geom && city_box.geom
              AND ST_Intersects(act.geom, city_box.geom)
            ORDER BY act.started_at DESC NULLS LAST, act.id DESC, (dp).path
        """.trimIndent()

        val startedAtMs = System.currentTimeMillis()
        val grouped = LinkedHashMap<Long, MutableList<TrackPoint>>()
        var pointCount = 0
        jdbcTemplate.query(sql, { rs ->
            val actId = rs.getLong("activity_id")
            val point = TrackPoint(rs.getDouble("lat"), rs.getDouble("lon"))
            grouped.computeIfAbsent(actId) { mutableListOf() }.add(point)
            pointCount++
        }, cityId, cityId, safeTolerance, userId)

        val elapsedMs = System.currentTimeMillis() - startedAtMs
        log.info("Loaded city tracks (cityId={} activities={} points={} tolerance={} duration={}ms)", cityId, grouped.size, pointCount, safeTolerance, elapsedMs)
        return grouped.values.toList().also { result ->
            cityTracksCache[cacheKey] = CachedEntry(result, System.currentTimeMillis() + 60_000L)
        }
    }

    fun getAlmostFinishedStreets(userId: Long = 1L): List<CityStreetProgressDto> {
        val sql = """
            SELECT
                s.name,
                ROUND((SUM(seg.length_m * COALESCE(cov.covered_ratio, 0.0)) / NULLIF(SUM(seg.length_m), 0.0)) * 100)::int AS pct
            FROM streets s
            JOIN street_segments seg ON seg.street_id = s.id
            LEFT JOIN street_coverage cov ON cov.segment_id = seg.id AND cov.user_id = ?
            WHERE COALESCE(s.excluded, FALSE) = FALSE
            GROUP BY s.id, s.name
            HAVING SUM(seg.length_m) > 0
               AND (SUM(seg.length_m * COALESCE(cov.covered_ratio, 0.0)) / SUM(seg.length_m)) >= 0.80
               AND (SUM(seg.length_m * COALESCE(cov.covered_ratio, 0.0)) / SUM(seg.length_m)) < $COMPLETION_THRESHOLD
            ORDER BY pct DESC, s.name ASC
            LIMIT 100
        """.trimIndent()
        return jdbcTemplate.query(sql, { rs, _ ->
            CityStreetProgressDto(
                name = rs.getString("name") ?: "",
                coveredPercent = rs.getInt("pct")
            )
        }, userId)
    }

    fun getCityDetails(cityId: Long, userId: Long = 1L): CityDetailsDto {
        val cacheKey = "$cityId:$userId"
        val nowMs = System.currentTimeMillis()
        cityDetailsCache[cacheKey]?.takeIf { it.expiresAtMs > nowMs }?.let { return it.value }
        val hasBoundary = jdbcTemplate.queryForObject(
            "SELECT COUNT(*) FROM cities WHERE id = ? AND boundary IS NOT NULL",
            Long::class.java,
            cityId
        ) ?: 0L
        if (hasBoundary == 0L) {
            backfillCityBoundaryFromNominatim(cityId)
        }

        val boundarySql = """
            WITH city_poly AS (
                SELECT COALESCE(
                    (SELECT ST_GeometryN(boundary, 1) FROM cities WHERE id = ? AND boundary IS NOT NULL),
                    (SELECT ST_GeometryN(ST_CollectionExtract(ST_ConcaveHull(ST_Collect(seg.geom), 0.15, false), 3), 1)
                     FROM street_segments seg
                     JOIN streets s ON s.id = seg.street_id
                     WHERE s.city_id = ?)
                ) AS geom
            )
            SELECT ST_Y((dp).geom) AS lat, ST_X((dp).geom) AS lon
            FROM city_poly, LATERAL ST_DumpPoints(ST_ExteriorRing(city_poly.geom)) AS dp
            WHERE city_poly.geom IS NOT NULL
        """.trimIndent()

        val boundary = jdbcTemplate.query(boundarySql, { rs, _ ->
            TrackPoint(rs.getDouble("lat"), rs.getDouble("lon"))
        }, cityId, cityId)

        val streetsSql = """
            SELECT
                s.name,
                CASE WHEN SUM(seg.length_m) > 0
                    THEN LEAST(1.0, SUM(seg.length_m * COALESCE(cov.covered_ratio, 0.0)) / SUM(seg.length_m))
                    ELSE 0.0
                END AS ratio,
                CASE WHEN SUM(seg.length_m) > 0
                    THEN LEAST(100, ROUND((SUM(seg.length_m * COALESCE(cov.covered_ratio, 0.0)) / SUM(seg.length_m)) * 100)::int)
                    ELSE 0
                END AS pct,
                COALESCE(SUM(seg.length_m * COALESCE(cov.covered_ratio, 0.0)), 0.0) / 1000.0 AS covered_km,
                COALESCE(SUM(seg.length_m), 0.0) / 1000.0 AS total_km
            FROM streets s
            JOIN street_segments seg ON seg.street_id = s.id
            LEFT JOIN street_coverage cov ON cov.segment_id = seg.id AND cov.user_id = ?
            WHERE s.city_id = ? AND COALESCE(s.excluded, FALSE) = FALSE
            GROUP BY s.id, s.name
            ORDER BY ratio DESC, s.name ASC
        """.trimIndent()

        val completed = mutableListOf<String>()
        val completedInfo = mutableListOf<CityStreetProgressDto>()
        val inProgress = mutableListOf<CityStreetProgressDto>()
        val unwalked = mutableListOf<String>()
        jdbcTemplate.query(streetsSql, { rs ->
            val name = rs.getString("name") ?: ""
            val ratio = rs.getDouble("ratio")
            val pct = rs.getInt("pct")
            if (name.isNotBlank()) {
                when {
                    ratio >= COMPLETION_THRESHOLD -> {
                        completed.add(name)
                        completedInfo.add(
                            CityStreetProgressDto(
                                name = name,
                                coveredPercent = 100,
                                coveredKm = rs.getDouble("covered_km"),
                                totalKm = rs.getDouble("total_km")
                            )
                        )
                    }
                    ratio > 0.0 -> inProgress.add(
                        CityStreetProgressDto(
                            name = name,
                            coveredPercent = pct,
                            coveredKm = rs.getDouble("covered_km"),
                            totalKm = rs.getDouble("total_km")
                        )
                    )
                    else -> unwalked.add(name)
                }
            }
        }, userId, cityId)

        val activitiesSql = """
            WITH city_box AS (
                SELECT COALESCE(
                    (SELECT boundary FROM cities WHERE id = ?),
                    (SELECT ST_SetSRID(ST_Extent(seg.geom), 4326)
                     FROM street_segments seg
                     JOIN streets s ON s.id = seg.street_id
                     WHERE s.city_id = ?)
                ) AS geom
            )
            SELECT act.id, act.name, act.started_at, act.distance_m
            FROM activities act, city_box
            WHERE city_box.geom IS NOT NULL
              AND act.user_id = ?
              AND act.geom IS NOT NULL
              AND $FOOT_ACTIVITY_TYPES_SQL
              AND act.geom && city_box.geom
              AND ST_Intersects(act.geom, city_box.geom)
            ORDER BY act.started_at DESC NULLS LAST, act.id DESC
        """.trimIndent()

        val activities = jdbcTemplate.query(activitiesSql, { rs, _ ->
            val distM = (rs.getObject("distance_m") as? Number)?.toDouble()
            CityActivitySummaryDto(
                id = rs.getLong("id"),
                name = rs.getString("name"),
                startedAt = rs.getTimestamp("started_at")?.toInstant()?.toString(),
                distanceKm = distM?.let { it / 1000.0 }
            )
        }, cityId, cityId, userId)

        return CityDetailsDto(boundary, completed, inProgress, activities, unwalked, completedInfo).also { result ->
            cityDetailsCache[cacheKey] = CachedEntry(result, System.currentTimeMillis() + 10_000L)
        }
    }

    fun getCityTimeline(cityId: Long): List<CityTimelinePointDto> {
        val sql = """
            WITH city_box AS (
                SELECT COALESCE(
                    (SELECT boundary FROM cities WHERE id = ?),
                    (SELECT ST_SetSRID(ST_Extent(seg.geom), 4326)
                     FROM street_segments seg
                     JOIN streets s ON s.id = seg.street_id
                     WHERE s.city_id = ?)
                ) AS geom
            )
            SELECT
                TO_CHAR(DATE(act.started_at), 'YYYY-MM-DD') AS day,
                COUNT(*)::int AS act_count,
                COALESCE(SUM(COALESCE(act.distance_m, 0.0)), 0.0) / 1000.0 AS dist_km
            FROM activities act, city_box
            WHERE city_box.geom IS NOT NULL
              AND act.geom && city_box.geom
              AND act.started_at IS NOT NULL
            GROUP BY DATE(act.started_at)
            ORDER BY DATE(act.started_at) ASC
        """.trimIndent()

        var cumActivities = 0
        var cumDistance = 0.0
        return jdbcTemplate.query(sql, { rs, _ ->
            val count = rs.getInt("act_count")
            val dist = rs.getDouble("dist_km")
            cumActivities += count
            cumDistance += dist
            CityTimelinePointDto(
                date = rs.getString("day"),
                activitiesCount = count,
                cumulativeActivities = cumActivities,
                distanceKm = Math.round(dist * 100.0) / 100.0,
                cumulativeDistanceKm = Math.round(cumDistance * 100.0) / 100.0
            )
        }, cityId, cityId)
    }

    fun getCityYearlyStats(cityId: Long, year: Int? = null): List<CityYearlyStatsDto> {
        val yearFilter = if (year != null) "AND EXTRACT(YEAR FROM act.started_at)::int = ?" else ""
        val sql = """
            WITH city_box AS (
                SELECT COALESCE(
                    (SELECT boundary FROM cities WHERE id = ?),
                    (SELECT ST_SetSRID(ST_Extent(seg.geom), 4326)
                     FROM street_segments seg
                     JOIN streets s ON s.id = seg.street_id
                     WHERE s.city_id = ?)
                ) AS geom
            )
            SELECT
                EXTRACT(YEAR FROM act.started_at)::int AS yr,
                COUNT(*)::int AS act_count,
                COALESCE(SUM(COALESCE(act.distance_m, 0.0)), 0.0) / 1000.0 AS dist_km
            FROM activities act, city_box
            WHERE city_box.geom IS NOT NULL
              AND act.geom && city_box.geom
              AND act.started_at IS NOT NULL
              $yearFilter
            GROUP BY EXTRACT(YEAR FROM act.started_at)::int
            ORDER BY yr ASC
        """.trimIndent()

        val args = if (year != null) arrayOf<Any>(cityId, cityId, year) else arrayOf<Any>(cityId, cityId)
        return jdbcTemplate.query(sql, { rs, _ ->
            CityYearlyStatsDto(
                year = rs.getInt("yr"),
                activitiesCount = rs.getInt("act_count"),
                distanceKm = Math.round(rs.getDouble("dist_km") * 100.0) / 100.0
            )
        }, *args)
    }

    private fun backfillCityBoundaryFromNominatim(cityId: Long) {
        runCatching {
            val row = jdbcTemplate.query(
                "SELECT name, country FROM cities WHERE id = ?",
                { rs, _ -> rs.getString("name") to rs.getString("country") },
                cityId
            ).firstOrNull() ?: return
            val (cityName, country) = row
            val q = java.net.URLEncoder.encode(
                if (!country.isNullOrBlank()) "$cityName, $country" else cityName,
                java.nio.charset.StandardCharsets.UTF_8
            )
            val url = "https://nominatim.openstreetmap.org/search?q=$q&polygon_geojson=1&format=json&limit=1"
            val client = java.net.http.HttpClient.newBuilder()
                .connectTimeout(java.time.Duration.ofSeconds(10))
                .build()
            val req = java.net.http.HttpRequest.newBuilder()
                .uri(java.net.URI.create(url))
                .timeout(java.time.Duration.ofSeconds(15))
                .header("User-Agent", "StreetsTracker/0.1 (local-first)")
                .GET()
                .build()
            val resp = client.send(req, java.net.http.HttpResponse.BodyHandlers.ofString())
            if (resp.statusCode() !in 200..299) return
            val arr = objectMapper.readTree(resp.body())
            if (!arr.isArray || arr.isEmpty) return
            val geojson = arr[0].get("geojson") ?: return
            val type = geojson.path("type").asText()
            if (type != "Polygon" && type != "MultiPolygon") return
            jdbcTemplate.update(
                "UPDATE cities SET boundary = ST_Multi(ST_SetSRID(ST_GeomFromGeoJSON(?), 4326)) WHERE id = ?",
                geojson.toString(),
                cityId
            )
        }.onFailure { ex ->
            log.warn("Could not backfill boundary for cityId={}: {}", cityId, ex.message)
        }
    }

    fun geocodeAddress(query: String): GeocodeResultDto? {
        val encoded = URLEncoder.encode(query, StandardCharsets.UTF_8)
        val body = RestClient.create("https://nominatim.openstreetmap.org")
            .get()
            .uri("/search?q=$encoded&format=json&limit=1")
            .header("User-Agent", "StreetsTracker/0.1 (local-first)")
            .retrieve()
            .body(String::class.java)
            ?: return null

        val arr = objectMapper.readTree(body)
        if (!arr.isArray || arr.isEmpty) return null
        val first = arr[0]
        return GeocodeResultDto(
            lat = first.path("lat").asDouble(),
            lon = first.path("lon").asDouble(),
            displayName = first.path("display_name").asText(query)
        )
    }

    fun getStreetGeometry(streetId: Long, userId: Long = 1L): StreetGeometryDto {
        val segments = jdbcTemplate.query(
            """
            SELECT seg.id AS segment_id,
                   ST_Y((dp).geom) AS lat,
                   ST_X((dp).geom) AS lon
            FROM street_segments seg,
                 LATERAL ST_DumpPoints(seg.geom) AS dp
            WHERE seg.street_id = ?
            ORDER BY seg.id, (dp).path
            """.trimIndent(),
            { rs, _ ->
                Triple(
                    rs.getLong("segment_id"),
                    rs.getDouble("lat"),
                    rs.getDouble("lon")
                )
            },
            streetId
        ).groupBy { it.first }
            .values
            .map { pts -> pts.map { TrackPoint(it.second, it.third) } }
            .filter { it.isNotEmpty() }

        val coveredSegments = jdbcTemplate.query(
            """
            SELECT cov.segment_id,
                   (ST_Dump(cov.covered_geom)).path[1] AS part_idx,
                   ST_Y((ST_DumpPoints((ST_Dump(cov.covered_geom)).geom)).geom) AS lat,
                   ST_X((ST_DumpPoints((ST_Dump(cov.covered_geom)).geom)).geom) AS lon
            FROM street_coverage cov
            JOIN street_segments seg ON seg.id = cov.segment_id
            WHERE seg.street_id = ? AND cov.user_id = ? AND cov.covered_geom IS NOT NULL
            """.trimIndent(),
            { rs, _ ->
                Triple(
                    "${rs.getLong("segment_id")}_${rs.getInt("part_idx")}",
                    rs.getDouble("lat"),
                    rs.getDouble("lon")
                )
            },
            streetId,
            userId
        ).groupBy { it.first }
            .values
            .map { pts -> pts.map { TrackPoint(it.second, it.third) } }
            .filter { it.isNotEmpty() }

        return StreetGeometryDto(segments = segments, coveredSegments = coveredSegments)
    }

    fun setStreetExcluded(cityId: Long, streetName: String, excluded: Boolean, reason: String? = null): Int {
        val updated = jdbcTemplate.update(
            """
            UPDATE streets
            SET excluded = ?, excluded_reason = ?
            WHERE city_id = ? AND LOWER(name) = LOWER(?)
            """.trimIndent(),
            excluded,
            reason?.trim()?.ifEmpty { null },
            cityId,
            streetName.trim()
        )
        cityDetailsCache.clear()
        cityTracksCache.clear()
        return updated
    }

    fun getCityIncompleteSegments(cityId: Long, userId: Long = 1L): CityIncompleteSegmentsDto {
        val sql = """
            SELECT
                COALESCE(sc.covered_ratio, 0.0) AS ratio,
                ST_AsGeoJSON(ST_SimplifyPreserveTopology(seg.geom, 0.0001)) AS geojson
            FROM street_segments seg
            JOIN streets s ON s.id = seg.street_id
            LEFT JOIN street_coverage sc ON sc.segment_id = seg.id AND sc.user_id = ?
            WHERE s.city_id = ?
              AND COALESCE(s.excluded, FALSE) = FALSE
              AND COALESCE(sc.covered_ratio, 0.0) < $COMPLETION_THRESHOLD
            LIMIT 8000
        """.trimIndent()

        val inProgress = mutableListOf<List<TrackPoint>>()
        val unwalked = mutableListOf<List<TrackPoint>>()

        jdbcTemplate.query(
            sql,
            { rs ->
                val ratio = rs.getDouble("ratio")
                val geojson = rs.getString("geojson")
                val pts = parseGeoJsonLine(geojson)
                if (pts.size >= 2) {
                    if (ratio > 0.0) inProgress.add(pts) else unwalked.add(pts)
                }
            },
            userId,
            cityId
        )

        return CityIncompleteSegmentsDto(inProgress = inProgress, unwalked = unwalked)
    }

    fun getCityStreetGeometry(cityId: Long, streetName: String, userId: Long = 1L): StreetGeometryDto {
        val sql = """
            SELECT
                COALESCE(sc.covered_ratio, 0.0) AS ratio,
                ST_AsGeoJSON(seg.geom) AS geojson
            FROM street_segments seg
            JOIN streets s ON s.id = seg.street_id
            LEFT JOIN street_coverage sc ON sc.segment_id = seg.id AND sc.user_id = ?
            WHERE s.city_id = ?
              AND LOWER(s.name) = LOWER(?)
        """.trimIndent()

        val allSegments = mutableListOf<List<TrackPoint>>()
        val coveredSegments = mutableListOf<List<TrackPoint>>()
        jdbcTemplate.query(
            sql,
            { rs ->
                val ratio = rs.getDouble("ratio")
                val pts = parseGeoJsonLine(rs.getString("geojson"))
                if (pts.size >= 2) {
                    allSegments.add(pts)
                    if (ratio >= COMPLETION_THRESHOLD) coveredSegments.add(pts)
                }
            },
            userId,
            cityId,
            streetName
        )
        return StreetGeometryDto(segments = allSegments, coveredSegments = coveredSegments)
    }

    fun getFavoriteCityIds(userId: Long): List<Long> =
        jdbcTemplate.queryForList(
            "SELECT city_id FROM user_favorite_cities WHERE user_id = ? ORDER BY created_at ASC",
            Long::class.java,
            userId
        )

    fun addFavoriteCity(userId: Long, cityId: Long) {
        jdbcTemplate.update(
            "INSERT INTO user_favorite_cities (user_id, city_id) VALUES (?, ?) ON CONFLICT (user_id, city_id) DO NOTHING",
            userId,
            cityId
        )
    }

    fun removeFavoriteCity(userId: Long, cityId: Long) {
        jdbcTemplate.update(
            "DELETE FROM user_favorite_cities WHERE user_id = ? AND city_id = ?",
            userId,
            cityId
        )
    }

    private fun parseGeoJsonLine(geojson: String?): List<TrackPoint> {
        if (geojson.isNullOrBlank()) return emptyList()
        return runCatching {
            val node = objectMapper.readTree(geojson)
            val coords = node.get("coordinates") ?: return emptyList()
            coords.mapNotNull { c ->
                if (c.isArray && c.size() >= 2) {
                    TrackPoint(c[1].asDouble(), c[0].asDouble())
                } else null
            }
        }.getOrDefault(emptyList())
    }
}

internal fun nextAdaptiveChunkSize(currentSize: Int): Int = when {
    currentSize > 10 -> 10
    currentSize > 1 -> 1
    else -> 0
}
