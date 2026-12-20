package com.streetstracker.api

import com.streetstracker.admin.RuntimeConfigDto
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
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.web.bind.annotation.DeleteMapping
import org.springframework.web.bind.annotation.GetMapping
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
    private val geofabrikPbfService: GeofabrikPbfService
) {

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
            SELECT LOWER(name) AS lname, MIN(id) AS keep_id, ARRAY_AGG(id ORDER BY id) AS all_ids
            FROM cities
            GROUP BY LOWER(name)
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

    @GetMapping("/segments/summary")
    fun segmentsSummary(): List<Map<String, Any>> =
        jdbcTemplate.query(
            """
            SELECT
                c.id AS city_id,
                c.name AS city_name,
                COALESCE(c.country, '') AS country,
                COUNT(DISTINCT s.id) AS street_count,
                COUNT(seg.id) AS segment_count,
                COUNT(cov.segment_id) FILTER (WHERE cov.covered_ratio > 0) AS covered_segment_count
            FROM cities c
            LEFT JOIN streets s ON s.city_id = c.id
            LEFT JOIN street_segments seg ON seg.street_id = s.id
            LEFT JOIN street_coverage cov ON cov.segment_id = seg.id
            GROUP BY c.id, c.name, c.country
            ORDER BY segment_count DESC, c.name ASC
            """.trimIndent()
        ) { rs, _ ->
            mapOf(
                "cityId" to rs.getLong("city_id"),
                "cityName" to (rs.getString("city_name") ?: ""),
                "country" to (rs.getString("country") ?: ""),
                "streetCount" to rs.getLong("street_count"),
                "segmentCount" to rs.getLong("segment_count"),
                "coveredSegmentCount" to rs.getLong("covered_segment_count")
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
        val allLines = java.nio.file.Files.readAllLines(logPath)
        val levelFilter = level?.trim()?.uppercase()?.takeIf { it.isNotEmpty() && it != "ALL" }
        val filtered = if (levelFilter != null) {
            allLines.filter { it.contains(" $levelFilter ") }
        } else {
            allLines
        }
        return mapOf(
            "path" to logPath.toString(),
            "lines" to filtered.takeLast(safeLines)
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
             AND a1.started_at IS NOT NULL
             AND a2.started_at IS NOT NULL
             AND ABS(EXTRACT(EPOCH FROM (a1.started_at - a2.started_at))) <= 60
             AND (
                 a1.distance_m IS NULL OR a2.distance_m IS NULL OR a1.distance_m = 0 OR a2.distance_m = 0
                 OR ABS(a1.distance_m - a2.distance_m) / GREATEST(a1.distance_m, a2.distance_m) <= 0.15
             )
            ORDER BY a1.started_at DESC
            LIMIT 200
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
}
