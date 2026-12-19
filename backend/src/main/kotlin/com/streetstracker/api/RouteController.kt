package com.streetstracker.api

import com.streetstracker.gpx.TrackPoint
import com.streetstracker.routing.OptimalRouteDto
import com.streetstracker.routing.RouteOptimizerService
import org.springframework.http.HttpHeaders
import org.springframework.http.MediaType
import org.springframework.http.ResponseEntity
import org.springframework.web.bind.annotation.GetMapping
import org.springframework.web.bind.annotation.PostMapping
import org.springframework.web.bind.annotation.RequestBody
import org.springframework.web.bind.annotation.RequestMapping
import org.springframework.web.bind.annotation.RequestParam
import org.springframework.web.bind.annotation.RestController
import org.springframework.web.servlet.mvc.method.annotation.SseEmitter

@RestController
@RequestMapping("/api/v1/routes")
class RouteController(
    private val routeOptimizerService: RouteOptimizerService
) {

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
        @RequestParam(required = false) targetStreets: Int?
    ): OptimalRouteDto =
        routeOptimizerService.optimizeRoute(
            startLat = startLat,
            startLon = startLon,
            targetKm = targetKm,
            endLat = endLat,
            endLon = endLon,
            variant = variant,
            waypoints = parseWaypoints(waypoints),
            mode = mode,
            targetStreets = targetStreets
        )

    @GetMapping("/walked-segments")
    fun walkedSegments(
        @RequestParam lat: Double,
        @RequestParam lon: Double,
        @RequestParam(defaultValue = "2500") radiusM: Double,
        @RequestParam(defaultValue = "300") limit: Int,
        @RequestParam(defaultValue = "0") offset: Int,
        @RequestParam(defaultValue = "0.00004") tolerance: Double
    ): List<List<com.streetstracker.gpx.TrackPoint>> =
        routeOptimizerService.getWalkedSegmentsNear(lat, lon, radiusM, limit, offset, tolerance)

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
        @RequestParam(required = false) targetStreets: Int?
    ): SseEmitter {
        val emitter = SseEmitter(120_000L)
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
                    targetStreets = targetStreets
                )
                for (chunk in result.segments.chunked(50)) {
                    emitter.send(SseEmitter.event().name("chunk").data(mapOf("routeSegments" to chunk)))
                }
                emitter.send(SseEmitter.event().name("done").data(result))
                emitter.complete()
            } catch (ex: Exception) {
                emitter.completeWithError(ex)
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
        @RequestParam(required = false) endLon: Double?
    ): ResponseEntity<String> {
        val route = routeOptimizerService.optimizeRoute(
            startLat = startLat,
            startLon = startLon,
            targetKm = targetKm,
            endLat = endLat,
            endLon = endLon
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
    fun evaluateRoute(@RequestBody request: EvaluateRouteRequest): OptimalRouteDto =
        routeOptimizerService.evaluateRoute(request.points)
}
