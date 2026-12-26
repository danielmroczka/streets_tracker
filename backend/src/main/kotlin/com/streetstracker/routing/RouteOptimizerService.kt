package com.streetstracker.routing

import com.fasterxml.jackson.databind.ObjectMapper
import com.streetstracker.admin.RuntimeConfigService
import com.streetstracker.coverage.ValhallaMapMatchingService
import com.streetstracker.events.CoverageUpdatedEvent
import com.streetstracker.gpx.TrackPoint
import org.springframework.context.event.EventListener
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.stereotype.Service
import java.util.PriorityQueue
import kotlin.math.PI
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.roundToLong
import kotlin.math.sin
import kotlin.math.sqrt


@Service
class RouteOptimizerService(
    private val jdbcTemplate: JdbcTemplate,
    private val objectMapper: ObjectMapper,
    private val runtimeConfigService: RuntimeConfigService? = null,
    private val routeLearningService: RouteLearningService? = null,
    private val valhallaMapMatchingService: ValhallaMapMatchingService? = null
) {

    private val log = org.slf4j.LoggerFactory.getLogger(javaClass)

    private val segmentGeometryCache: MutableMap<Long, List<TrackPoint>> =
        java.util.Collections.synchronizedMap(
            object : LinkedHashMap<Long, List<TrackPoint>>(1024, 0.75f, true) {
                override fun removeEldestEntry(eldest: MutableMap.MutableEntry<Long, List<TrackPoint>>?): Boolean =
                    size > 50_000
            }
        )

    open fun optimizeRoute(
        startLat: Double,
        startLon: Double,
        targetKm: Double,
        endLat: Double? = null,
        endLon: Double? = null,
        variant: Int = 0,
        waypoints: List<TrackPoint> = emptyList(),
        mode: String = "complete",
        targetStreets: Int? = null,
        radiusMeters: Double? = null,
        learningMode: Boolean = false,
        cityId: Long? = null,
        onChunk: ((List<RouteSegmentDto>) -> Unit)? = null,
        isCancelled: (() -> Boolean)? = null,
        userId: Long = 1L
    ): OptimalRouteDto {
        val maxRouteKm = runtimeConfigService?.getRouteMaxKm() ?: 50.0
        val clampedTargetKm = targetKm.coerceIn(0.5, maxRouteKm)
        val normalizedInputMode = mode.trim().lowercase()
        val isCityBorder = normalizedInputMode == "city_border"
        val isCompleteRadius = normalizedInputMode == "complete_radius"
        val isCompleteCity = normalizedInputMode == "complete_city"
        val isCompleteN = normalizedInputMode == "complete_n" || isCompleteCity || isCompleteRadius
        if (isCityBorder) {
            return buildCityBorderRoute(startLat, startLon, cityId, onChunk, userId)
        }
        val effectiveEndLat = endLat
        val effectiveEndLon = endLon
        val hasExplicitEnd = effectiveEndLat != null && effectiveEndLon != null
        val directDistM = if (hasExplicitEnd) haversineMeters(startLat, startLon, effectiveEndLat, effectiveEndLon) else 0.0
        val clampedAreaRadiusM = if (isCompleteRadius) (radiusMeters ?: 500.0).coerceIn(100.0, 5000.0) else null
        val targetCityId = if (isCompleteCity) {
            cityId ?: runCatching {
                jdbcTemplate.query(
                    "SELECT s.city_id FROM street_segments seg JOIN streets s ON s.id = seg.street_id ORDER BY seg.geom <-> ST_SetSRID(ST_MakePoint(?, ?), 4326) LIMIT 1",
                    { rs, _ -> rs.getLong("city_id") },
                    startLon, startLat
                ).firstOrNull()
            }.getOrNull()
        } else null
        val cityIncompleteCount = if (isCompleteCity) {
            runCatching {
                if (targetCityId != null) {
                    jdbcTemplate.queryForObject(
                        """
                        SELECT COUNT(DISTINCT s.id)
                        FROM streets s
                        JOIN street_segments seg ON seg.street_id = s.id
                        LEFT JOIN street_coverage sc ON sc.segment_id = seg.id AND sc.user_id = ?
                        WHERE s.city_id = ?
                          AND COALESCE(sc.covered_ratio, 0.0) < 0.995
                        """.trimIndent(),
                        Int::class.java,
                        userId,
                        targetCityId
                    ) ?: 50
                } else 50
            }.getOrDefault(50)
        } else null
        val requestedStreets = if (isCompleteCity) {
            (cityIncompleteCount ?: 50).coerceIn(1, 5000)
        } else if (isCompleteRadius) {
            5000
        } else {
            (targetStreets ?: 5).coerceIn(1, 5000)
        }
        val searchRadiusM = if (isCompleteRadius && clampedAreaRadiusM != null) {
            clampedAreaRadiusM + 350.0
        } else if (hasExplicitEnd) {
            max(max(1500.0, clampedTargetKm * 650.0), directDistM * 0.65 + 1500.0)
        } else if (isCompleteN) {
            max(6500.0, (requestedStreets * 150.0).coerceAtMost(25000.0))
        } else {
            max(1500.0, (clampedTargetKm * 450.0).coerceAtMost(6500.0))
        }

        val centerLat = if (effectiveEndLat != null) (startLat + effectiveEndLat) / 2.0 else startLat
        val centerLon = if (effectiveEndLon != null) (startLon + effectiveEndLon) / 2.0 else startLon

        val rawSegments = if (isCompleteCity && targetCityId != null) {
            loadAllSegmentsForCity(targetCityId, userId)
        } else {
            loadSegmentsNear(
                lat = centerLat,
                lon = centerLon,
                radiusMeters = searchRadiusM,
                orderLat = centerLat,
                orderLon = centerLon,
                cityId = targetCityId,
                userId = userId
            )
        }
        val segments = if (isCompleteRadius && clampedAreaRadiusM != null) {
            // Include border segments where any point touches the circle (+25m grace) AND
            // at least 50% of points lie inside the circle (+50m grace), avoiding long
            // outbound tails while keeping partially-inside streets like Orla as targets.
            val innerGraceM = clampedAreaRadiusM + 25.0
            val maxExtentM = clampedAreaRadiusM + 50.0
            rawSegments.map { seg ->
                val touchesCircle = seg.points.any { pt ->
                    haversineMeters(startLat, startLon, pt.lat, pt.lon) <= innerGraceM
                }
                val insideCount = seg.points.count { pt ->
                    haversineMeters(startLat, startLon, pt.lat, pt.lon) <= maxExtentM
                }
                val mostlyInside = seg.points.isNotEmpty() && insideCount * 2 >= seg.points.size
                if (touchesCircle && mostlyInside) seg else seg.copy(coveredRatio = 1.0)
            }
        } else {
            rawSegments
        }
        val radiusTargetStreets = if (isCompleteRadius && clampedAreaRadiusM != null) {
            segments.filter { it.coveredRatio < 0.99 && it.streetName.isNotBlank() }
                .map { it.streetName }
                .distinct()
                .size
                .coerceAtLeast(1)
        } else {
            if (isCompleteCity) requestedStreets else targetStreets
        }
        val contextBucket = routeLearningService?.classifyContext(segments) ?: "town:fresh"
        val activeWeights = if (learningMode) {
            routeLearningService?.suggestWeights(mode, contextBucket, explore = true)
        } else {
            null
        }
        val result = optimizeFromSegments(
            segments = segments,
            startLat = startLat,
            startLon = startLon,
            targetKm = clampedTargetKm,
            endLat = effectiveEndLat,
            endLon = effectiveEndLon,
            variant = variant,
            waypoints = waypoints,
            mode = mode,
            targetStreets = radiusTargetStreets,
            learnedWeights = activeWeights,
            onChunk = onChunk,
            isCancelled = isCancelled
        )
        val cityBoundary = if (isCompleteCity && targetCityId != null) {
            loadCityBoundary(targetCityId)
        } else {
            emptyList()
        }
        val finalResult = if (isCompleteCity) {
            val streetTotals = mutableMapOf<String, Pair<Double, Double>>()
            for (seg in segments) {
                if (seg.streetName.isBlank()) continue
                val prev = streetTotals[seg.streetName] ?: (0.0 to 0.0)
                val covM = seg.lengthM * seg.coveredRatio.coerceIn(0.0, 1.0)
                streetTotals[seg.streetName] = (prev.first + seg.lengthM) to (prev.second + covM)
            }
            val totalStreets = streetTotals.size
            val completedBefore = streetTotals.values.count { (tot, cov) -> tot > 0.0 && cov / tot >= 0.995 }
            val completedAfter = (completedBefore + result.completedStreets.size).coerceAtMost(totalStreets)
            if (completedAfter < totalStreets) {
                val doneBeforeSet = streetTotals.entries
                    .filter { (_, pair) -> pair.first > 0.0 && pair.second / pair.first >= 0.995 }
                    .map { it.key }
                    .toSet()
                val doneAfterSet = doneBeforeSet + result.completedStreets
                val missingSample = streetTotals.keys.filter { it !in doneAfterSet }.take(10)
                log.warn(
                    "complete_city finished below 100% (cityId={} userId={} before={}/{} completed={} after={}/{} progressed={} missingSample={})",
                    targetCityId, userId, completedBefore, totalStreets, result.completedStreets.size,
                    completedAfter, totalStreets, result.progressedStreets.size, missingSample
                )
            }
            val beforePct = if (totalStreets > 0) (completedBefore.toDouble() / totalStreets) * 100.0 else 0.0
            val afterPct = if (totalStreets > 0) (completedAfter.toDouble() / totalStreets) * 100.0 else 0.0
            result.copy(
                cityBoundary = cityBoundary.ifEmpty { result.cityBoundary },
                cityTotalStreets = totalStreets,
                cityCompletedBefore = completedBefore,
                cityCompletedAfter = completedAfter,
                cityProgressBeforePct = beforePct,
                cityProgressAfterPct = afterPct
            )
        } else if (cityBoundary.isNotEmpty()) {
            result.copy(cityBoundary = cityBoundary)
        } else {
            result
        }
        if (learningMode && activeWeights != null && finalResult.totalDistanceKm > 0.0) {
            val baseWeights = routeLearningService?.suggestWeights(mode, contextBucket, explore = false)
            val baselineRoute = optimizeFromSegments(
                segments = segments,
                startLat = startLat,
                startLon = startLon,
                targetKm = clampedTargetKm,
                endLat = effectiveEndLat,
                endLon = effectiveEndLon,
                variant = variant,
                waypoints = waypoints,
                mode = mode,
                targetStreets = radiusTargetStreets,
                learnedWeights = baseWeights
            )
            val baselineScore = routeLearningService?.computeScore(mode, baselineRoute)
            routeLearningService?.recordObservation(mode, contextBucket, activeWeights, finalResult, baselineScore)
            return finalResult.copy(learningBucket = contextBucket)
        }
        return finalResult
    }

    private fun loadCityBoundary(cityId: Long): List<TrackPoint> {
        val geoJson = runCatching {
            jdbcTemplate.query(
                """
                SELECT ST_AsGeoJSON(ST_ExteriorRing((d).geom)) AS gj
                FROM (
                    SELECT ST_Dump(ST_CollectionExtract(boundary, 3)) AS d
                    FROM cities
                    WHERE id = ? AND boundary IS NOT NULL
                ) sub
                ORDER BY ST_Area((d).geom) DESC
                LIMIT 1
                """.trimIndent(),
                { rs, _ -> rs.getString("gj") },
                cityId
            ).firstOrNull()
        }.getOrNull() ?: runCatching {
            val concavity = runtimeConfigService?.getApproxBoundaryConcavity() ?: 0.75
            jdbcTemplate.query(
                """
                SELECT ST_AsGeoJSON(ST_ExteriorRing(ST_GeometryN(ST_CollectionExtract(ST_ConcaveHull(ST_Collect(seg.geom), ?, false), 3), 1))) AS gj
                FROM street_segments seg
                JOIN streets s ON s.id = seg.street_id
                WHERE s.city_id = ?
                HAVING COUNT(*) >= 3
                """.trimIndent(),
                { rs, _ -> rs.getString("gj") },
                concavity,
                cityId
            ).firstOrNull()
        }.getOrNull() ?: return emptyList()
        val rawRing = parseLineStringGeoJson(geoJson)
        if (rawRing.size < 2) return emptyList()
        val step = max(1, rawRing.size / 300)
        return rawRing.filterIndexed { idx, _ -> idx % step == 0 || idx == rawRing.lastIndex }
    }

    fun getWalkedSegmentsNear(
        lat: Double,
        lon: Double,
        radiusMeters: Double = 2500.0,
        limit: Int = 300,
        offset: Int = 0,
        tolerance: Double = 0.00004,
        userId: Long = 1L
    ): List<List<TrackPoint>> {
        val clampedRadius = radiusMeters.coerceIn(200.0, 10000.0)
        val safeLimit = limit.coerceIn(50, 1500)
        val safeOffset = offset.coerceAtLeast(0)
        val safeTolerance = tolerance.coerceIn(0.000005, 0.001)
        val dLat = clampedRadius / 111_320.0
        val dLon = clampedRadius / (111_320.0 * cos(lat * PI / 180.0).coerceAtLeast(0.2))
        val sql = """
            SELECT ST_AsGeoJSON(ST_Simplify(ss.geom, ?)) AS geojson
            FROM street_segments ss
            JOIN street_coverage sc ON sc.segment_id = ss.id AND sc.user_id = ?
            WHERE sc.covered_ratio >= 0.5
              AND ss.geom && ST_MakeEnvelope(?, ?, ?, ?, 4326)
              AND ST_DWithin(
                  ss.geom::geography,
                  ST_SetSRID(ST_MakePoint(?, ?), 4326)::geography,
                  ?
              )
            ORDER BY ss.geom <-> ST_SetSRID(ST_MakePoint(?, ?), 4326)
            LIMIT ? OFFSET ?
        """.trimIndent()
        return jdbcTemplate.query(
            sql,
            { rs, _ -> parseLineStringGeoJson(rs.getString("geojson")) },
            safeTolerance,
            userId,
            lon - dLon,
            lat - dLat,
            lon + dLon,
            lat + dLat,
            lon,
            lat,
            clampedRadius,
            lon,
            lat,
            safeLimit,
            safeOffset
        ).filter { it.size >= 2 }
    }

    data class CityCandidateDto(val id: Long, val name: String, val distanceMeters: Double)

    private fun sampleByDistance(
        points: List<TrackPoint>,
        stepMeters: Double,
        maxPoints: Int
    ): List<TrackPoint> {
        if (points.size <= 2) return points
        val totalLen = (1 until points.size).sumOf { i ->
            haversineMeters(points[i - 1].lat, points[i - 1].lon, points[i].lat, points[i].lon)
        }
        val effectiveStep = max(stepMeters, totalLen / max(1, maxPoints - 1))
        val result = mutableListOf(points.first())
        var accumulated = 0.0
        for (i in 1 until points.size) {
            val d = haversineMeters(points[i - 1].lat, points[i - 1].lon, points[i].lat, points[i].lon)
            accumulated += d
            if (accumulated >= effectiveStep && result.size < maxPoints - 1) {
                result.add(points[i])
                accumulated = 0.0
            }
        }
        if (result.last() != points.last()) {
            result.add(points.last())
        }
        return result
    }

    open fun findCitiesNearBorder(
        lat: Double,
        lon: Double,
        radiusMeters: Double = 300.0
    ): List<CityCandidateDto> {
        val clampedRadius = radiusMeters.coerceIn(10.0, 2000.0)
        return runCatching {
            jdbcTemplate.query(
                """
                SELECT id, name,
                       ST_Distance(boundary::geography, ST_SetSRID(ST_MakePoint(?, ?), 4326)::geography) AS dist_m
                FROM cities
                WHERE boundary IS NOT NULL
                  AND ST_DWithin(boundary::geography, ST_SetSRID(ST_MakePoint(?, ?), 4326)::geography, ?)
                ORDER BY dist_m ASC
                LIMIT 5
                """.trimIndent(),
                { rs, _ ->
                    CityCandidateDto(
                        id = rs.getLong("id"),
                        name = rs.getString("name"),
                        distanceMeters = rs.getDouble("dist_m")
                    )
                },
                lon, lat, lon, lat, clampedRadius
            )
        }.getOrDefault(emptyList())
    }

    private fun buildCityBorderRoute(
        startLat: Double,
        startLon: Double,
        explicitCityId: Long?,
        onChunk: ((List<RouteSegmentDto>) -> Unit)?,
        userId: Long = 1L
    ): OptimalRouteDto {
        val cityId = explicitCityId ?: runCatching {
            jdbcTemplate.query(
                """
                SELECT id FROM cities
                WHERE boundary IS NOT NULL
                  AND ST_Contains(boundary, ST_SetSRID(ST_MakePoint(?, ?), 4326))
                ORDER BY ST_Area(boundary::geography) ASC
                LIMIT 1
                """.trimIndent(),
                { rs, _ -> rs.getLong("id") },
                startLon, startLat
            ).firstOrNull()
        }.getOrNull() ?: runCatching {
            jdbcTemplate.query(
                "SELECT s.city_id FROM street_segments seg JOIN streets s ON s.id = seg.street_id ORDER BY seg.geom <-> ST_SetSRID(ST_MakePoint(?, ?), 4326) LIMIT 1",
                { rs, _ -> rs.getLong("city_id") },
                startLon, startLat
            ).firstOrNull()
        }.getOrNull() ?: return OptimalRouteDto(
            totalDistanceKm = 0.0,
            newCoverageKm = 0.0,
            repetitionKm = 0.0,
            newCoverageRatio = 0.0,
            streetNames = emptyList(),
            points = emptyList(),
            warnings = listOf("No city boundary found at the selected start point.")
        )

        var usingApproxBoundary = false
        val geoJson = runCatching {
            jdbcTemplate.query(
                """
                SELECT ST_AsGeoJSON(ST_ExteriorRing((d).geom)) AS gj
                FROM (
                    SELECT ST_Dump(ST_CollectionExtract(boundary, 3)) AS d
                    FROM cities
                    WHERE id = ? AND boundary IS NOT NULL
                ) sub
                ORDER BY ST_Area((d).geom) DESC
                LIMIT 1
                """.trimIndent(),
                { rs, _ -> rs.getString("gj") },
                cityId
            ).firstOrNull()
        }.getOrNull() ?: runCatching {
            val concavity = runtimeConfigService?.getApproxBoundaryConcavity() ?: 0.75
            val hull = jdbcTemplate.query(
                """
                SELECT ST_AsGeoJSON(ST_ExteriorRing(ST_GeometryN(ST_CollectionExtract(ST_ConcaveHull(ST_Collect(seg.geom), ?, false), 3), 1))) AS gj
                FROM street_segments seg
                JOIN streets s ON s.id = seg.street_id
                WHERE s.city_id = ?
                HAVING COUNT(*) >= 3
                """.trimIndent(),
                { rs, _ -> rs.getString("gj") },
                concavity,
                cityId
            ).firstOrNull()
            if (hull != null) usingApproxBoundary = true
            hull
        }.getOrNull() ?: return OptimalRouteDto(
            totalDistanceKm = 0.0,
            newCoverageKm = 0.0,
            repetitionKm = 0.0,
            newCoverageRatio = 0.0,
            streetNames = emptyList(),
            points = emptyList(),
            warnings = listOf("City boundary geometry is not available for this city yet.")
        )
        val approxBoundaryWarning = if (usingApproxBoundary) {
            listOf("Exact city boundary is not available yet — using an approximate outline derived from the street network.")
        } else {
            emptyList()
        }

        val rawRing = parseLineStringGeoJson(geoJson)
        if (rawRing.size < 2) {
            return OptimalRouteDto(
                totalDistanceKm = 0.0,
                newCoverageKm = 0.0,
                repetitionKm = 0.0,
                newCoverageRatio = 0.0,
                streetNames = emptyList(),
                points = emptyList()
            )
        }

        // Rotate the boundary ring so it begins at the vertex closest to the user's Start point
        val ringNoDup = if (rawRing.first() == rawRing.last() && rawRing.size > 2) rawRing.dropLast(1) else rawRing
        val closestIdx = ringNoDup.indices.minByOrNull { idx ->
            haversineMeters(startLat, startLon, ringNoDup[idx].lat, ringNoDup[idx].lon)
        } ?: 0
        val rotated = ringNoDup.drop(closestIdx) + ringNoDup.take(closestIdx) + ringNoDup[closestIdx]

        val boundaryStep = max(1, rotated.size / 300)
        val sampledBoundary = rotated.filterIndexed { idx, _ -> idx % boundaryStep == 0 || idx == rotated.lastIndex }
        // Try Valhalla pedestrian routing first so footpaths, forest trails, levees, and footbridges are used
        val valhallaHasTiles = valhallaMapMatchingService?.hasTilesAt(startLat, startLon) ?: false
        val valhallaWarning = if (!valhallaHasTiles) {
            listOf("Valhalla routing tiles are not loaded for this region. Using street-graph fallback — footpaths, forest trails, and pedestrian bridges may be skipped.")
        } else {
            emptyList()
        }
        // Build a slightly inset (~400m inside the city) and simplified ring for Valhalla waypoints
        // so the pedestrian route stays inside the city without jagged out-and-back loops on the outer border.
        val insetGeoJson = runCatching {
            jdbcTemplate.query(
                """
                SELECT ST_AsGeoJSON(
                    ST_ExteriorRing(
                        ST_GeometryN(
                            ST_CollectionExtract(
                                ST_SimplifyPreserveTopology(
                                    CASE
                                        WHEN ST_Perimeter(boundary::geography) > 25000
                                             AND NOT ST_IsEmpty(ST_Buffer(boundary::geography, -250)::geometry)
                                            THEN ST_Buffer(boundary::geography, -250)::geometry
                                        WHEN ST_Perimeter(boundary::geography) > 8000
                                             AND NOT ST_IsEmpty(ST_Buffer(boundary::geography, -100)::geometry)
                                            THEN ST_Buffer(boundary::geography, -100)::geometry
                                        ELSE boundary
                                    END,
                                    CASE
                                        WHEN ST_Perimeter(boundary::geography) > 25000 THEN 0.005
                                        ELSE 0.0008
                                    END
                                ),
                                3
                            ),
                            1
                        )
                    )
                ) AS gj
                FROM cities
                WHERE id = ? AND boundary IS NOT NULL
                """.trimIndent(),
                { rs, _ -> rs.getString("gj") },
                cityId
            ).firstOrNull()
        }.getOrNull()
        val insetRawRing = insetGeoJson?.let { parseLineStringGeoJson(it) }.orEmpty()
        val valhallaRing = if (insetRawRing.size >= 4) {
            val insetNoDup = if (insetRawRing.first() == insetRawRing.last() && insetRawRing.size > 2) insetRawRing.dropLast(1) else insetRawRing
            val insetClosestIdx = insetNoDup.indices.minByOrNull { idx ->
                haversineMeters(startLat, startLon, insetNoDup[idx].lat, insetNoDup[idx].lon)
            } ?: 0
            insetNoDup.drop(insetClosestIdx) + insetNoDup.take(insetClosestIdx) + insetNoDup[insetClosestIdx]
        } else {
            rotated
        }
        val ringPerimeterM = (1 until valhallaRing.size).sumOf { i ->
            haversineMeters(valhallaRing[i - 1].lat, valhallaRing[i - 1].lon, valhallaRing[i].lat, valhallaRing[i].lon)
        }
        val adaptiveStepM = minOf(2500.0, max(250.0, ringPerimeterM / 14.0))
        val valhallaWaypoints = sampleByDistance(valhallaRing, stepMeters = adaptiveStepM, maxPoints = 40)
        val valhallaPoints = if (valhallaHasTiles) valhallaMapMatchingService.routePedestrian(valhallaWaypoints) else null
        if (valhallaPoints != null && valhallaPoints.size >= 2) {
            var totalM = 0.0
            for (i in 1 until valhallaPoints.size) {
                totalM += haversineMeters(
                    valhallaPoints[i - 1].lat, valhallaPoints[i - 1].lon,
                    valhallaPoints[i].lat, valhallaPoints[i].lon
                )
            }
            val segment = RouteSegmentDto(points = valhallaPoints, isRepetition = false, isDeadEndReturn = false)
            onChunk?.invoke(listOf(segment))
            val totalKm = (totalM / 1000.0 * 100.0).roundToLong() / 100.0
            val evaluated = runCatching { evaluateRoute(valhallaPoints, userId = userId) }.getOrNull()
            val allWarnings = approxBoundaryWarning + valhallaWarning
            return if (evaluated != null) {
                val evalSum = evaluated.newCoverageKm + evaluated.repetitionKm
                val scaledNewKm = if (evalSum > 0.0) {
                    (evaluated.newCoverageKm / evalSum * totalKm * 100.0).roundToLong() / 100.0
                } else {
                    totalKm
                }
                val scaledRepeatKm = (max(0.0, totalKm - scaledNewKm) * 100.0).roundToLong() / 100.0
                val scaledRatio = if (totalKm > 0.0) (scaledNewKm / totalKm).coerceIn(0.0, 1.0) else 0.0
                evaluated.copy(
                    totalDistanceKm = totalKm,
                    newCoverageKm = scaledNewKm,
                    repetitionKm = scaledRepeatKm,
                    newCoverageRatio = scaledRatio,
                    cityBoundary = sampledBoundary,
                    points = valhallaPoints,
                    segments = evaluated.segments.ifEmpty { listOf(segment) },
                    streetNames = evaluated.streetNames.ifEmpty { listOf("City perimeter (Valhalla Pedestrian)") },
                    warnings = evaluated.warnings + allWarnings
                )
            } else {
                OptimalRouteDto(
                    totalDistanceKm = totalKm,
                    newCoverageKm = totalKm,
                    repetitionKm = 0.0,
                    newCoverageRatio = 1.0,
                    streetNames = listOf("City perimeter (Valhalla Pedestrian)"),
                    cityBoundary = sampledBoundary,
                    points = valhallaPoints,
                    segments = listOf(segment),
                    warnings = allWarnings
                )
            }
        }
        // Center segment loading on the boundary centroid so large cities don't clip the far edge
        val centerLat = ringNoDup.map { it.lat }.average()
        val centerLon = ringNoDup.map { it.lon }.average()
        val citySegments = loadSegmentsNear(
            lat = centerLat,
            lon = centerLon,
            radiusMeters = 25000.0,
            orderLat = centerLat,
            orderLon = centerLon,
            cityId = cityId,
            maxSegments = 30000,
            borderBufferMeters = 250.0,
            userId = userId
        )
        if (citySegments.isNotEmpty()) {
            val (nodes, adjacency) = buildGraph(citySegments)
            if (adjacency.isNotEmpty() && nodes.isNotEmpty()) {
                // Exclude dead-end nodes (degree < 2) so waypoints snap only to through-roads
                val throughAdjacency = adjacency.filterValues { it.size >= 2 }
                val snapAdjacency = if (throughAdjacency.isNotEmpty()) throughAdjacency else adjacency
                val wpStep = max(1, rotated.size / 40)
                val waypoints = rotated.filterIndexed { idx, _ -> idx % wpStep == 0 || idx == rotated.lastIndex }
                val snappedNodes = waypoints
                    .mapNotNull { wp -> findNearestNode(nodes, snapAdjacency, wp.lat, wp.lon) }
                    .fold(mutableListOf<String>()) { acc, node ->
                        if (acc.isEmpty() || acc.last() != node) acc.add(node)
                        acc
                    }
                val traversedEdges = mutableListOf<GraphEdge>()
                val visitedKeys = mutableSetOf<String>()
                // Advance currentNode only when a connected path is found so the route never has gaps
                var currentNode: String? = snappedNodes.firstOrNull()
                if (currentNode != null) {
                    var activeNode: String = currentNode
                    for (nextNode in snappedNodes.drop(1)) {
                        if (nextNode == activeNode) continue
                        val path = shortestPathEdges(adjacency, activeNode, nextNode, emptySet())
                        if (path.isNotEmpty()) {
                            for (edge in path) {
                                traversedEdges.add(edge)
                                visitedKeys.add(edge.edgeKey)
                            }
                            activeNode = nextNode
                        }
                    }
                    currentNode = activeNode
                }
                if (traversedEdges.isNotEmpty()) {
                    val graphStreetTotalM = citySegments
                        .filter { it.streetName.isNotBlank() }
                        .groupBy { it.streetName }
                        .mapValues { (_, segs) -> segs.sumOf { it.lengthM } }
                    val graphStreetPreCoveredM = citySegments
                        .filter { it.streetName.isNotBlank() }
                        .groupBy { it.streetName }
                        .mapValues { (_, segs) -> segs.sumOf { it.lengthM * it.coveredRatio.coerceIn(0.0, 1.0) } }
                    val lastNode = currentNode?.let { nodes[it] }
                    val result = buildResult(
                        edges = traversedEdges,
                        startPt = TrackPoint(startLat, startLon),
                        explicitEndPt = lastNode?.let { TrackPoint(it.lat, it.lon) },
                        graphStreetTotalM = graphStreetTotalM,
                        graphStreetPreCoveredM = graphStreetPreCoveredM,
                        adjacency = adjacency
                    ).copy(cityBoundary = sampledBoundary, warnings = valhallaWarning)
                    onChunk?.invoke(result.segments)
                    return result
                }
            }
        }

        // Fallback: raw boundary ring when no connected street graph is available
        val step = max(1, rotated.size / 400)
        val sampled = rotated.filterIndexed { idx, _ -> idx % step == 0 || idx == rotated.lastIndex }
        var totalM = 0.0
        for (i in 1 until sampled.size) {
            totalM += haversineMeters(sampled[i - 1].lat, sampled[i - 1].lon, sampled[i].lat, sampled[i].lon)
        }
        val segment = RouteSegmentDto(points = sampled, isRepetition = false, isDeadEndReturn = false)
        onChunk?.invoke(listOf(segment))
        val totalKm = (totalM / 1000.0 * 100.0).roundToLong() / 100.0
        return OptimalRouteDto(
            totalDistanceKm = totalKm,
            newCoverageKm = totalKm,
            repetitionKm = 0.0,
            newCoverageRatio = 1.0,
            streetNames = listOf("City border (Beta)"),
            points = sampled,
            segments = listOf(segment)
        )
    }

    internal fun optimizeFromSegments(
        segments: List<GraphSegment>,
        startLat: Double,
        startLon: Double,
        targetKm: Double,
        endLat: Double? = null,
        endLon: Double? = null,
        variant: Int = 0,
        waypoints: List<TrackPoint> = emptyList(),
        mode: String = "complete",
        targetStreets: Int? = null,
        learnedWeights: LearnedWeights? = null,
        onChunk: ((List<RouteSegmentDto>) -> Unit)? = null,
        isCancelled: (() -> Boolean)? = null
    ): OptimalRouteDto {
        if (segments.isEmpty()) {
            return OptimalRouteDto(
                totalDistanceKm = 0.0,
                newCoverageKm = 0.0,
                repetitionKm = 0.0,
                newCoverageRatio = 0.0,
                streetNames = emptyList(),
                points = emptyList()
            )
        }

        val (nodes, adjacency) = buildGraph(segments)
        val startKey = findNearestNode(nodes, adjacency, startLat, startLon)
            ?: return OptimalRouteDto(
                totalDistanceKm = 0.0,
                newCoverageKm = 0.0,
                repetitionKm = 0.0,
                newCoverageRatio = 0.0,
                streetNames = emptyList(),
                points = emptyList()
            )

        val hasExplicitEnd = endLat != null && endLon != null
        val targetKey = if (endLat != null && endLon != null) {
            findNearestNode(nodes, adjacency, endLat, endLon) ?: startKey
        } else {
            startKey
        }

        val targetM = targetKm * 1000.0
        val maxBudgetM = if (hasExplicitEnd) targetM * 1.05 else targetM

        // Precompute O(1)-lookup shortest distances to targetKey once instead of running Dijkstra per step
        val distToTarget = if (hasExplicitEnd) {
            computeAllShortestDistances(adjacency, targetKey)
        } else {
            emptyMap()
        }

        val traversedEdges = mutableListOf<GraphEdge>()
        val visitedEdgeKeys = mutableSetOf<String>()
        var currentKey = startKey
        var currentDistM = 0.0
        var lastEdgeKey: String? = null
        var lastStreetName: String? = null

        val strategy = RouteModeStrategies.resolve(mode)
        val normalizedMode = strategy.modeKey
        val isCompleteNMode = strategy.isCompleteNLike
        val isCompleteCityMode = normalizedMode == "complete_city"
        val requestedStreets = (targetStreets ?: 5).coerceIn(1, 5000)
        val isLocalMode = normalizedMode == "local"
        var localRingM = 200.0
        val rng = if (variant > 0) java.util.Random(variant.toLong() * 31L) else null
        var valhallaRoutedJumps = 0
        var unreachableIslands = 0
        var valhallaAvailable: Boolean? = if (isCompleteCityMode && valhallaMapMatchingService != null) null else false

        val completedStreetSet = mutableSetOf<String>()
        val streetTotalUncovered = mutableMapOf<String, Double>()
        val streetWalkedUncovered = mutableMapOf<String, Double>()
        val streetGraphTotalM = mutableMapOf<String, Double>()
        val streetGraphPreCoveredM = mutableMapOf<String, Double>()
        var longStreetThreshold = 800.0
        for (edgeList in adjacency.values) {
            for (edge in edgeList) {
                // Adjacency stores both directions; count each undirected edge once
                if (edge.from > edge.to || edge.streetName.isBlank()) continue
                val unc = edge.uncoveredLengthM
                val cov = edge.lengthM - unc
                streetGraphTotalM[edge.streetName] = (streetGraphTotalM[edge.streetName] ?: 0.0) + edge.lengthM
                streetGraphPreCoveredM[edge.streetName] = (streetGraphPreCoveredM[edge.streetName] ?: 0.0) + cov
                if (unc > 0.0) {
                    streetTotalUncovered[edge.streetName] = (streetTotalUncovered[edge.streetName] ?: 0.0) + unc
                }
            }
        }
        if (isCompleteNMode && streetTotalUncovered.isNotEmpty()) {
            val sorted = streetTotalUncovered.values.sorted()
            val median = sorted[sorted.size / 2]
            longStreetThreshold = max(300.0, median * 1.5)
        }

        val streamBuffer = if (onChunk != null) mutableListOf<RouteSegmentDto>() else null
        fun flushStreamBuffer(force: Boolean = false) {
            if (onChunk == null || streamBuffer == null || streamBuffer.isEmpty()) return
            if (force || streamBuffer.size >= 50) {
                onChunk(streamBuffer.toList())
                streamBuffer.clear()
            }
        }

        // Fast path: Frederickson (1979) / Edmonds-Johnson (1973) Rural Postman Problem solver
        // for complete_city and complete_radius (when no waypoints, default variant, no learning exploration).
        // Uses ONLY real walkable graph edges (plus Valhalla pedestrian paths for disconnected islands).
        if ((normalizedMode == "complete_city" || normalizedMode == "complete_radius") &&
            waypoints.isEmpty() &&
            variant == 0 &&
            learnedWeights == null &&
            isCancelled?.invoke() != true
        ) {
            val requiredKeys = HashSet<String>()
            for (edgeList in adjacency.values) {
                for (edge in edgeList) {
                    if (edge.coveredRatio < 0.995 && edge.uncoveredLengthM > 0.0) {
                        requiredKeys.add(edge.edgeKey)
                    }
                }
            }
            if (requiredKeys.isNotEmpty()) {
                val rppEdges = mutableListOf<GraphEdge>()
                val coveredReqKeys = HashSet<String>()
                var activeStart = startKey
                val rppTarget = if (hasExplicitEnd) targetKey else null
                var valhallaJumps = 0
                var unreachableIslands = 0
                var valhallaAvail: Boolean? = if (normalizedMode == "complete_city" && valhallaMapMatchingService != null) null else false

                while (isCancelled?.invoke() != true) {
                    val remaining = requiredKeys - coveredReqKeys
                    if (remaining.isEmpty()) break
                    val componentTour = RuralPostmanSolver.solve(
                        adjacency = adjacency,
                        startKey = activeStart,
                        targetKey = if (rppTarget != null && remaining.size == requiredKeys.size) rppTarget else null,
                        requiredEdgeKeys = remaining,
                        isCancelled = isCancelled
                    )
                    if (componentTour.isNotEmpty()) {
                        for (edge in componentTour) {
                            rppEdges.add(edge)
                            if (edge.edgeKey in requiredKeys) coveredReqKeys.add(edge.edgeKey)
                            if (streamBuffer != null && edge.points.size >= 2) {
                                val isRep = edge.coveredRatio >= 0.995 || rppEdges.count { it.edgeKey == edge.edgeKey } > 1
                                streamBuffer.add(RouteSegmentDto(edge.points, isRep))
                                flushStreamBuffer(force = false)
                            }
                        }
                        activeStart = componentTour.last().to
                    }
                    if (normalizedMode != "complete_city") break
                    val stillRemaining = requiredKeys - coveredReqKeys
                    if (stillRemaining.isEmpty()) break
                    val curNode = nodes[activeStart] ?: break
                    var bestIslandKey: String? = null
                    var bestIslandDist = Double.POSITIVE_INFINITY
                    for ((u, eList) in adjacency) {
                        if (u == activeStart) continue
                        if (eList.none { it.edgeKey in stillRemaining }) continue
                        val tNode = nodes[u] ?: continue
                        val d = haversineMeters(curNode.lat, curNode.lon, tNode.lat, tNode.lon)
                        if (d < bestIslandDist) {
                            bestIslandDist = d
                            bestIslandKey = u
                        }
                    }
                    val destKey = bestIslandKey ?: break
                    val destNode = nodes[destKey] ?: break
                    val curPt = TrackPoint(curNode.lat, curNode.lon)
                    val destPt = TrackPoint(destNode.lat, destNode.lon)
                    if (valhallaAvail == null) {
                        valhallaAvail = runCatching {
                            valhallaMapMatchingService?.hasTilesAt(curPt.lat, curPt.lon) == true
                        }.getOrDefault(false)
                    }
                    val routed = if (valhallaAvail == true) {
                        runCatching { valhallaMapMatchingService?.routePedestrian(listOf(curPt, destPt)) }.getOrNull()
                    } else null
                    if (routed == null || routed.size < 2) {
                        unreachableIslands++
                        break
                    }
                    val connector = GraphEdge(
                        segmentId = -1L - valhallaJumps,
                        streetName = "",
                        from = activeStart,
                        to = destKey,
                        lengthM = polylineLengthMeters(routed),
                        coveredRatio = 1.0,
                        points = routed,
                        highway = "footway"
                    )
                    valhallaJumps++
                    rppEdges.add(connector)
                    if (streamBuffer != null) {
                        streamBuffer.add(RouteSegmentDto(routed, isRepetition = true))
                        flushStreamBuffer(force = false)
                    }
                    activeStart = destKey
                }

                if (rppEdges.isNotEmpty()) {
                    flushStreamBuffer(force = true)
                    val startPt = TrackPoint(startLat, startLon)
                    val explicitEndPt = if (endLat != null && endLon != null) TrackPoint(endLat, endLon) else null
                    val built = buildResult(
                        edges = rppEdges,
                        startPt = startPt,
                        explicitEndPt = explicitEndPt,
                        graphStreetTotalM = streetGraphTotalM,
                        graphStreetPreCoveredM = streetGraphPreCoveredM,
                        adjacency = adjacency
                    )
                    val extraWarnings = buildList {
                        if (valhallaJumps > 0) {
                            add("Routed $valhallaJumps disconnected street island(s) via Valhalla pedestrian paths.")
                        }
                        if (unreachableIslands > 0) {
                            add("Skipped disconnected street island(s) because no walkable path was available (Valhalla unavailable or missing route). No straight-line links were drawn.")
                        }
                    }
                    return if (extraWarnings.isNotEmpty()) built.copy(warnings = built.warnings + extraWarnings) else built
                }
            }
        }

        fun recordEdge(edge: GraphEdge, updateLocalRing: Boolean = false) {
            val key = edge.edgeKey
            val isFirstVisit = visitedEdgeKeys.add(key)
            val isRepetition = !isFirstVisit || edge.coveredRatio >= 0.9
            traversedEdges.add(edge)
            currentDistM += edge.lengthM
            lastEdgeKey = key
            lastStreetName = edge.streetName
            currentKey = edge.to
            if (isFirstVisit && edge.uncoveredLengthM > 0.0 && edge.streetName.isNotBlank()) {
                val sName = edge.streetName
                val acc = (streetWalkedUncovered[sName] ?: 0.0) + edge.uncoveredLengthM
                streetWalkedUncovered[sName] = acc
                val totalM = streetGraphTotalM[sName] ?: 0.0
                val preCoveredM = streetGraphPreCoveredM[sName] ?: 0.0
                if (totalM > 0.0 && preCoveredM / totalM < 0.995 && (preCoveredM + acc) >= totalM * 0.9) {
                    completedStreetSet.add(sName)
                }
            }
            if (updateLocalRing && isLocalMode && edge.points.isNotEmpty()) {
                val pt = edge.points.last()
                val d = haversineMeters(startLat, startLon, pt.lat, pt.lon)
                if (d > localRingM) localRingM = d + 100.0
            }
            if (streamBuffer != null && edge.points.size >= 2) {
                streamBuffer.add(RouteSegmentDto(edge.points, isRepetition))
                flushStreamBuffer(force = false)
            }
        }

        // Phase 0: Visit requested intermediate waypoints in order
        for (wp in waypoints) {
            if (isCancelled?.invoke() == true) break
            val wpKey = findNearestNode(nodes, adjacency, wp.lat, wp.lon) ?: continue
            if (wpKey == currentKey) continue
            val leg = shortestPathEdges(adjacency, currentKey, wpKey, visitedEdgeKeys)
            for (edge in leg) {
                if (isCancelled?.invoke() == true) break
                recordEdge(edge)
            }
        }

        // Phase 1: Explore high-reward (unwalked) edges while keeping enough budget to reach targetKey
        val minRequiredM = if (hasExplicitEnd) {
            currentDistM + (distToTarget[currentKey] ?: 0.0)
        } else {
            0.0
        }
        val effectiveMaxBudgetM = if (isCompleteNMode) {
            Double.POSITIVE_INFINITY
        } else if (hasExplicitEnd && minRequiredM > maxBudgetM) {
            minRequiredM * 1.02
        } else {
            maxBudgetM
        }
        val dStartCache = HashMap<String, Double>()
        val maxSteps = when {
            isCompleteCityMode -> maxOf(5000, segments.size * 6)
            isCompleteNMode -> maxOf(1500, requestedStreets * 80)
            else -> 1500
        }
        val maxStepsSinceNewWork = if (isCompleteCityMode) 5000 else if (isCompleteNMode) 1000 else 120
        val seenBridgeKeys = HashSet<String>()
        var stepsSinceNewWork = 0
        var lastTotalUncovered = 0.0

        fun jumpToNearestDisconnectedUncovered(): Boolean {
            if (!isCompleteCityMode) return false
            val curNode = nodes[currentKey] ?: return false
            var bestNodeKey: String? = null
            var bestEdge: GraphEdge? = null
            var bestDist = Double.POSITIVE_INFINITY
            for ((u, edges) in adjacency) {
                if (u == currentKey) continue
                val hasUncovered = edges.any { e -> e.edgeKey !in visitedEdgeKeys && e.uncoveredLengthM > 0.0 && e.coveredRatio < 0.995 }
                if (!hasUncovered) continue
                val targetNode = nodes[u] ?: continue
                val d = haversineMeters(curNode.lat, curNode.lon, targetNode.lat, targetNode.lon)
                if (d < bestDist) {
                    bestDist = d
                    bestNodeKey = u
                    bestEdge = edges.first { e -> e.edgeKey !in visitedEdgeKeys && e.uncoveredLengthM > 0.0 && e.coveredRatio < 0.995 }
                }
            }
            val destKey = bestNodeKey ?: return false
            val destNode = nodes[destKey] ?: return false
            val firstEdge = bestEdge ?: return false
            val curPt = TrackPoint(curNode.lat, curNode.lon)
            val destPt = TrackPoint(destNode.lat, destNode.lon)
            if (valhallaAvailable == null) {
                valhallaAvailable = runCatching {
                    valhallaMapMatchingService?.hasTilesAt(curPt.lat, curPt.lon) == true
                }.getOrDefault(false)
            }
            val routedPoints = if (valhallaAvailable == true) {
                runCatching {
                    valhallaMapMatchingService?.routePedestrian(listOf(curPt, destPt))
                }.getOrNull()
            } else null
            if (routedPoints == null || routedPoints.size < 2) {
                // Never draw an unwalkable straight-line connector across rivers or buildings.
                unreachableIslands++
                return false
            }
            val connectorEdge = GraphEdge(
                segmentId = -1L - valhallaRoutedJumps,
                streetName = "",
                from = currentKey,
                to = destKey,
                lengthM = polylineLengthMeters(routedPoints),
                coveredRatio = 1.0,
                points = routedPoints,
                highway = "footway"
            )
            valhallaRoutedJumps++
            recordEdge(connectorEdge)
            recordEdge(firstEdge)
            return true
        }
        for (step in 0 until maxSteps) {
            if (isCancelled?.invoke() == true) break
            val candidates = adjacency[currentKey].orEmpty()
            if (candidates.isEmpty()) break

            var bestEdge: GraphEdge? = null
            var bestScore = Double.NEGATIVE_INFINITY

            for (edge in candidates) {
                val nextDist = currentDistM + edge.lengthM
                if (nextDist > effectiveMaxBudgetM) continue

                val returnDist = if (hasExplicitEnd) {
                    distToTarget[edge.to] ?: Double.POSITIVE_INFINITY
                } else {
                    0.0
                }
                if (returnDist.isInfinite() || nextDist + returnDist > effectiveMaxBudgetM) continue

                val edgeKey = edge.edgeKey
                // Prefer unvisited edges with high uncovered length; adapt weights to requested mode
                val alreadyInRoute = edgeKey in visitedEdgeKeys
                val isImmediateUTurn = edgeKey == lastEdgeKey
                val isDeadEnd = (adjacency[edge.to]?.size ?: 0) <= 1 && edge.to != targetKey
                val dStart = if (isLocalMode || isCompleteNMode) {
                    dStartCache.getOrPut(edgeKey) {
                        val midPt = if (edge.points.isNotEmpty()) edge.points[edge.points.size / 2] else null
                        if (midPt != null) haversineMeters(startLat, startLon, midPt.lat, midPt.lon) else 0.0
                    }
                } else 0.0
                val sName = edge.streetName
                val totalM = streetGraphTotalM[sName] ?: 0.0
                val preCov = streetGraphPreCoveredM[sName] ?: 0.0
                val walkedUnc = streetWalkedUncovered[sName] ?: 0.0
                val streetCurRatio = if (totalM > 0.0) ((preCov + walkedUnc) / totalM).coerceIn(0.0, 1.0) else 0.0
                val streetRemUnc = (totalM - preCov - walkedUnc).coerceAtLeast(0.0)
                val score = strategy.scoreEdge(
                    EdgeScoringContext(
                        edge = edge,
                        dStart = dStart,
                        localRingM = localRingM,
                        alreadyInRoute = alreadyInRoute,
                        lastStreetName = lastStreetName,
                        currentDistM = currentDistM,
                        nextDist = nextDist,
                        effectiveMaxBudgetM = effectiveMaxBudgetM,
                        hasExplicitEnd = hasExplicitEnd,
                        currentKey = currentKey,
                        startKey = startKey,
                        returnDist = returnDist,
                        distToTarget = distToTarget,
                        streetTotalUncovered = streetTotalUncovered,
                        longStreetThreshold = longStreetThreshold,
                        rng = rng,
                        edgeIsDeadEnd = isDeadEnd,
                        isImmediateUTurn = isImmediateUTurn,
                        // Bound variant jitter (max 3.5x instead of 31x) so diversification never overwhelms penalties
                        jitterScale = if (variant > 0) 1.0 + variant.coerceAtMost(5) * 0.5 else 1.0,
                        streetRemainingUncoveredM = streetRemUnc,
                        streetCurrentRatio = streetCurRatio,
                        learnedWeights = learnedWeights
                    )
                )
                if (score > bestScore) {
                    bestScore = score
                    bestEdge = edge
                }
            }

            if (bestEdge == null) break
            if (strategy.isGoalReached(currentDistM, targetM, hasExplicitEnd, currentKey, targetKey, bestScore, completedStreetSet.size, requestedStreets)) {
                break
            }

            if (bestScore <= 0.0 || (bestEdge.edgeKey in visitedEdgeKeys && bestEdge.edgeKey == lastEdgeKey)) {
                val bridge = shortestPathToNearestUncovered(
                    adjacency = adjacency,
                    fromKey = currentKey,
                    startLat = startLat,
                    startLon = startLon,
                    preferCloseToStart = strategy.preferCloseToStart,
                    hasExplicitEnd = hasExplicitEnd,
                    distToTarget = distToTarget,
                    visitedEdgeKeys = visitedEdgeKeys,
                    remainingBudgetM = effectiveMaxBudgetM - currentDistM,
                    repetitionMultiplier = strategy.bridgeRepetitionMultiplier,
                    partialCoveredMultiplier = strategy.bridgePartialCoveredMultiplier,
                    startBiasMultiplier = strategy.bridgeStartBiasMultiplier
                )
                if (bridge.isEmpty()) {
                    if (jumpToNearestDisconnectedUncovered()) {
                        stepsSinceNewWork = 0
                        lastTotalUncovered = streetWalkedUncovered.values.sum()
                        continue
                    }
                    break
                }
                val bridgeKey = bridge.joinToString("->") { it.edgeKey }
                if (!isCompleteCityMode && !seenBridgeKeys.add(bridgeKey)) break
                for (edge in bridge) {
                    if (isCancelled?.invoke() == true) break
                    recordEdge(edge, updateLocalRing = true)
                }
                val curTotalUncovered = streetWalkedUncovered.values.sum()
                if (curTotalUncovered > lastTotalUncovered + 0.1) {
                    lastTotalUncovered = curTotalUncovered
                    stepsSinceNewWork = 0
                } else {
                    stepsSinceNewWork += bridge.size
                    if (stepsSinceNewWork >= maxStepsSinceNewWork) {
                        if (jumpToNearestDisconnectedUncovered()) {
                            stepsSinceNewWork = 0
                            lastTotalUncovered = streetWalkedUncovered.values.sum()
                            continue
                        }
                        break
                    }
                }
                continue
            }

            recordEdge(bestEdge)
            if (isLocalMode) {
                // Smoothly expand localRingM once no unvisited uncovered edges remain inside the current ring
                val hasWorkInRing = adjacency.any { (_, edges) ->
                    edges.any { e ->
                        e.edgeKey !in visitedEdgeKeys &&
                            e.uncoveredLengthM > 0.0 &&
                            e.coveredRatio < 0.9 &&
                            (dStartCache[e.edgeKey] ?: run {
                                val mid = e.points.getOrNull(e.points.size / 2)
                                if (mid != null) haversineMeters(startLat, startLon, mid.lat, mid.lon) else Double.POSITIVE_INFINITY
                            }) <= localRingM
                    }
                }
                if (!hasWorkInRing) {
                    var nearestUncDist = Double.POSITIVE_INFINITY
                    for (edges in adjacency.values) {
                        for (e in edges) {
                            if (e.edgeKey in visitedEdgeKeys || e.uncoveredLengthM <= 0.0 || e.coveredRatio >= 0.9) continue
                            val mid = e.points.getOrNull(e.points.size / 2) ?: continue
                            val d = haversineMeters(startLat, startLon, mid.lat, mid.lon)
                            if (d < nearestUncDist) nearestUncDist = d
                        }
                    }
                    if (nearestUncDist.isFinite() && nearestUncDist > localRingM) {
                        localRingM = nearestUncDist + 100.0
                    }
                }
            }
            val curTotalUncovered = streetWalkedUncovered.values.sum()
            if (curTotalUncovered > lastTotalUncovered + 0.1) {
                lastTotalUncovered = curTotalUncovered
                stepsSinceNewWork = 0
            } else {
                stepsSinceNewWork++
                if (stepsSinceNewWork >= maxStepsSinceNewWork) break
            }
        }

        // Phase 2: Route back to targetKey only when explicit end is declared
        if (hasExplicitEnd && currentKey != targetKey && isCancelled?.invoke() != true) {
            val returnPath = shortestPathEdges(adjacency, currentKey, targetKey, visitedEdgeKeys)
            for (edge in returnPath) {
                if (isCancelled?.invoke() == true) break
                recordEdge(edge)
            }
        }

        val startPt = TrackPoint(startLat, startLon)
        if (traversedEdges.isEmpty() && hasExplicitEnd && isCancelled?.invoke() != true) {
            for (edge in shortestPathEdges(adjacency, startKey, targetKey, visitedEdgeKeys)) {
                recordEdge(edge)
            }
        }
        flushStreamBuffer(force = true)
        val explicitEndPt = if (endLat != null && endLon != null) TrackPoint(endLat, endLon) else null
        val greedyResult = buildResult(
            edges = traversedEdges,
            startPt = startPt,
            explicitEndPt = explicitEndPt,
            graphStreetTotalM = streetGraphTotalM,
            graphStreetPreCoveredM = streetGraphPreCoveredM,
            adjacency = adjacency
        )
        // For complete_n (no waypoints, default variant), optimize the selected N-street edge subset
        // with RuralPostmanSolver and keep whichever real-path tour has strictly shorter total distance.
        val built = if (normalizedMode == "complete_n" &&
            waypoints.isEmpty() &&
            variant == 0 &&
            learnedWeights == null &&
            traversedEdges.isNotEmpty() &&
            isCancelled?.invoke() != true
        ) {
            val selectedReqKeys = traversedEdges
                .filter { it.coveredRatio < 0.995 && it.uncoveredLengthM > 0.0 }
                .map { it.edgeKey }
                .toSet()
            val rppCandidateEdges = RuralPostmanSolver.solve(
                adjacency = adjacency,
                startKey = startKey,
                targetKey = if (hasExplicitEnd) targetKey else null,
                requiredEdgeKeys = selectedReqKeys,
                isCancelled = isCancelled
            )
            if (rppCandidateEdges.isNotEmpty()) {
                val rppResult = buildResult(
                    edges = rppCandidateEdges,
                    startPt = startPt,
                    explicitEndPt = explicitEndPt,
                    graphStreetTotalM = streetGraphTotalM,
                    graphStreetPreCoveredM = streetGraphPreCoveredM,
                    adjacency = adjacency
                )
                if (rppResult.completedStreets.size >= greedyResult.completedStreets.size &&
                    rppResult.totalDistanceKm + 0.01 < greedyResult.totalDistanceKm
                ) {
                    rppResult
                } else {
                    greedyResult
                }
            } else {
                greedyResult
            }
        } else {
            greedyResult
        }
        val extraWarnings = buildList {
            if (valhallaRoutedJumps > 0) {
                add("Routed $valhallaRoutedJumps disconnected street island(s) via Valhalla pedestrian paths.")
            }
            if (unreachableIslands > 0) {
                add("Skipped disconnected street island(s) because no walkable path was available (Valhalla unavailable or missing route). No straight-line links were drawn.")
            }
        }
        return if (extraWarnings.isNotEmpty()) {
            built.copy(warnings = built.warnings + extraWarnings)
        } else {
            built
        }
    }

    private fun buildResult(
        edges: List<GraphEdge>,
        startPt: TrackPoint? = null,
        explicitEndPt: TrackPoint? = null,
        graphStreetTotalM: Map<String, Double> = emptyMap(),
        graphStreetPreCoveredM: Map<String, Double> = emptyMap(),
        adjacency: Map<String, List<GraphEdge>> = emptyMap()
    ): OptimalRouteDto {
        if (edges.isEmpty()) {
            return OptimalRouteDto(
                totalDistanceKm = 0.0,
                newCoverageKm = 0.0,
                repetitionKm = 0.0,
                newCoverageRatio = 0.0,
                streetNames = emptyList(),
                points = emptyList()
            )
        }

        val seenEdges = mutableSetOf<String>()
        var totalM = 0.0
        var newM = 0.0
        var repM = 0.0
        var deadEndReturnM = 0.0
        val streetCenters = mutableMapOf<String, TrackPoint>()
        val streetPolylines = mutableMapOf<String, MutableList<List<TrackPoint>>>()
        val streetNames = mutableListOf<String>()
        val seenStreets = mutableSetOf<String>()
        val streetWalkedUncoveredM = mutableMapOf<String, Double>()
        val streetVisitedCoveredM = mutableMapOf<String, Double>()
        val streetVisitedTotalM = mutableMapOf<String, Double>()
        val routeSegments = mutableListOf<RouteSegmentDto>()
        val points = mutableListOf<TrackPoint>()
        val roadTypeMeters = mutableMapOf<String, Double>()
        val deadEndEdgeKeys = findDeadEndEdgeKeys(adjacency)

        for (edge in edges) {
            totalM += edge.lengthM
            val hw = edge.highway?.trim()?.lowercase()?.takeIf { it.isNotEmpty() } ?: "unclassified"
            roadTypeMeters[hw] = (roadTypeMeters[hw] ?: 0.0) + edge.lengthM
            val isFirstVisit = seenEdges.add(edge.edgeKey)
            val isDeadEndReturn = !isFirstVisit && edge.coveredRatio < 0.9 && edge.edgeKey in deadEndEdgeKeys
            val isRepetition = if (isDeadEndReturn) false else (!isFirstVisit || edge.coveredRatio >= 0.9)
            if (edge.points.size >= 2) {
                routeSegments.add(RouteSegmentDto(edge.points, isRepetition, isDeadEndReturn))
            }

            if (isFirstVisit) {
                val uncovered = edge.uncoveredLengthM
                val covered = edge.lengthM - uncovered
                newM += uncovered
                repM += covered
                if (edge.streetName.isNotBlank()) {
                    streetVisitedCoveredM[edge.streetName] = (streetVisitedCoveredM[edge.streetName] ?: 0.0) + covered
                    streetVisitedTotalM[edge.streetName] = (streetVisitedTotalM[edge.streetName] ?: 0.0) + edge.lengthM
                    if (uncovered > 0.0) {
                        streetWalkedUncoveredM[edge.streetName] = (streetWalkedUncoveredM[edge.streetName] ?: 0.0) + uncovered
                    }
                }
            } else if (isDeadEndReturn) {
                deadEndReturnM += edge.lengthM
            } else {
                repM += edge.lengthM
            }

            if (edge.streetName.isNotBlank() && seenStreets.add(edge.streetName)) {
                streetNames.add(edge.streetName)
            }
            if (edge.streetName.isNotBlank() && edge.points.isNotEmpty()) {
                streetCenters.putIfAbsent(edge.streetName, edge.points[edge.points.size / 2])
                streetPolylines.getOrPut(edge.streetName) { mutableListOf() }.add(edge.points)
            }

            if (points.isEmpty()) {
                points.addAll(edge.points)
            } else if (edge.points.isNotEmpty()) {
                points.addAll(edge.points.drop(1))
            }
        }

        if (startPt != null && points.isNotEmpty()) {
            val d = haversineMeters(startPt.lat, startPt.lon, points.first().lat, points.first().lon)
            if (d > 15.0) {
                val connector = listOf(startPt, points.first())
                routeSegments.add(0, RouteSegmentDto(connector, isRepetition = true))
                points.add(0, startPt)
                totalM += d
                repM += d
            }
        }
        if (explicitEndPt != null && points.isNotEmpty()) {
            val d = haversineMeters(explicitEndPt.lat, explicitEndPt.lon, points.last().lat, points.last().lon)
            if (d > 15.0) {
                val connector = listOf(points.last(), explicitEndPt)
                routeSegments.add(RouteSegmentDto(connector, isRepetition = true))
                points.add(explicitEndPt)
                totalM += d
                repM += d
            }
        }

        val completedStreets = mutableListOf<String>()
        val progressedStreets = mutableListOf<String>()
        val progressedStreetDetails = mutableListOf<StreetProgressDto>()
        for (name in streetNames) {
            val newlyWalked = streetWalkedUncoveredM[name] ?: 0.0
            if (newlyWalked <= 0.0) continue
            val total = graphStreetTotalM[name] ?: streetVisitedTotalM[name] ?: 0.0
            val preCovered = graphStreetPreCoveredM[name] ?: streetVisitedCoveredM[name] ?: 0.0
            if (total > 0.0 && preCovered / total >= 0.995) continue
            val afterCovered = (preCovered + newlyWalked).coerceAtMost(total)
            if (total > 0.0 && afterCovered / total >= 0.9) {
                completedStreets.add(name)
            } else {
                progressedStreets.add(name)
                val beforePct = if (total > 0.0) ((preCovered / total) * 100.0).roundToLong().toInt().coerceIn(0, 99) else 0
                val afterPct = if (total > 0.0) ((afterCovered / total) * 100.0).roundToLong().toInt().coerceIn(beforePct, 100) else 100
                progressedStreetDetails.add(StreetProgressDto(name, beforePct, afterPct))
            }
        }

        val totalKm = totalM / 1000.0
        val newKm = newM / 1000.0
        val repKm = repM / 1000.0
        val deadEndKm = deadEndReturnM / 1000.0
        val ratio = if (totalM > 0) (newM / totalM).coerceIn(0.0, 1.0) else 0.0

        return OptimalRouteDto(
            totalDistanceKm = (totalKm * 100.0).roundToLong() / 100.0,
            newCoverageKm = (newKm * 100.0).roundToLong() / 100.0,
            repetitionKm = (repKm * 100.0).roundToLong() / 100.0,
            deadEndReturnKm = (deadEndKm * 100.0).roundToLong() / 100.0,
            newCoverageRatio = (ratio * 1000.0).roundToLong() / 1000.0,
            streetNames = streetNames,
            completedStreets = completedStreets,
            progressedStreets = progressedStreets,
            progressedStreetDetails = progressedStreetDetails,
            segments = routeSegments,
            streetCenters = streetCenters,
            streetPolylines = streetPolylines,
            roadTypeBreakdown = buildRoadTypeBreakdown(roadTypeMeters),
            points = points
        )
    }

    fun evaluateRoute(points: List<TrackPoint>, userId: Long = 1L): OptimalRouteDto {
        if (points.size < 2) {
            return OptimalRouteDto(
                totalDistanceKm = 0.0,
                newCoverageKm = 0.0,
                repetitionKm = 0.0,
                newCoverageRatio = 0.0,
                streetNames = emptyList(),
                points = points
            )
        }

        var totalM = 0.0
        for (i in 0 until points.size - 1) {
            totalM += haversineMeters(points[i].lat, points[i].lon, points[i + 1].lat, points[i + 1].lon)
        }

        val lineWkt = "LINESTRING(${points.joinToString(",") { "${it.lon} ${it.lat}" }})"
        val sql = """
            SELECT
                s.name,
                s.highway,
                ss.length_m,
                COALESCE(sc.covered_ratio, 0.0) AS covered_ratio,
                ST_AsGeoJSON(ss.geom) AS geojson
            FROM street_segments ss
            JOIN streets s ON s.id = ss.street_id
            LEFT JOIN street_coverage sc ON sc.segment_id = ss.id AND sc.user_id = ?
            WHERE ss.geom && ST_Expand(ST_GeomFromText(?, 4326), 0.0003)
              AND ST_DWithin(ss.geom, ST_GeomFromText(?, 4326), 0.00025)
        """.trimIndent()

        var newM = 0.0
        var repM = 0.0
        val streetCenters = mutableMapOf<String, TrackPoint>()
        val streetPolylines = mutableMapOf<String, MutableList<List<TrackPoint>>>()
        val streetNames = mutableListOf<String>()
        val seenStreets = mutableSetOf<String>()
        val streetUncoveredM = mutableMapOf<String, Double>()
        val streetTotalM = mutableMapOf<String, Double>()
        val roadTypeMeters = mutableMapOf<String, Double>()

        jdbcTemplate.query(sql, { rs ->
            val name = rs.getString("name") ?: ""
            val highway = rs.getString("highway")?.trim()?.lowercase()?.takeIf { it.isNotEmpty() } ?: "unclassified"
            val lengthM = rs.getDouble("length_m")
            roadTypeMeters[highway] = (roadTypeMeters[highway] ?: 0.0) + lengthM
            val coveredRatio = rs.getDouble("covered_ratio").coerceIn(0.0, 1.0)
            val uncovered = lengthM * (1.0 - coveredRatio)
            newM += uncovered
            repM += (lengthM - uncovered)
            if (name.isNotBlank()) {
                if (seenStreets.add(name)) streetNames.add(name)
                val pts = parseLineStringGeoJson(rs.getString("geojson"))
                if (pts.isNotEmpty()) {
                    streetCenters.putIfAbsent(name, pts[pts.size / 2])
                    if (pts.size >= 2) {
                        streetPolylines.getOrPut(name) { mutableListOf() }.add(pts)
                    }
                }
                if (uncovered > 0.0) {
                    streetUncoveredM[name] = (streetUncoveredM[name] ?: 0.0) + uncovered
                    streetTotalM[name] = (streetTotalM[name] ?: 0.0) + lengthM
                }
            }
        }, userId, lineWkt, lineWkt)

        val completedStreets = mutableListOf<String>()
        val progressedStreets = mutableListOf<String>()
        for (name in streetNames) {
            val uncovered = streetUncoveredM[name] ?: 0.0
            if (uncovered <= 0.0) continue
            val total = streetTotalM[name] ?: 0.0
            if (total > 0.0 && uncovered / total >= 0.9) {
                completedStreets.add(name)
            } else {
                progressedStreets.add(name)
            }
        }

        val totalKm = totalM / 1000.0
        val newKm = newM / 1000.0
        val repKm = repM / 1000.0
        val ratio = if (totalM > 0) (newM / totalM).coerceIn(0.0, 1.0) else 0.0

        return OptimalRouteDto(
            totalDistanceKm = (totalKm * 100.0).roundToLong() / 100.0,
            newCoverageKm = (newKm * 100.0).roundToLong() / 100.0,
            repetitionKm = (repKm * 100.0).roundToLong() / 100.0,
            newCoverageRatio = (ratio * 1000.0).roundToLong() / 1000.0,
            streetNames = streetNames,
            completedStreets = completedStreets,
            progressedStreets = progressedStreets,
            streetCenters = streetCenters,
            streetPolylines = streetPolylines,
            roadTypeBreakdown = buildRoadTypeBreakdown(roadTypeMeters),
            points = points
        )
    }

    internal fun buildRoadTypeBreakdown(metersByType: Map<String, Double>): List<RoadTypeBreakdownDto> {
        val total = metersByType.values.sum()
        if (total <= 0.0) return emptyList()
        return metersByType.entries
            .filter { it.value > 0.0 }
            .sortedByDescending { it.value }
            .take(8)
            .map { (type, meters) ->
                RoadTypeBreakdownDto(
                    roadType = type,
                    lengthKm = ((meters / 1000.0) * 100.0).roundToLong() / 100.0,
                    pct = ((meters / total) * 100.0).roundToLong().toInt().coerceIn(0, 100)
                )
            }
    }

    fun findNearestCityName(lat: Double, lon: Double): String? {
        val sql = """
            SELECT name FROM cities
            WHERE boundary IS NOT NULL
              AND ST_Contains(boundary, ST_SetSRID(ST_MakePoint(?, ?), 4326))
            LIMIT 1
        """.trimIndent()
        return jdbcTemplate.query(sql, { rs, _ -> rs.getString("name") }, lon, lat).firstOrNull()
    }

    fun toGpx(route: OptimalRouteDto): String {
        val sb = StringBuilder()
        sb.appendLine("""<?xml version="1.0" encoding="UTF-8"?>""")
        sb.appendLine("""<gpx version="1.1" creator="Streets Tracker" xmlns="http://www.topografix.com/GPX/1/1">""")
        sb.appendLine("""  <trk>""")
        sb.appendLine("""    <name>Streets Tracker Optimized Route (${route.totalDistanceKm} km)</name>""")
        sb.appendLine("""    <trkseg>""")
        for (pt in route.points) {
            sb.appendLine("""      <trkpt lat="${pt.lat}" lon="${pt.lon}"/>""")
        }
        sb.appendLine("""    </trkseg>""")
        sb.appendLine("""  </trk>""")
        sb.appendLine("""</gpx>""")
        return sb.toString()
    }

    private fun buildGraph(segments: List<GraphSegment>): Pair<Map<String, GraphNode>, Map<String, List<GraphEdge>>> {
        val nodes = mutableMapOf<String, GraphNode>()
        val adjacency = mutableMapOf<String, MutableList<GraphEdge>>()

        // 1. Count distinct segments touching each vertex so we split segments at intermediate intersections
        val vertexCounts = HashMap<String, Int>()
        for (seg in segments) {
            if (seg.points.size < 2) continue
            val seenInSeg = HashSet<String>()
            for (pt in seg.points) {
                val k = nodeKey(pt.lat, pt.lon)
                if (seenInSeg.add(k)) {
                    vertexCounts[k] = (vertexCounts[k] ?: 0) + 1
                }
            }
        }

        // 2. Split segments at shared intersection vertices and add bidirectional edges
        for (seg in segments) {
            if (seg.points.size < 2) continue
            var startIdx = 0
            for (i in 1 until seg.points.size) {
                val isLast = i == seg.points.size - 1
                val k = nodeKey(seg.points[i].lat, seg.points[i].lon)
                if (isLast || (vertexCounts[k] ?: 0) >= 2) {
                    val subPts = seg.points.subList(startIdx, i + 1)
                    if (subPts.size >= 2) {
                        val subLen = polylineLengthMeters(subPts).coerceAtLeast(1.0)
                        val fromPt = subPts.first()
                        val toPt = subPts.last()
                        val fromKey = nodeKey(fromPt.lat, fromPt.lon)
                        val toKey = nodeKey(toPt.lat, toPt.lon)
                        if (fromKey != toKey) {
                            nodes.putIfAbsent(fromKey, GraphNode(fromKey, fromPt.lat, fromPt.lon))
                            nodes.putIfAbsent(toKey, GraphNode(toKey, toPt.lat, toPt.lon))
                            val forward = GraphEdge(seg.id, seg.streetName, fromKey, toKey, subLen, seg.coveredRatio, subPts, seg.highway)
                            val backward = GraphEdge(seg.id, seg.streetName, toKey, fromKey, subLen, seg.coveredRatio, subPts.reversed(), seg.highway)
                            adjacency.computeIfAbsent(fromKey) { mutableListOf() }.add(forward)
                            adjacency.computeIfAbsent(toKey) { mutableListOf() }.add(backward)
                        }
                    }
                    startIdx = i
                }
            }
        }

        // 3. Bridge tiny OSM snapping gaps (<= 20m) for degree-1 dead-end nodes using a spatial grid
        val grid = HashMap<Pair<Long, Long>, MutableList<GraphNode>>()
        for (node in nodes.values) {
            val gx = (node.lat * 5000.0).roundToLong()
            val gy = (node.lon * 5000.0).roundToLong()
            grid.computeIfAbsent(gx to gy) { mutableListOf() }.add(node)
        }
        var syntheticId = -1L
        for ((key, edges) in adjacency.entries.toList()) {
            if (edges.size != 1) continue
            val node = nodes[key] ?: continue
            val gx = (node.lat * 5000.0).roundToLong()
            val gy = (node.lon * 5000.0).roundToLong()
            var nearest: GraphNode? = null
            var nearestDist = 20.0
            for (dx in -1..1) {
                for (dy in -1..1) {
                    for (cand in grid[(gx + dx) to (gy + dy)].orEmpty()) {
                        if (cand.key == key || edges.any { it.to == cand.key }) continue
                        val d = haversineMeters(node.lat, node.lon, cand.lat, cand.lon)
                        if (d < nearestDist) {
                            nearestDist = d
                            nearest = cand
                        }
                    }
                }
            }
            if (nearest != null) {
                val sid = syntheticId--
                val pts = listOf(TrackPoint(node.lat, node.lon), TrackPoint(nearest.lat, nearest.lon))
                val f = GraphEdge(sid, "", key, nearest.key, nearestDist.coerceAtLeast(1.0), 1.0, pts, "connector")
                val b = GraphEdge(sid, "", nearest.key, key, nearestDist.coerceAtLeast(1.0), 1.0, pts.reversed(), "connector")
                adjacency.computeIfAbsent(key) { mutableListOf() }.add(f)
                adjacency.computeIfAbsent(nearest.key) { mutableListOf() }.add(b)
            }
        }

        return nodes to adjacency
    }

    private fun polylineLengthMeters(pts: List<TrackPoint>): Double {
        var total = 0.0
        for (i in 1 until pts.size) {
            total += haversineMeters(pts[i - 1].lat, pts[i - 1].lon, pts[i].lat, pts[i].lon)
        }
        return total
    }

    private fun shortestPathToNearestUncovered(
        adjacency: Map<String, List<GraphEdge>>,
        fromKey: String,
        startLat: Double,
        startLon: Double,
        preferCloseToStart: Boolean,
        hasExplicitEnd: Boolean,
        distToTarget: Map<String, Double>,
        visitedEdgeKeys: Set<String>,
        remainingBudgetM: Double,
        repetitionMultiplier: Double = 25.0,
        partialCoveredMultiplier: Double = 10.0,
        startBiasMultiplier: Double = 3.0
    ): List<GraphEdge> {
        val costMap = HashMap<String, Double>()
        val distMap = HashMap<String, Double>()
        val prevEdge = HashMap<String, GraphEdge>()
        val pq = PriorityQueue<Pair<String, Double>>(compareBy { it.second })

        costMap[fromKey] = 0.0
        distMap[fromKey] = 0.0
        pq.add(fromKey to 0.0)

        var bestLocalPath: List<GraphEdge>? = null
        var bestLocalScore = Double.POSITIVE_INFINITY
        var candidatesEvaluated = 0

        while (pq.isNotEmpty()) {
            val (u, c) = pq.poll()
            if (c > (costMap[u] ?: Double.POSITIVE_INFINITY)) continue
            val d = distMap[u] ?: Double.POSITIVE_INFINITY
            if (d > remainingBudgetM) continue

            if (u != fromKey) {
                val uncoveredEdges = adjacency[u].orEmpty().filter { edge ->
                    if (edge.edgeKey in visitedEdgeKeys || edge.uncoveredLengthM <= 0.0) return@filter false
                    val afterEdge = d + edge.lengthM
                    if (afterEdge > remainingBudgetM) return@filter false
                    if (!hasExplicitEnd) return@filter true
                    val ret = distToTarget[edge.to] ?: Double.POSITIVE_INFINITY
                    !ret.isInfinite() && afterEdge + ret <= remainingBudgetM
                }
                if (uncoveredEdges.isNotEmpty()) {
                    val path = mutableListOf<GraphEdge>()
                    var cur = u
                    while (cur != fromKey) {
                        val edge = prevEdge[cur] ?: break
                        path.add(edge)
                        cur = edge.from
                    }
                    path.reverse()
                    val firstUncovered = uncoveredEdges.maxByOrNull { it.uncoveredLengthM } ?: uncoveredEdges.first()
                    val fullPath = path + firstUncovered
                    if (!preferCloseToStart) return fullPath

                    val minStartDist = uncoveredEdges.minOf { e ->
                        val pt = if (e.points.isNotEmpty()) e.points[e.points.size / 2] else TrackPoint(startLat, startLon)
                        haversineMeters(startLat, startLon, pt.lat, pt.lon)
                    }
                    val combinedScore = minStartDist * 0.25 + d * 3.0
                    if (combinedScore < bestLocalScore) {
                        bestLocalScore = combinedScore
                        bestLocalPath = fullPath
                    }
                    candidatesEvaluated++
                    if (candidatesEvaluated >= 80) {
                        return bestLocalPath ?: emptyList()
                    }
                }
            }

            for (edge in adjacency[u].orEmpty()) {
                val nd = d + edge.lengthM
                if (nd > remainingBudgetM) continue
                val startBias = if (preferCloseToStart && startBiasMultiplier > 0.0 && edge.points.isNotEmpty()) {
                    val pt = edge.points.last()
                    haversineMeters(startLat, startLon, pt.lat, pt.lon) * startBiasMultiplier
                } else 0.0
                val weight = (when {
                    edge.edgeKey in visitedEdgeKeys -> edge.lengthM * repetitionMultiplier
                    edge.coveredRatio >= 0.9 -> edge.lengthM * partialCoveredMultiplier
                    else -> edge.lengthM
                }) + startBias
                val nc = c + weight
                if (nc < (costMap[edge.to] ?: Double.POSITIVE_INFINITY)) {
                    costMap[edge.to] = nc
                    distMap[edge.to] = nd
                    prevEdge[edge.to] = edge
                    pq.add(edge.to to nc)
                }
            }
        }
        return bestLocalPath ?: emptyList()
    }

    private fun findDeadEndEdgeKeys(adjacency: Map<String, List<GraphEdge>>): Set<String> {
        val remainingNeighbors = mutableMapOf<String, MutableSet<String>>()
        for ((u, list) in adjacency) {
            remainingNeighbors[u] = list.mapTo(mutableSetOf()) { it.to }
        }
        val queue = ArrayDeque<String>()
        for ((u, neighbors) in remainingNeighbors) {
            if (neighbors.size == 1) queue.add(u)
        }
        val deadEndEdges = mutableSetOf<String>()
        while (queue.isNotEmpty()) {
            val leaf = queue.removeFirst()
            val neighbors = remainingNeighbors[leaf] ?: continue
            if (neighbors.isEmpty()) continue
            val parent = neighbors.first()
            neighbors.remove(parent)
            remainingNeighbors[parent]?.remove(leaf)
            for (e in adjacency[leaf].orEmpty()) {
                if (e.to == parent) deadEndEdges.add(e.edgeKey)
            }
            if ((remainingNeighbors[parent]?.size ?: 0) == 1) {
                queue.add(parent)
            }
        }
        return deadEndEdges
    }

    private fun computeAllShortestDistances(
        adjacency: Map<String, List<GraphEdge>>,
        goal: String
    ): Map<String, Double> {
        val dist = HashMap<String, Double>()
        val pq = PriorityQueue<Pair<String, Double>>(compareBy { it.second })
        dist[goal] = 0.0
        pq.add(goal to 0.0)

        while (pq.isNotEmpty()) {
            val (u, d) = pq.poll()
            if (d > (dist[u] ?: Double.POSITIVE_INFINITY)) continue

            for (edge in adjacency[u].orEmpty()) {
                val nd = d + edge.lengthM
                if (nd < (dist[edge.to] ?: Double.POSITIVE_INFINITY)) {
                    dist[edge.to] = nd
                    pq.add(edge.to to nd)
                }
            }
        }
        return dist
    }

    private fun shortestPathEdges(
        adjacency: Map<String, List<GraphEdge>>,
        start: String,
        goal: String,
        visitedEdgeKeys: Set<String>
    ): List<GraphEdge> {
        if (start == goal) return emptyList()
        val costMap = mutableMapOf<String, Double>()
        val prevEdge = mutableMapOf<String, GraphEdge>()
        val pq = PriorityQueue<Pair<String, Double>>(compareBy { it.second })
        costMap[start] = 0.0
        pq.add(start to 0.0)

        while (pq.isNotEmpty()) {
            val (u, c) = pq.poll()
            if (u == goal) break
            if (c > (costMap[u] ?: Double.POSITIVE_INFINITY)) continue

            for (edge in adjacency[u].orEmpty()) {
                // Strongly prefer unwalked/unvisited edges on return path to avoid backtracking
                val weight = when {
                    edge.edgeKey in visitedEdgeKeys -> edge.lengthM * 50.0
                    edge.coveredRatio >= 0.9 -> edge.lengthM * 2.5
                    else -> edge.lengthM
                }
                val nc = c + weight
                if (nc < (costMap[edge.to] ?: Double.POSITIVE_INFINITY)) {
                    costMap[edge.to] = nc
                    prevEdge[edge.to] = edge
                    pq.add(edge.to to nc)
                }
            }
        }

        val path = mutableListOf<GraphEdge>()
        var curr = goal
        while (curr != start) {
            val edge = prevEdge[curr] ?: break
            path.add(edge)
            curr = edge.from
        }
        return path.reversed()
    }

    private fun findNearestNode(
        nodes: Map<String, GraphNode>,
        adjacency: Map<String, List<GraphEdge>>,
        lat: Double,
        lon: Double
    ): String? {
        var bestConnectedKey: String? = null
        var bestConnectedDist = Double.POSITIVE_INFINITY
        var bestAnyKey: String? = null
        var bestAnyDist = Double.POSITIVE_INFINITY
        for ((key, node) in nodes) {
            val d = haversineMeters(lat, lon, node.lat, node.lon)
            if (d < bestAnyDist) {
                bestAnyDist = d
                bestAnyKey = key
            }
            if ((adjacency[key]?.size ?: 0) >= 2 && d < bestConnectedDist) {
                bestConnectedDist = d
                bestConnectedKey = key
            }
        }
        return if (bestConnectedKey != null && bestConnectedDist <= bestAnyDist + 50.0) {
            bestConnectedKey
        } else {
            bestAnyKey
        }
    }

    private fun nodeKey(lat: Double, lon: Double): String {
        val rLat = (lat * 100000.0).roundToLong() / 100000.0
        val rLon = (lon * 100000.0).roundToLong() / 100000.0
        return "$rLat,$rLon"
    }

    private fun haversineMeters(lat1: Double, lon1: Double, lat2: Double, lon2: Double): Double {
        val r = 6371000.0
        val dLat = (lat2 - lat1) * PI / 180.0
        val dLon = (lon2 - lon1) * PI / 180.0
        val a = sin(dLat / 2) * sin(dLat / 2) +
            cos(lat1 * PI / 180.0) * cos(lat2 * PI / 180.0) * sin(dLon / 2) * sin(dLon / 2)
        return r * 2 * atan2(sqrt(a), sqrt(1 - a))
    }

    private data class CachedSegments(
        val segments: List<GraphSegment>,
        val expiresAtMs: Long
    )

    private val segmentCache: MutableMap<String, CachedSegments> =
        java.util.Collections.synchronizedMap(
            object : LinkedHashMap<String, CachedSegments>(64, 0.75f, true) {
                override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, CachedSegments>?): Boolean =
                    size > 64
            }
        )

    @EventListener
    fun onCoverageUpdated(@Suppress("UNUSED_PARAMETER") event: CoverageUpdatedEvent) {
        segmentCache.clear()
    }

    private fun loadAllSegmentsForCity(cityId: Long, userId: Long = 1L): List<GraphSegment> {
        val cacheKey = "city:$cityId:u:$userId"
        val now = System.currentTimeMillis()
        segmentCache[cacheKey]?.let { cached ->
            if (cached.expiresAtMs > now) return cached.segments
        }

        val sql = """
            SELECT
                ss.id,
                s.name,
                s.highway,
                ss.length_m,
                COALESCE(sc.covered_ratio, 0.0) AS covered_ratio,
                ST_AsGeoJSON(ss.geom) AS geojson
            FROM street_segments ss
            JOIN streets s ON s.id = ss.street_id
            LEFT JOIN street_coverage sc ON sc.segment_id = ss.id AND sc.user_id = ?
            WHERE s.city_id = ?
        """.trimIndent()

        val segments = jdbcTemplate.query(sql, { rs, _ ->
            val id = rs.getLong("id")
            val name = rs.getString("name") ?: ""
            val highway = rs.getString("highway")
            val lengthM = rs.getDouble("length_m")
            val coveredRatio = rs.getDouble("covered_ratio")
            val geoJson = rs.getString("geojson")
            val points = synchronized(segmentGeometryCache) {
                segmentGeometryCache[id]
            } ?: parseLineStringGeoJson(geoJson).also { parsed ->
                synchronized(segmentGeometryCache) {
                    segmentGeometryCache[id] = parsed
                }
            }
            GraphSegment(id, name, lengthM, coveredRatio, points, highway)
        }, userId, cityId)

        segmentCache[cacheKey] = CachedSegments(segments, now + 60_000L)
        return segments
    }

    private fun loadSegmentsNear(
        lat: Double,
        lon: Double,
        radiusMeters: Double,
        orderLat: Double = lat,
        orderLon: Double = lon,
        cityId: Long? = null,
        maxSegments: Int? = null,
        borderBufferMeters: Double? = null,
        userId: Long = 1L
    ): List<GraphSegment> {
        val segLimit = maxSegments ?: (runtimeConfigService?.getRouteSegmentLimit() ?: 12000)
        val bufferTag = borderBufferMeters?.roundToLong()?.toString() ?: "0"
        val cacheKey = "u:$userId,${(lat * 100).roundToLong()},${(lon * 100).roundToLong()},${(orderLat * 100).roundToLong()},${(orderLon * 100).roundToLong()},${(radiusMeters / 500).roundToLong()},${cityId ?: "all"},$segLimit,$bufferTag"
        val now = System.currentTimeMillis()
        segmentCache[cacheKey]?.let { cached ->
            if (cached.expiresAtMs > now) return cached.segments
        }

        val dLatDeg = (radiusMeters / 111_000.0) * 1.15
        val cosLat = cos(Math.toRadians(lat)).coerceAtLeast(0.1)
        val dLonDeg = dLatDeg / cosLat
        val cityFilter = when {
            cityId != null && borderBufferMeters != null ->
                "AND (s.city_id = ? OR ST_DWithin(ss.geom::geography, (SELECT boundary::geography FROM cities WHERE id = ?), ?))"
            cityId != null -> "AND s.city_id = ?"
            else -> ""
        }
        val sql = """
            SELECT
                ss.id,
                s.name,
                s.highway,
                ss.length_m,
                COALESCE(sc.covered_ratio, 0.0) AS covered_ratio,
                ST_AsGeoJSON(ss.geom, 6) AS geojson
            FROM street_segments ss
            JOIN streets s ON s.id = ss.street_id
            LEFT JOIN street_coverage sc ON sc.segment_id = ss.id AND sc.user_id = ?
            WHERE ss.geom && ST_MakeEnvelope(?, ?, ?, ?, 4326)
              AND ST_DWithin(
                ss.geom::geography,
                ST_SetSRID(ST_MakePoint(?, ?), 4326)::geography,
                ?
            )
            $cityFilter
            ORDER BY ss.geom <-> ST_SetSRID(ST_MakePoint(?, ?), 4326)
            LIMIT $segLimit
        """.trimIndent()

        val queryArgs = when {
            cityId != null && borderBufferMeters != null ->
                arrayOf<Any>(
                    userId,
                    lon - dLonDeg, lat - dLatDeg, lon + dLonDeg, lat + dLatDeg,
                    lon, lat, radiusMeters, cityId, cityId, borderBufferMeters, orderLon, orderLat
                )
            cityId != null ->
                arrayOf<Any>(
                    userId,
                    lon - dLonDeg, lat - dLatDeg, lon + dLonDeg, lat + dLatDeg,
                    lon, lat, radiusMeters, cityId, orderLon, orderLat
                )
            else ->
                arrayOf<Any>(
                    userId,
                    lon - dLonDeg, lat - dLatDeg, lon + dLonDeg, lat + dLatDeg,
                    lon, lat, radiusMeters, orderLon, orderLat
                )
        }
        val segments = jdbcTemplate.query(sql, { rs, _ ->
            val id = rs.getLong("id")
            val name = rs.getString("name") ?: ""
            val highway = rs.getString("highway")
            val lengthM = rs.getDouble("length_m")
            val coveredRatio = rs.getDouble("covered_ratio")
            val geoJson = rs.getString("geojson")
            val points = synchronized(segmentGeometryCache) {
                segmentGeometryCache[id]
            } ?: parseLineStringGeoJson(geoJson).also { parsed ->
                synchronized(segmentGeometryCache) {
                    segmentGeometryCache[id] = parsed
                }
            }
            GraphSegment(id, name, lengthM, coveredRatio, points, highway)
        }, *queryArgs)

        segmentCache[cacheKey] = CachedSegments(segments, now + 60_000L)
        return segments
    }

    private fun parseLineStringGeoJson(geoJson: String?): List<TrackPoint> {
        if (geoJson.isNullOrBlank()) return emptyList()
        val node = objectMapper.readTree(geoJson)
        val coords = node.get("coordinates") ?: return emptyList()
        return coords.mapNotNull { pt ->
            if (pt.isArray && pt.size() >= 2) {
                TrackPoint(lat = pt[1].asDouble(), lon = pt[0].asDouble())
            } else {
                null
            }
        }
    }
}
