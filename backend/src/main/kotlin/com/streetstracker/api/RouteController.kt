package com.streetstracker.api

import com.streetstracker.auth.AuthRequestHelper
import com.streetstracker.gpx.TrackPoint
import jakarta.servlet.http.HttpServletRequest
import com.streetstracker.routing.OptimalRouteDto
import com.streetstracker.routing.RouteOptimizerService
import org.slf4j.LoggerFactory
import org.springframework.http.HttpHeaders
import org.springframework.http.MediaType
import org.springframework.http.ResponseEntity
import org.springframework.web.bind.annotation.DeleteMapping
import org.springframework.web.bind.annotation.GetMapping
import org.springframework.web.bind.annotation.PathVariable
import org.springframework.web.bind.annotation.PostMapping
import org.springframework.web.bind.annotation.RequestBody
import org.springframework.web.bind.annotation.RequestMapping
import org.springframework.web.bind.annotation.RequestParam
import org.springframework.web.bind.annotation.RestController
import org.springframework.web.servlet.mvc.method.annotation.SseEmitter
import java.io.IOException
import java.util.concurrent.atomic.AtomicBoolean

@RestController
@RequestMapping("/api/v1/routes")
class RouteController(
    private val routeOptimizerService: RouteOptimizerService,
    private val jdbcTemplate: org.springframework.jdbc.core.JdbcTemplate? = null,
    private val routeLearningService: com.streetstracker.routing.RouteLearningService? = null
) {
    private val log = LoggerFactory.getLogger(javaClass)

    @GetMapping("/optimize")
    fun optimizeRoute(
        @RequestParam startLat: Double,
        @RequestParam startLon: Double,
        @RequestParam(defaultValue = "5.0") targetKm: Double,
        @RequestParam(required = false) endLat: Double?,
        @RequestParam(required = false) endLon: Double?,
        @RequestParam(defaultValue = "0") variant: Int,
        @RequestParam(required = false) waypoints: String?,
        @RequestParam(defaultValue = "complete") mode: String,
        @RequestParam(required = false) targetStreets: Int?,
        @RequestParam(required = false) radiusMeters: Double?,
        @RequestParam(defaultValue = "false") learningMode: Boolean,
        @RequestParam(required = false) cityId: Long?,
        request: HttpServletRequest
    ): OptimalRouteDto {
        val userId = AuthRequestHelper.currentUser(request)?.id ?: 1L
        val startedAtMs = System.currentTimeMillis()
        val result = routeOptimizerService.optimizeRoute(
            startLat = startLat,
            startLon = startLon,
            targetKm = targetKm,
            endLat = endLat,
            endLon = endLon,
            variant = variant,
            waypoints = parseWaypoints(waypoints),
            mode = mode,
            targetStreets = targetStreets,
            radiusMeters = radiusMeters,
            learningMode = learningMode,
            cityId = cityId,
            userId = userId
        )
        log.info(
            "Route optimized (mode={} cityId={} totalKm={} newKm={} completed={} progressed={} warnings={} duration={}ms)",
            mode,
            cityId,
            result.totalDistanceKm,
            result.newCoverageKm,
            result.completedStreets.size,
            result.progressedStreets.size,
            result.warnings.size,
            System.currentTimeMillis() - startedAtMs
        )
        return result
    }

    @GetMapping("/cities-near")
    fun citiesNear(
        @RequestParam lat: Double,
        @RequestParam lon: Double,
        @RequestParam(defaultValue = "300") radiusM: Double
    ): List<RouteOptimizerService.CityCandidateDto> {
        val candidates = routeOptimizerService.findCitiesNearBorder(lat, lon, radiusM)
        if (candidates.size > 1) {
            log.info("Border disambiguation candidates near ({}, {}): {}", lat, lon, candidates.joinToString { "${it.name}(${it.id})" })
        }
        return candidates
    }

    @GetMapping("/learning/stats")
    fun getLearningStats(): List<com.streetstracker.routing.LearningProfileDto> =
        routeLearningService?.getProfiles() ?: emptyList()

    @org.springframework.web.bind.annotation.DeleteMapping("/learning/reset")
    fun resetLearningStats(): Map<String, String> {
        routeLearningService?.reset()
        return mapOf("status" to "reset")
    }

    data class LearningFeedbackRequest(
        val mode: String,
        val densityBucket: String,
        val rating: Int
    )

    @PostMapping("/learning/feedback")
    fun submitLearningFeedback(@RequestBody request: LearningFeedbackRequest): ResponseEntity<com.streetstracker.routing.LearningProfileDto> {
        val updated = routeLearningService?.applyFeedback(request.mode, request.densityBucket, request.rating)
            ?: return ResponseEntity.notFound().build()
        return ResponseEntity.ok(updated)
    }

    @GetMapping("/walked-segments")
    fun walkedSegments(
        @RequestParam lat: Double,
        @RequestParam lon: Double,
        @RequestParam(defaultValue = "2500") radiusM: Double,
        @RequestParam(defaultValue = "300") limit: Int,
        @RequestParam(defaultValue = "0") offset: Int,
        @RequestParam(defaultValue = "0.00004") tolerance: Double,
        request: HttpServletRequest
    ): List<List<com.streetstracker.gpx.TrackPoint>> =
        routeOptimizerService.getWalkedSegmentsNear(
            lat, lon, radiusM, limit, offset, tolerance,
            userId = AuthRequestHelper.currentUser(request)?.id ?: 1L
        )

    private fun parseWaypoints(raw: String?): List<com.streetstracker.gpx.TrackPoint> {
        if (raw.isNullOrBlank()) return emptyList()
        return raw.split(";").mapNotNull { pair ->
            val parts = pair.split(",")
            if (parts.size != 2) return@mapNotNull null
            val lat = parts[0].trim().toDoubleOrNull() ?: return@mapNotNull null
            val lon = parts[1].trim().toDoubleOrNull() ?: return@mapNotNull null
            com.streetstracker.gpx.TrackPoint(lat, lon)
        }
    }

    @GetMapping("/optimize/stream", produces = [MediaType.TEXT_EVENT_STREAM_VALUE])
    fun optimizeRouteStream(
        @RequestParam startLat: Double,
        @RequestParam startLon: Double,
        @RequestParam(defaultValue = "5.0") targetKm: Double,
        @RequestParam(required = false) endLat: Double?,
        @RequestParam(required = false) endLon: Double?,
        @RequestParam(defaultValue = "0") variant: Int,
        @RequestParam(required = false) waypoints: String?,
        @RequestParam(defaultValue = "complete") mode: String,
        @RequestParam(required = false) targetStreets: Int?,
        @RequestParam(required = false) radiusMeters: Double?,
        @RequestParam(defaultValue = "false") learningMode: Boolean,
        @RequestParam(required = false) cityId: Long?,
        request: HttpServletRequest
    ): SseEmitter {
        val userId = AuthRequestHelper.currentUser(request)?.id ?: 1L
        val emitter = SseEmitter(300_000L)
        val cancelled = AtomicBoolean(false)
        emitter.onCompletion { cancelled.set(true) }
        emitter.onTimeout {
            cancelled.set(true)
            emitter.complete()
        }
        emitter.onError { cancelled.set(true) }

        fun sendSafe(eventName: String, data: Any): Boolean {
            if (cancelled.get()) return false
            return try {
                emitter.send(SseEmitter.event().name(eventName).data(data))
                true
            } catch (_: IOException) {
                cancelled.set(true)
                false
            } catch (_: IllegalStateException) {
                cancelled.set(true)
                false
            }
        }

        Thread.startVirtualThread {
            try {
                val result = routeOptimizerService.optimizeRoute(
                    startLat = startLat,
                    startLon = startLon,
                    targetKm = targetKm,
                    endLat = endLat,
                    endLon = endLon,
                    variant = variant,
                    waypoints = parseWaypoints(waypoints),
                    mode = mode,
                    targetStreets = targetStreets,
                    radiusMeters = radiusMeters,
                    learningMode = learningMode,
                    cityId = cityId,
                    onChunk = { chunk ->
                        sendSafe("chunk", mapOf("routeSegments" to chunk))
                    },
                    isCancelled = { cancelled.get() },
                    userId = userId
                )
                if (!cancelled.get()) {
                    if (sendSafe("done", result)) {
                        emitter.complete()
                    }
                }
            } catch (ex: Exception) {
                if (!cancelled.get()) {
                    emitter.completeWithError(ex)
                }
            }
        }
        return emitter
    }

    @GetMapping("/optimize/gpx")
    fun exportGpx(
        @RequestParam startLat: Double,
        @RequestParam startLon: Double,
        @RequestParam(defaultValue = "5.0") targetKm: Double,
        @RequestParam(required = false) endLat: Double?,
        @RequestParam(required = false) endLon: Double?,
        @RequestParam(defaultValue = "0") variant: Int,
        @RequestParam(required = false) waypoints: String?,
        @RequestParam(defaultValue = "complete") mode: String,
        @RequestParam(required = false) targetStreets: Int?,
        @RequestParam(required = false) radiusMeters: Double?,
        @RequestParam(defaultValue = "false") learningMode: Boolean,
        @RequestParam(required = false) cityId: Long?,
        request: HttpServletRequest
    ): ResponseEntity<String> {
        val userId = AuthRequestHelper.currentUser(request)?.id ?: 1L
        val route = routeOptimizerService.optimizeRoute(
            startLat = startLat,
            startLon = startLon,
            targetKm = targetKm,
            endLat = endLat,
            endLon = endLon,
            variant = variant,
            waypoints = parseWaypoints(waypoints),
            mode = mode,
            targetStreets = targetStreets,
            radiusMeters = radiusMeters,
            learningMode = learningMode,
            cityId = cityId,
            userId = userId
        )
        val gpx = routeOptimizerService.toGpx(route)
        val rawCity = routeOptimizerService.findNearestCityName(startLat, startLon) ?: "route"
        val citySlug = rawCity.lowercase().replace(Regex("[^a-z0-9]+"), "-").trim('-').ifEmpty { "route" }
        val timestamp = java.time.LocalDateTime.now()
            .format(java.time.format.DateTimeFormatter.ofPattern("yyyyMMdd-HHmm"))
        val filename = "$citySlug-$timestamp.gpx"
        return ResponseEntity.ok()
            .header(HttpHeaders.CONTENT_DISPOSITION, "attachment; filename=\"$filename\"")
            .contentType(MediaType.parseMediaType("application/gpx+xml"))
            .body(gpx)
    }

    data class EvaluateRouteRequest(val points: List<TrackPoint>)

    @PostMapping("/evaluate")
    fun evaluateRoute(@RequestBody request: EvaluateRouteRequest, httpRequest: HttpServletRequest): OptimalRouteDto =
        routeOptimizerService.evaluateRoute(
            request.points,
            userId = AuthRequestHelper.currentUser(httpRequest)?.id ?: 1L
        )

    data class SaveRouteRequest(
        val name: String,
        val mode: String = "complete",
        val targetKm: Double = 5.0,
        val totalDistanceKm: Double = 0.0,
        val newCoverageKm: Double = 0.0,
        val pointsJson: String,
        val notes: String? = null
    )

    @GetMapping("/saved")
    fun listSavedRoutes(): List<Map<String, Any?>> {
        val jdbc = jdbcTemplate ?: return emptyList()
        return jdbc.query(
            """
            SELECT id, name, mode, target_km, total_distance_km, new_coverage_km, points_json, notes, created_at
            FROM saved_routes
            ORDER BY created_at DESC
            LIMIT 200
            """.trimIndent()
        ) { rs, _ ->
            mapOf(
                "id" to rs.getLong("id"),
                "name" to rs.getString("name"),
                "mode" to rs.getString("mode"),
                "targetKm" to rs.getDouble("target_km"),
                "totalDistanceKm" to rs.getDouble("total_distance_km"),
                "newCoverageKm" to rs.getDouble("new_coverage_km"),
                "pointsJson" to rs.getString("points_json"),
                "notes" to rs.getString("notes"),
                "createdAt" to rs.getTimestamp("created_at")?.toInstant()?.toString()
            )
        }
    }

    @PostMapping("/saved")
    fun saveRoute(@RequestBody req: SaveRouteRequest): ResponseEntity<Map<String, Any?>> {
        val jdbc = jdbcTemplate ?: return ResponseEntity.status(503).body(mapOf("error" to "Database unavailable"))
        val cleanName = req.name.trim().ifEmpty { "Saved Route" }
        val id = jdbc.queryForObject(
            """
            INSERT INTO saved_routes (name, mode, target_km, total_distance_km, new_coverage_km, points_json, notes)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            RETURNING id
            """.trimIndent(),
            Long::class.java,
            cleanName, req.mode, req.targetKm, req.totalDistanceKm, req.newCoverageKm, req.pointsJson, req.notes
        )
        return ResponseEntity.ok(mapOf("id" to id, "name" to cleanName))
    }

    @DeleteMapping("/saved/{id}")
    fun deleteSavedRoute(@PathVariable id: Long): ResponseEntity<Map<String, Any>> {
        val jdbc = jdbcTemplate ?: return ResponseEntity.status(503).body(mapOf("deleted" to 0))
        val deleted = jdbc.update("DELETE FROM saved_routes WHERE id = ?", id)
        if (deleted == 0) {
            return ResponseEntity.status(404).body(mapOf("deleted" to 0))
        }
        return ResponseEntity.ok(mapOf("deleted" to deleted))
    }
}
