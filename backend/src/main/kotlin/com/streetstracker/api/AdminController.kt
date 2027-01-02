package com.streetstracker.api

import com.streetstracker.admin.RuntimeConfigDto
import com.streetstracker.admin.AppAlertDto
import com.streetstracker.admin.AppAlertService
import com.streetstracker.admin.ImportPipelineService
import com.streetstracker.admin.ImportPipelineStatusDto
import com.streetstracker.admin.RuntimeConfigService
import com.streetstracker.coverage.RecalculateStatusDto
import com.streetstracker.coverage.StreetCoverageService
import com.streetstracker.gpx.ActivityService
import com.streetstracker.gpx.BatchUploadStatusDto
import com.streetstracker.gpx.BatchUploadWatcherService
import com.streetstracker.gpx.IgnoredImportEntryDto
import com.streetstracker.osm.CityAutoDiscoveryService
import com.streetstracker.osm.CityDiscoveryStatusDto
import com.streetstracker.osm.CitySegmentImportService
import com.streetstracker.osm.GeofabrikPbfService
import com.streetstracker.osm.JobStatusDto
import com.streetstracker.osm.MirrorHealthDto
import com.streetstracker.osm.OsmImportService
import com.streetstracker.osm.PbfCountryStatusDto
import org.springframework.http.ResponseEntity
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.web.bind.annotation.DeleteMapping
import org.springframework.web.bind.annotation.GetMapping
import org.springframework.web.bind.annotation.PathVariable
import org.springframework.web.bind.annotation.PostMapping
import org.springframework.web.bind.annotation.PutMapping
import org.springframework.web.bind.annotation.RequestBody
import org.springframework.web.bind.annotation.RequestMapping
import org.springframework.web.bind.annotation.RequestParam
import org.springframework.web.bind.annotation.RestController

data class AdminTasksDto(
    val recalculation: RecalculateStatusDto,
    val recalculationPaused: Boolean,
    val currentCity: String?,
    val currentSegmentId: Long?,
    val cityDiscovery: CityDiscoveryStatusDto,
    val segmentImport: JobStatusDto,
    val batchImport: BatchUploadStatusDto,
    val overpassMirrors: List<MirrorHealthDto> = emptyList(),
    val pbfCountries: List<PbfCountryStatusDto> = emptyList()
)

data class ResolveDuplicateRequest(
    val keepId: Long,
    val deleteId: Long
)

@RestController
@RequestMapping("/api/v1/admin")
class AdminController(
    private val runtimeConfigService: RuntimeConfigService,
    private val streetCoverageService: StreetCoverageService,
    private val cityAutoDiscoveryService: CityAutoDiscoveryService,
    private val citySegmentImportService: CitySegmentImportService,
    private val batchUploadWatcherService: BatchUploadWatcherService,
    private val activityService: ActivityService,
    private val jdbcTemplate: JdbcTemplate,
    private val osmImportService: OsmImportService,
    private val geofabrikPbfService: GeofabrikPbfService,
    private val appAlertService: AppAlertService,
    private val importPipelineService: ImportPipelineService,
    private val authService: com.streetstracker.auth.AuthService? = null
) {
    private val sharedObjectMapper = com.fasterxml.jackson.databind.ObjectMapper()

    private fun readTailLines(
        path: java.nio.file.Path,
        maxLines: Int,
        predicate: ((String) -> Boolean)? = null
    ): List<String> {
        val ring = ArrayDeque<String>(maxLines)
        java.nio.file.Files.newBufferedReader(path).useLines { seq ->
            for (line in seq) {
                if (predicate != null && !predicate(line)) continue
                if (ring.size == maxLines) ring.removeFirst()
                ring.addLast(line)
            }
        }
        return ring.toList()
    }

    @GetMapping("/alerts")
    fun getAlerts(@RequestParam(defaultValue = "50") limit: Int): List<AppAlertDto> =
        appAlertService.listRecent(limit)

    @GetMapping("/pipeline/status")
    fun getPipelineStatus(): ImportPipelineStatusDto =
        importPipelineService.getStatus()

    @GetMapping("/config")
    fun getConfig(): RuntimeConfigDto = runtimeConfigService.getConfig()

    @PutMapping("/config")
    fun updateConfig(@RequestBody config: RuntimeConfigDto): RuntimeConfigDto =
        runtimeConfigService.updateConfig(config)

    @GetMapping("/tasks")
    fun getTasks(): AdminTasksDto = AdminTasksDto(
        recalculation = streetCoverageService.getRecalculateStatus(),
        recalculationPaused = streetCoverageService.isRecalculatePaused(),
        currentCity = streetCoverageService.getCurrentRecalcCity(),
        currentSegmentId = streetCoverageService.getCurrentRecalcSegmentId(),
        cityDiscovery = cityAutoDiscoveryService.getStatus(),
        segmentImport = citySegmentImportService.getStatus(),
        batchImport = batchUploadWatcherService.getStatus(),
        overpassMirrors = osmImportService.getMirrorHealth(),
        pbfCountries = geofabrikPbfService.listCountries()
    )

    @GetMapping("/pbf")
    fun listPbfCountries(): List<PbfCountryStatusDto> = geofabrikPbfService.listCountries()

    @PostMapping("/pbf/check-updates")
    fun checkPbfUpdates(): List<PbfCountryStatusDto> = geofabrikPbfService.checkForUpdates()

    @GetMapping("/pbf/valhalla-rebuilt-dates")
    fun getValhallaRebuiltDates(): Map<String, String> {
        val datesFile = java.nio.file.Paths.get("./data/pbf/valhalla_rebuilt_dates.json")
        if (!java.nio.file.Files.isRegularFile(datesFile)) return emptyMap()
        return runCatching {
            val content = java.nio.file.Files.readString(datesFile)
            val node = sharedObjectMapper.readTree(content)
            buildMap {
                node.properties().forEach { (k, v) ->
                    if (v.isTextual) put(k, v.asText())
                }
            }
        }.getOrDefault(emptyMap())
    }

    @PostMapping("/pbf/valhalla-rebuild")
    fun requestValhallaRebuild(@RequestParam country: String): ResponseEntity<Map<String, Any>> {
        val entry = geofabrikPbfService.listCountries()
            .firstOrNull { it.country.equals(country.trim(), ignoreCase = true) }
            ?: return ResponseEntity.badRequest().body(mapOf("error" to "Unknown country: $country"))
        val url = entry.geofabrikUrl
            ?: return ResponseEntity.badRequest().body(mapOf("error" to "No Geofabrik URL configured for $country"))
        val nowIso = java.time.Instant.now().toString()
        val payload = sharedObjectMapper.writeValueAsString(
            mapOf("country" to entry.country, "url" to url, "requestedAt" to nowIso)
        )
        val pbfDir = run {
            val primary = java.nio.file.Paths.get("./data/pbf")
            val canWritePrimary = runCatching {
                java.nio.file.Files.createDirectories(primary)
                java.nio.file.Files.isWritable(primary)
            }.getOrDefault(false)
            if (canWritePrimary) primary else java.nio.file.Paths.get(System.getProperty("java.io.tmpdir"), "streets_tracker", "pbf")
        }
        val queueFile = pbfDir.resolve("valhalla_rebuild_queue.jsonl")
        runCatching {
            java.nio.file.Files.createDirectories(pbfDir)
            java.nio.file.Files.writeString(
                queueFile,
                "$payload\n",
                java.nio.file.StandardOpenOption.CREATE,
                java.nio.file.StandardOpenOption.APPEND
            )
        }.onFailure { ex ->
            return ResponseEntity.internalServerError()
                .body(mapOf("error" to "Failed to write rebuild request: ${ex.javaClass.simpleName}: ${ex.message}"))
        }
        return ResponseEntity.ok(
            mapOf(
                "status" to "queued",
                "country" to entry.country,
                "url" to url,
                "requestedAt" to nowIso,
                "command" to "./scripts/add_valhalla_country.sh $url",
                "requestFile" to queueFile.toAbsolutePath().normalize().toString()
            )
        )
    }

    @GetMapping("/pbf/valhalla-status")
    fun getValhallaRebuildStatus(): Map<String, Any?> {
        val statusFile = java.nio.file.Paths.get("./data/pbf/valhalla_rebuild_status.json")
        if (!java.nio.file.Files.exists(statusFile)) {
            return mapOf("state" to "IDLE", "queuedCount" to 0)
        }
        return runCatching {
            @Suppress("UNCHECKED_CAST")
            sharedObjectMapper.readValue(java.nio.file.Files.readString(statusFile), Map::class.java) as Map<String, Any?>
        }.getOrDefault(mapOf("state" to "IDLE", "queuedCount" to 0))
    }

    @GetMapping("/pbf/valhalla-logs")
    fun getValhallaBuildLogs(): Map<String, String> {
        val logFile = java.nio.file.Paths.get("./data/pbf/valhalla_build.log")
        if (!java.nio.file.Files.exists(logFile)) {
            return mapOf("logs" to "")
        }
        val lines = runCatching {
            readTailLines(logFile, 60)
        }.getOrDefault(emptyList())
        return mapOf("logs" to lines.joinToString("\n"))
    }

    private val valhallaQueueLock = Any()

    private fun writeFileAtomically(target: java.nio.file.Path, content: String) {
        val tmp = target.resolveSibling("${target.fileName}.${System.nanoTime()}.tmp")
        java.nio.file.Files.writeString(tmp, content)
        runCatching {
            java.nio.file.Files.move(
                tmp,
                target,
                java.nio.file.StandardCopyOption.REPLACE_EXISTING,
                java.nio.file.StandardCopyOption.ATOMIC_MOVE
            )
        }.onFailure {
            java.nio.file.Files.move(tmp, target, java.nio.file.StandardCopyOption.REPLACE_EXISTING)
        }
    }

    @PostMapping("/pbf/valhalla-stop")
    fun stopValhallaRebuild(): Map<String, Any> {
        val pbfDir = java.nio.file.Paths.get("./data/pbf")
        java.nio.file.Files.createDirectories(pbfDir)
        val nowIso = java.time.Instant.now().toString()
        java.nio.file.Files.writeString(pbfDir.resolve("valhalla_stop_request"), nowIso)
        writeFileAtomically(
            pbfDir.resolve("valhalla_rebuild_status.json"),
            sharedObjectMapper.writeValueAsString(
                mapOf(
                    "state" to "IDLE",
                    "queuedCount" to 0,
                    "updatedAt" to nowIso,
                    "message" to "Stop requested from UI"
                )
            )
        )
        return mapOf("status" to "stop_requested")
    }

    @GetMapping("/pbf/valhalla-queue")
    fun getValhallaQueue(): List<Map<String, Any?>> {
        val queueFile = java.nio.file.Paths.get("./data/pbf/valhalla_rebuild_queue.jsonl")
        if (!java.nio.file.Files.exists(queueFile)) return emptyList()
        return runCatching {
            java.nio.file.Files.readAllLines(queueFile)
                .filter { it.isNotBlank() }
                .mapIndexed { idx, line ->
                    @Suppress("UNCHECKED_CAST")
                    val entry = sharedObjectMapper.readValue(line, Map::class.java) as Map<String, Any?>
                    entry + ("index" to idx)
                }
        }.getOrDefault(emptyList())
    }

    @org.springframework.web.bind.annotation.DeleteMapping("/pbf/valhalla-queue")
    fun removeFromValhallaQueue(@RequestParam country: String): Map<String, Any> = synchronized(valhallaQueueLock) {
        val queueFile = java.nio.file.Paths.get("./data/pbf/valhalla_rebuild_queue.jsonl")
        if (!java.nio.file.Files.exists(queueFile)) return mapOf("removed" to 0)
        val lines = java.nio.file.Files.readAllLines(queueFile).filter { it.isNotBlank() }
        val kept = lines.filterNot { line ->
            runCatching {
                val node = sharedObjectMapper.readTree(line)
                node.path("country").asText("").equals(country.trim(), ignoreCase = true)
            }.getOrDefault(false)
        }
        val removed = lines.size - kept.size
        writeFileAtomically(
            queueFile,
            if (kept.isEmpty()) "" else kept.joinToString("\n", postfix = "\n")
        )
        return mapOf("removed" to removed, "remaining" to kept.size)
    }

    @PostMapping("/pbf/download")
    fun downloadPbf(@RequestParam country: String): PbfCountryStatusDto =
        geofabrikPbfService.startDownload(country)

    @PostMapping("/pbf/pause")
    fun pausePbf(@RequestParam country: String): PbfCountryStatusDto =
        geofabrikPbfService.pauseDownload(country)

    @PostMapping("/pbf/resume")
    fun resumePbf(@RequestParam country: String): PbfCountryStatusDto =
        geofabrikPbfService.resumeDownload(country)

    @PostMapping("/pbf/import")
    fun importPbf(@RequestParam country: String): PbfCountryStatusDto =
        geofabrikPbfService.startImport(country)

    @DeleteMapping("/pbf")
    fun deletePbf(@RequestParam country: String): PbfCountryStatusDto =
        geofabrikPbfService.deletePbf(country)

    @GetMapping("/import-log")
    fun getImportLog(): List<IgnoredImportEntryDto> =
        activityService.getIgnoredImportLog()

    @DeleteMapping("/import-log")
    fun clearImportLog() = activityService.clearIgnoredImportLog()

    @PostMapping("/jobs/segments/start")
    fun startSegmentImport(
        @RequestParam(defaultValue = "incremental") mode: String,
        @RequestParam(required = false) cityId: Long?
    ): JobStatusDto = citySegmentImportService.start(mode, cityId)

    @PostMapping("/jobs/segments/pause")
    fun pauseSegmentImport(): JobStatusDto = citySegmentImportService.pause()

    @PostMapping("/jobs/segments/resume")
    fun resumeSegmentImport(): JobStatusDto = citySegmentImportService.resume()

    @PostMapping("/jobs/segments/stop")
    fun stopSegmentImport(): JobStatusDto = citySegmentImportService.stop()

    @PostMapping("/jobs/segments/restart")
    fun restartSegmentImport(@RequestParam(defaultValue = "incremental") mode: String): JobStatusDto =
        citySegmentImportService.restart(mode)

    @PostMapping("/jobs/discovery/start")
    fun startDiscovery(): CityDiscoveryStatusDto {
        Thread.startVirtualThread { cityAutoDiscoveryService.discoverAndImportMissingCities() }
        return cityAutoDiscoveryService.getStatus()
    }

    @PostMapping("/jobs/discovery/pause")
    fun pauseDiscovery(): CityDiscoveryStatusDto = cityAutoDiscoveryService.pause()

    @PostMapping("/jobs/discovery/resume")
    fun resumeDiscovery(): CityDiscoveryStatusDto = cityAutoDiscoveryService.resume()

    @PostMapping("/jobs/discovery/stop")
    fun stopDiscovery(): CityDiscoveryStatusDto = cityAutoDiscoveryService.stop()

    @GetMapping("/jobs/discovery/errors")
    fun getDiscoveryErrors(): List<com.streetstracker.osm.DiscoveryCellErrorDto> =
        cityAutoDiscoveryService.getFailedCells()

    @PostMapping("/jobs/discovery/retry")
    fun retryDiscoveryErrors(): Map<String, Any> {
        val resetCount = cityAutoDiscoveryService.retryFailedCells()
        Thread.startVirtualThread { cityAutoDiscoveryService.discoverAndImportMissingCities() }
        return mapOf("resetCount" to resetCount, "status" to cityAutoDiscoveryService.getStatus())
    }

    @PostMapping("/cities/merge-duplicates")
    fun mergeDuplicateCities(): Map<String, Int> {
        val dupGroups = jdbcTemplate.query(
            """
            SELECT LOWER(name) AS lname, LOWER(COALESCE(country, '')) AS lcountry, MIN(id) AS keep_id, ARRAY_AGG(id ORDER BY id) AS all_ids
            FROM cities
            GROUP BY LOWER(name), LOWER(COALESCE(country, ''))
            HAVING COUNT(*) > 1
            """.trimIndent()
        ) { rs, _ ->
            val keepId = rs.getLong("keep_id")
            val allIds = (rs.getArray("all_ids").array as Array<*>).map { (it as Number).toLong() }
            keepId to allIds.filter { it != keepId }
        }

        var merged = 0
        for ((keepId, dupIds) in dupGroups) {
            for (dupId in dupIds) {
                jdbcTemplate.update("UPDATE streets SET city_id = ? WHERE city_id = ?", keepId, dupId)
                jdbcTemplate.update(
                    """
                    DELETE FROM routing_connectors rc
                    WHERE rc.city_id = ?
                      AND rc.osm_way_id IS NOT NULL
                      AND EXISTS (
                          SELECT 1 FROM routing_connectors existing
                          WHERE existing.city_id = ? AND existing.osm_way_id = rc.osm_way_id
                      )
                    """.trimIndent(),
                    dupId,
                    keepId
                )
                jdbcTemplate.update("UPDATE routing_connectors SET city_id = ? WHERE city_id = ?", keepId, dupId)
                jdbcTemplate.update(
                    "UPDATE cities SET boundary = COALESCE(boundary, (SELECT boundary FROM cities WHERE id = ?)) WHERE id = ?",
                    dupId,
                    keepId
                )
                jdbcTemplate.update("DELETE FROM cities WHERE id = ?", dupId)
                merged++
            }
        }
        return mapOf("merged" to merged)
    }

    @PostMapping("/cities/{cityId}/import-connectors")
    fun importCityConnectors(@PathVariable cityId: Long): ResponseEntity<Map<String, Any>> {
        val city = jdbcTemplate.query(
            "SELECT id, name, country FROM cities WHERE id = ?",
            { rs, _ -> Triple(rs.getLong("id"), rs.getString("name"), rs.getString("country")) },
            cityId
        ).firstOrNull() ?: return ResponseEntity.notFound().build()

        val (_, name, country) = city
        val imported = osmImportService.importCityConnectors(cityId, name, country)
        val total = jdbcTemplate.queryForObject(
            "SELECT COUNT(*) FROM routing_connectors WHERE city_id = ?",
            Int::class.java,
            cityId
        ) ?: imported
        return ResponseEntity.ok(
            mapOf(
                "cityId" to cityId,
                "cityName" to name,
                "connectorsImported" to imported,
                "totalConnectors" to total
            )
        )
    }

    @GetMapping("/segments/summary")
    fun segmentsSummary(request: jakarta.servlet.http.HttpServletRequest): List<Map<String, Any>> {
        val userId = com.streetstracker.auth.AuthRequestHelper.extractToken(request)
            ?.let { authService?.findUserByToken(it)?.id }
            ?: 1L
        return jdbcTemplate.query(
            """
            SELECT
                c.id AS city_id,
                c.name AS city_name,
                COALESCE(c.country, '') AS country,
                COUNT(DISTINCT s.id) AS street_count,
                COUNT(seg.id) AS segment_count,
                COUNT(cov.segment_id) FILTER (WHERE cov.covered_ratio > 0) AS covered_segment_count,
                COALESCE(rc.connector_count, 0) AS connector_count
            FROM cities c
            LEFT JOIN streets s ON s.city_id = c.id
            LEFT JOIN street_segments seg ON seg.street_id = s.id
            LEFT JOIN street_coverage cov ON cov.segment_id = seg.id AND cov.user_id = ?
            LEFT JOIN (
                SELECT city_id, COUNT(*) AS connector_count
                FROM routing_connectors
                GROUP BY city_id
            ) rc ON rc.city_id = c.id
            GROUP BY c.id, c.name, c.country, rc.connector_count
            ORDER BY segment_count DESC, c.name ASC
            """.trimIndent(),
            { rs, _ ->
                mapOf(
                    "cityId" to rs.getLong("city_id"),
                    "cityName" to (rs.getString("city_name") ?: ""),
                    "country" to (rs.getString("country") ?: ""),
                    "streetCount" to rs.getLong("street_count"),
                    "segmentCount" to rs.getLong("segment_count"),
                    "coveredSegmentCount" to rs.getLong("covered_segment_count"),
                    "connectorCount" to rs.getLong("connector_count")
                )
            },
            userId
        )
    }

    @PostMapping("/tasks/recalculate/pause")
    fun pauseRecalculate(): RecalculateStatusDto =
        streetCoverageService.pauseRecalculate()

    @PostMapping("/tasks/recalculate/resume")
    fun resumeRecalculate(): RecalculateStatusDto =
        streetCoverageService.resumeRecalculate()

    @PostMapping("/tasks/recalculate/stop")
    fun stopRecalculate(): RecalculateStatusDto =
        streetCoverageService.stopRecalculate()

    @GetMapping("/logs")
    fun tailLogs(
        @RequestParam(defaultValue = "200") lines: Int,
        @RequestParam(required = false) level: String?
    ): Map<String, Any> {
        val safeLines = lines.coerceIn(10, 1000)
        val logPath = java.nio.file.Path.of("./data/logs/streets-tracker.log")
        if (!java.nio.file.Files.isRegularFile(logPath)) {
            return mapOf("path" to logPath.toString(), "lines" to emptyList<String>())
        }
        val levelFilter = level?.trim()?.uppercase()?.takeIf { it.isNotEmpty() && it != "ALL" }
        val tailed = readTailLines(
            logPath,
            safeLines,
            predicate = levelFilter?.let { lvl -> { line -> line.contains(" $lvl ") } }
        )
        return mapOf(
            "path" to logPath.toString(),
            "lines" to tailed
        )
    }

    @GetMapping("/activities/duplicates")
    fun findDuplicateActivities(): List<Map<String, Any?>> =
        jdbcTemplate.query(
            """
            SELECT
                a1.id AS id1, a1.name AS name1, a1.started_at AS started1, a1.distance_m AS dist1,
                a2.id AS id2, a2.name AS name2, a2.started_at AS started2, a2.distance_m AS dist2
            FROM activities a1
            JOIN activities a2
              ON a1.id < a2.id
             AND a1.user_id = a2.user_id
             AND a1.started_at IS NOT NULL
             AND a2.started_at IS NOT NULL
             AND a2.started_at BETWEEN a1.started_at - INTERVAL '15 seconds' AND a1.started_at + INTERVAL '15 seconds'
             AND (
                 a1.distance_m IS NULL OR a2.distance_m IS NULL OR a1.distance_m = 0 OR a2.distance_m = 0
                 OR ABS(a1.distance_m - a2.distance_m) / GREATEST(a1.distance_m, a2.distance_m) <= 0.05
             )
             AND a1.geom IS NOT NULL
             AND a2.geom IS NOT NULL
             AND ST_DWithin(ST_StartPoint(a1.geom)::geography, ST_StartPoint(a2.geom)::geography, 100)
             AND ST_HausdorffDistance(a1.geom, a2.geom) <= 0.001
            ORDER BY a1.started_at DESC
            LIMIT 500
            """.trimIndent()
        ) { rs, _ ->
            mapOf(
                "id1" to rs.getLong("id1"),
                "name1" to rs.getString("name1"),
                "startedAt1" to rs.getTimestamp("started1")?.toInstant()?.toString(),
                "distanceKm1" to (rs.getObject("dist1") as? Number)?.let { it.toDouble() / 1000.0 },
                "id2" to rs.getLong("id2"),
                "name2" to rs.getString("name2"),
                "startedAt2" to rs.getTimestamp("started2")?.toInstant()?.toString(),
                "distanceKm2" to (rs.getObject("dist2") as? Number)?.let { it.toDouble() / 1000.0 }
            )
        }

    @PostMapping("/activities/duplicates/resolve")
    fun resolveDuplicateActivity(@RequestBody request: ResolveDuplicateRequest): ResponseEntity<Map<String, Any>> {
        if (request.keepId == request.deleteId) {
            return ResponseEntity.badRequest().body(mapOf("error" to "keepId and deleteId must be different"))
        }
        val keepExists = jdbcTemplate.queryForObject(
            "SELECT COUNT(*) FROM activities WHERE id = ?",
            Int::class.java,
            request.keepId
        ) ?: 0
        if (keepExists == 0) {
            return ResponseEntity.status(404).body(mapOf("error" to "Kept activity ${request.keepId} not found"))
        }
        val deleted = activityService.deleteActivities(listOf(request.deleteId))
        return ResponseEntity.ok(
            mapOf(
                "keptId" to request.keepId,
                "deletedId" to request.deleteId,
                "deleted" to deleted
            )
        )
    }

    @PostMapping("/activities/backfill-names")
    fun backfillGenericActivityNames(): Map<String, Int> {
        val rows = jdbcTemplate.query(
            """
            SELECT id, name, activity_type, started_at
            FROM activities
            WHERE name IS NULL
               OR TRIM(name) = ''
               OR LOWER(name) LIKE 'tcx %'
               OR LOWER(name) = 'fit activity'
               OR LOWER(name) = 'gpx activity'
               OR LOWER(name) = 'untitled'
            """.trimIndent()
        ) { rs, _ ->
            Triple(
                rs.getLong("id"),
                rs.getString("name"),
                (rs.getString("activity_type") to rs.getTimestamp("started_at")?.toInstant())
            )
        }
        var updated = 0
        for ((id, rawName, meta) in rows) {
            val (type, startedAt) = meta
            val suggested = com.streetstracker.gpx.ActivityNameGenerator.suggestName(rawName, type, startedAt)
            if (!suggested.isNullOrBlank() && suggested != rawName) {
                jdbcTemplate.update("UPDATE activities SET name = ? WHERE id = ?", suggested, id)
                updated++
            }
        }
        return mapOf("scanned" to rows.size, "updated" to updated)
    }

    @GetMapping("/cities/anomalies")
    fun cityAnomalies(): List<Map<String, Any?>> =
        jdbcTemplate.query(
            """
            SELECT city_id, city_name, country, total_streets, covered_streets, total_length_m
            FROM city_coverage_summary
            WHERE total_streets <= 5 OR total_length_m >= 2000000.0
            ORDER BY total_length_m DESC
            """.trimIndent()
        ) { rs, _ ->
            mapOf(
                "cityId" to rs.getLong("city_id"),
                "cityName" to rs.getString("city_name"),
                "country" to rs.getString("country"),
                "totalStreets" to rs.getInt("total_streets"),
                "coveredStreets" to rs.getInt("covered_streets"),
                "totalKm" to Math.round((rs.getDouble("total_length_m") / 1000.0) * 10.0) / 10.0,
                "reason" to if (rs.getDouble("total_length_m") >= 2_000_000.0) "Very large boundary (> 2000 km)" else "Very few streets (<= 5)"
            )
        }

    @GetMapping("/stats/overview")
    fun statsOverview(): Map<String, Any> {
        val byYear = jdbcTemplate.query(
            """
            SELECT
                EXTRACT(YEAR FROM started_at)::int AS yr,
                COUNT(*)::int AS cnt,
                COALESCE(SUM(COALESCE(distance_m, 0.0)), 0.0) / 1000.0 AS km
            FROM activities
            WHERE started_at IS NOT NULL
            GROUP BY yr
            ORDER BY yr DESC
            """.trimIndent()
        ) { rs, _ ->
            mapOf(
                "year" to rs.getInt("yr"),
                "activities" to rs.getInt("cnt"),
                "distanceKm" to Math.round(rs.getDouble("km") * 10.0) / 10.0
            )
        }
        val byCountry = jdbcTemplate.query(
            """
            SELECT
                COALESCE(NULLIF(TRIM(country), ''), 'Unknown') AS country,
                COUNT(*)::int AS cities,
                SUM(total_streets)::int AS total_streets,
                SUM(covered_streets)::int AS covered_streets,
                COALESCE(SUM(covered_length_m), 0.0) / 1000.0 AS covered_km,
                COALESCE(SUM(total_length_m), 0.0) / 1000.0 AS total_km
            FROM city_coverage_summary
            GROUP BY COALESCE(NULLIF(TRIM(country), ''), 'Unknown')
            ORDER BY covered_streets DESC
            """.trimIndent()
        ) { rs, _ ->
            mapOf(
                "country" to rs.getString("country"),
                "cities" to rs.getInt("cities"),
                "totalStreets" to rs.getInt("total_streets"),
                "coveredStreets" to rs.getInt("covered_streets"),
                "coveredKm" to Math.round(rs.getDouble("covered_km") * 10.0) / 10.0,
                "totalKm" to Math.round(rs.getDouble("total_km") * 10.0) / 10.0
            )
        }
        val activeDays = jdbcTemplate.queryForList(
            "SELECT DISTINCT DATE(started_at) FROM activities WHERE started_at IS NOT NULL ORDER BY 1 DESC",
            java.sql.Date::class.java
        ).map { it.toLocalDate() }
        var currentStreak = 0
        var longestStreak = 0
        var run = 0
        var prev: java.time.LocalDate? = null
        val today = java.time.LocalDate.now()
        for (d in activeDays) {
            if (prev == null) {
                run = 1
                if (d == today || d == today.minusDays(1)) currentStreak = 1
            } else if (prev.minusDays(1) == d) {
                run++
                if (currentStreak > 0 && d >= today.minusDays(currentStreak.toLong() + 1)) currentStreak = run
            } else {
                if (run > longestStreak) longestStreak = run
                run = 1
            }
            if (run > longestStreak) longestStreak = run
            prev = d
        }
        return mapOf(
            "activeDays" to activeDays.size,
            "currentStreakDays" to currentStreak,
            "longestStreakDays" to longestStreak,
            "byYear" to byYear,
            "byCountry" to byCountry
        )
    }
}
