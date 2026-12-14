package com.streetstracker.routing

import com.fasterxml.jackson.databind.ObjectMapper
import com.streetstracker.admin.RuntimeConfigService
import com.streetstracker.events.CoverageUpdatedEvent
import com.streetstracker.gpx.TrackPoint
import org.springframework.context.event.EventListener
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.stereotype.Service
import java.util.PriorityQueue
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.PI
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.roundToLong
import kotlin.math.sin
import kotlin.math.sqrt

data class StreetProgressDto(
    val name: String,
    val beforePct: Int,
    val afterPct: Int
)

data class RouteSegmentDto(
    val points: List<TrackPoint>,
    val isRepetition: Boolean
)

data class OptimalRouteDto(
    val totalDistanceKm: Double,
    val newCoverageKm: Double,
    val repetitionKm: Double,
    val newCoverageRatio: Double,
    val streetNames: List<String>,
    val completedStreets: List<String> = emptyList(),
    val progressedStreets: List<String> = emptyList(),
    val progressedStreetDetails: List<StreetProgressDto> = emptyList(),
    val segments: List<RouteSegmentDto> = emptyList(),
    val streetCenters: Map<String, TrackPoint> = emptyMap(),
    val streetPolylines: Map<String, List<List<TrackPoint>>> = emptyMap(),
    val points: List<TrackPoint>
)

data class GraphSegment(
    val id: Long,
    val streetName: String,
    val lengthM: Double,
    val coveredRatio: Double,
    val points: List<TrackPoint>
)

data class GraphNode(
    val key: String,
    val lat: Double,
    val lon: Double
)

data class GraphEdge(
    val segmentId: Long,
    val streetName: String,
    val from: String,
    val to: String,
    val lengthM: Double,
    val coveredRatio: Double,
    val points: List<TrackPoint>
) {
    val uncoveredLengthM: Double
        get() = lengthM * (1.0 - coveredRatio.coerceIn(0.0, 1.0))
}

@Service
class RouteOptimizerService(
    private val jdbcTemplate: JdbcTemplate,
    private val objectMapper: ObjectMapper,
    private val runtimeConfigService: RuntimeConfigService? = null
) {

    private val segmentGeometryCache = java.util.concurrent.ConcurrentHashMap<Long, List<TrackPoint>>()

    open fun optimizeRoute(
        startLat: Double,
        startLon: Double,
        targetKm: Double,
        endLat: Double? = null,
        endLon: Double? = null,
        variant: Int = 0,
        waypoints: List<TrackPoint> = emptyList(),
        mode: String = "complete",
        targetStreets: Int? = null
    ): OptimalRouteDto {
        val maxRouteKm = runtimeConfigService?.getRouteMaxKm() ?: 50.0
        val clampedTargetKm = targetKm.coerceIn(0.5, maxRouteKm)
        val hasExplicitEnd = endLat != null && endLon != null
        val directDistM = if (hasExplicitEnd) haversineMeters(startLat, startLon, endLat, endLon) else 0.0
        val normalizedInputMode = mode.trim().lowercase()
        val isCompleteCity = normalizedInputMode == "complete_city"
        val isCompleteN = normalizedInputMode == "complete_n" || isCompleteCity
        val cityIncompleteCount = if (isCompleteCity) {
            runCatching {
                val cityId = jdbcTemplate.query(
                    "SELECT s.city_id FROM street_segments seg JOIN streets s ON s.id = seg.street_id ORDER BY seg.geom <-> ST_SetSRID(ST_MakePoint(?, ?), 4326) LIMIT 1",
                    { rs, _ -> rs.getLong("city_id") },
                    startLon, startLat
                ).firstOrNull()
                if (cityId != null) {
                    jdbcTemplate.queryForObject(
                        """
                        SELECT COUNT(DISTINCT s.id)
                        FROM streets s
                        JOIN street_segments seg ON seg.street_id = s.id
                        LEFT JOIN street_coverage sc ON sc.segment_id = seg.id
                        WHERE s.city_id = ?
                          AND COALESCE(sc.covered_ratio, 0.0) < 0.9
                        """.trimIndent(),
                        Int::class.java,
                        cityId
                    ) ?: 50
                } else 50
            }.getOrDefault(50)
        } else null
        val requestedStreets = if (isCompleteCity) {
            (cityIncompleteCount ?: 50).coerceIn(1, 5000)
        } else {
            (targetStreets ?: 5).coerceIn(1, 5000)
        }
        val searchRadiusM = if (hasExplicitEnd) {
            max(max(1500.0, clampedTargetKm * 650.0), directDistM * 0.65 + 1500.0)
        } else if (isCompleteN) {
            max(6500.0, (requestedStreets * 150.0).coerceAtMost(25000.0))
        } else {
            max(1500.0, (clampedTargetKm * 450.0).coerceAtMost(6500.0))
        }

        val centerLat = if (endLat != null) (startLat + endLat) / 2.0 else startLat
        val centerLon = if (endLon != null) (startLon + endLon) / 2.0 else startLon

        val segments = loadSegmentsNear(
            lat = centerLat,
            lon = centerLon,
            radiusMeters = searchRadiusM,
            orderLat = centerLat,
            orderLon = centerLon
        )
        return optimizeFromSegments(
            segments = segments,
            startLat = startLat,
            startLon = startLon,
            targetKm = clampedTargetKm,
            endLat = endLat,
            endLon = endLon,
            variant = variant,
            waypoints = waypoints,
            mode = mode,
            targetStreets = if (isCompleteCity) requestedStreets else targetStreets
        )
    }

    fun getWalkedSegmentsNear(
        lat: Double,
        lon: Double,
        radiusMeters: Double = 2500.0,
        limit: Int = 300,
        offset: Int = 0,
        tolerance: Double = 0.00004
    ): List<List<TrackPoint>> {
        val clampedRadius = radiusMeters.coerceIn(200.0, 10000.0)
        val safeLimit = limit.coerceIn(50, 1500)
        val safeOffset = offset.coerceAtLeast(0)
        val safeTolerance = tolerance.coerceIn(0.000005, 0.001)
        val segLimit = runtimeConfigService?.getRouteSegmentLimit() ?: 12000
        val sql = """
            SELECT ST_AsGeoJSON(ST_SimplifyPreserveTopology(ss.geom, $safeTolerance)) AS geojson
            FROM street_segments ss
            JOIN street_coverage sc ON sc.segment_id = ss.id
            WHERE sc.covered_ratio >= 0.5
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
            lon,
            lat,
            clampedRadius,
            lon,
            lat,
            safeLimit,
            safeOffset
        ).filter { it.size >= 2 }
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
        targetStreets: Int? = null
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
        val visitedSegmentIds = mutableSetOf<Long>()
        var currentKey = startKey
        var currentDistM = 0.0
        var lastSegmentId: Long? = null
        var lastStreetName: String? = null

        val normalizedMode = mode.lowercase()
        val isCompleteNMode = normalizedMode == "complete_n" || normalizedMode == "complete_city"
        val requestedStreets = (targetStreets ?: 5).coerceIn(1, 5000)
        val isLocalMode = normalizedMode == "local"
        var localRingM = 350.0
        val rng = if (variant > 0) java.util.Random(variant.toLong() * 31L) else null

        // Phase 0: Visit requested intermediate waypoints in order
        for (wp in waypoints) {
            val wpKey = findNearestNode(nodes, adjacency, wp.lat, wp.lon) ?: continue
            if (wpKey == currentKey) continue
            val leg = shortestPathEdges(adjacency, currentKey, wpKey, visitedSegmentIds)
            for (edge in leg) {
                traversedEdges.add(edge)
                visitedSegmentIds.add(edge.segmentId)
                currentDistM += edge.lengthM
                lastSegmentId = edge.segmentId
                lastStreetName = edge.streetName
                currentKey = edge.to
            }
        }

        // Phase 1: Explore high-reward (unwalked) edges while keeping enough budget to reach targetKey
        val minRequiredM = if (hasExplicitEnd) {
            currentDistM + (distToTarget[currentKey] ?: 0.0)
        } else {
            0.0
        }
        val completeNCapM = (runtimeConfigService?.getCompleteNMaxKm() ?: 150.0) * 1000.0
        val effectiveMaxBudgetM = if (isCompleteNMode) {
            maxOf(maxBudgetM * 3.0, requestedStreets * 2000.0, completeNCapM)
        } else if (hasExplicitEnd && minRequiredM > maxBudgetM) {
            minRequiredM * 1.02
        } else {
            maxBudgetM
        }
        val completedStreetSet = mutableSetOf<String>()
        val streetTotalUncovered = mutableMapOf<String, Double>()
        val streetWalkedUncovered = mutableMapOf<String, Double>()
        var longStreetThreshold = 800.0
        if (isCompleteNMode) {
            for (seg in segments) {
                val unc = seg.lengthM * (1.0 - seg.coveredRatio.coerceIn(0.0, 1.0))
                if (seg.streetName.isNotBlank() && unc > 0.0) {
                    streetTotalUncovered[seg.streetName] = (streetTotalUncovered[seg.streetName] ?: 0.0) + unc
                }
            }
            if (streetTotalUncovered.isNotEmpty()) {
                val sorted = streetTotalUncovered.values.sorted()
                val median = sorted[sorted.size / 2]
                longStreetThreshold = max(300.0, median * 1.5)
            }
        }
        val maxSteps = if (isCompleteNMode) maxOf(1500, requestedStreets * 80) else 1500
        for (step in 0 until maxSteps) {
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

                // Prefer unvisited segments with high uncovered length; adapt weights to requested mode
                val alreadyInRoute = edge.segmentId in visitedSegmentIds
                val isImmediateUTurn = edge.segmentId == lastSegmentId
                val newReward = if (alreadyInRoute) 0.0 else edge.uncoveredLengthM
                val repWeight = if (normalizedMode == "no_repeat") 40.0 else 10.0
                val partialRepWeight = if (normalizedMode == "no_repeat") 8.0 else 2.0
                val repetitionPenalty = when {
                    alreadyInRoute -> edge.lengthM * repWeight
                    edge.coveredRatio >= 0.9 -> edge.lengthM * repWeight
                    else -> edge.lengthM * edge.coveredRatio * partialRepWeight
                }
                val uTurnPenalty = if (isImmediateUTurn) edge.lengthM * (if (normalizedMode == "no_repeat") 20.0 else 5.0) else 0.0
                val isDeadEnd = (adjacency[edge.to]?.size ?: 0) <= 1 && edge.to != targetKey
                val deadEndPenalty = if (isDeadEnd) edge.lengthM * (if (normalizedMode == "no_repeat") 12.0 else 3.0) else 0.0
                val midPt = if (edge.points.isNotEmpty()) edge.points[edge.points.size / 2] else null
                val dStart = if (isLocalMode && midPt != null) {
                    haversineMeters(startLat, startLon, midPt.lat, midPt.lon)
                } else 0.0
                val sameStreetBonus = if (!alreadyInRoute && edge.uncoveredLengthM > 0.0 && edge.streetName.isNotBlank() && edge.streetName == lastStreetName) {
                    when (normalizedMode) {
                        "complete" -> 950.0
                        "local" -> if (dStart <= localRingM) 300.0 else 0.0
                        else -> 500.0
                    }
                } else 0.0
                val nearCompletionBonus = if (!alreadyInRoute && edge.coveredRatio in 0.5..0.99) {
                    if (normalizedMode == "complete") 1000.0 else 500.0
                } else if (!alreadyInRoute && edge.coveredRatio in 0.2..0.5) {
                    if (normalizedMode == "complete") 400.0 else 200.0
                } else 0.0
                val localRingScore = if (isLocalMode && midPt != null) {
                    if (dStart <= localRingM) {
                        (localRingM - dStart) * 6.0 + 800.0
                    } else {
                        -((dStart - localRingM) * 45.0)
                    }
                } else 0.0
                val detourPenalty = if (normalizedMode == "point_to_point" && hasExplicitEnd) {
                    val curDistToTarget = distToTarget[currentKey] ?: 0.0
                    val localDetour = ((edge.lengthM + returnDist) - curDistToTarget).coerceAtLeast(0.0) * 3.0
                    val totalStartToEnd = (distToTarget[startKey] ?: 1.0).coerceAtLeast(1.0)
                    val progressRatio = (nextDist / effectiveMaxBudgetM).coerceIn(0.0, 1.0)
                    val expectedRemaining = totalStartToEnd * (1.0 - progressRatio)
                    val pacingPenalty = (returnDist - expectedRemaining).coerceAtLeast(0.0) * 0.8
                    localDetour + pacingPenalty
                } else 0.0
                val distToStartPenalty = if (isCompleteNMode && midPt != null) {
                    haversineMeters(startLat, startLon, midPt.lat, midPt.lon) * 0.05
                } else 0.0
                val shortStreetBonus = if (isCompleteNMode && !alreadyInRoute && edge.uncoveredLengthM > 0.0) {
                    (300.0 - edge.lengthM).coerceAtLeast(0.0) * 2.0
                } else 0.0
                val longStreetPenalty = if (isCompleteNMode && !alreadyInRoute && edge.streetName.isNotBlank()) {
                    ((streetTotalUncovered[edge.streetName] ?: 0.0) - longStreetThreshold).coerceAtLeast(0.0) * 0.8
                } else 0.0
                val jitter = if (rng != null) rng.nextDouble() * (if (isLocalMode || isCompleteNMode) 150.0 else 700.0) else 0.0

                val score = newReward * (if (isLocalMode || isCompleteNMode) 1.5 else 3.0) + sameStreetBonus + nearCompletionBonus + localRingScore + shortStreetBonus - repetitionPenalty - uTurnPenalty - deadEndPenalty - detourPenalty - distToStartPenalty - longStreetPenalty + (edge.lengthM * 0.1) + jitter
                if (score > bestScore) {
                    bestScore = score
                    bestEdge = edge
                }
            }

            if (bestEdge == null) break
            // Stop exploring once we've reached target distance (or -5% when explicit end is set and no new streets remain)
            if (isCompleteNMode) {
                if (completedStreetSet.size >= requestedStreets) break
            } else {
                if (!hasExplicitEnd && currentDistM >= targetM) break
                if (hasExplicitEnd && currentDistM >= targetM * 0.95 && bestScore <= 0.0) break
                if (normalizedMode == "point_to_point" && hasExplicitEnd && currentKey == targetKey && bestScore <= 0.0) break
            }

            if (bestScore <= 0.0 || (bestEdge.segmentId in visitedSegmentIds && bestEdge.segmentId == lastSegmentId)) {
                val bridge = shortestPathToNearestUncovered(
                    adjacency = adjacency,
                    fromKey = currentKey,
                    startLat = startLat,
                    startLon = startLon,
                    preferCloseToStart = isLocalMode || isCompleteNMode,
                    hasExplicitEnd = hasExplicitEnd,
                    distToTarget = distToTarget,
                    visitedSegmentIds = visitedSegmentIds,
                    remainingBudgetM = effectiveMaxBudgetM - currentDistM
                )
                if (bridge == null) break
                if (bridge.isEmpty()) break
                for (edge in bridge) {
                    traversedEdges.add(edge)
                    visitedSegmentIds.add(edge.segmentId)
                    currentDistM += edge.lengthM
                    lastSegmentId = edge.segmentId
                    lastStreetName = edge.streetName
                    currentKey = edge.to
                    if (isLocalMode && edge.points.isNotEmpty()) {
                        val pt = edge.points.last()
                        val d = haversineMeters(startLat, startLon, pt.lat, pt.lon)
                        if (d > localRingM) localRingM = d + 100.0
                    }
                }
                continue
            }

            traversedEdges.add(bestEdge)
            visitedSegmentIds.add(bestEdge.segmentId)
            if (isCompleteNMode && bestEdge.uncoveredLengthM > 0.0 && bestEdge.streetName.isNotBlank()) {
                val sName = bestEdge.streetName
                val acc = (streetWalkedUncovered[sName] ?: 0.0) + bestEdge.uncoveredLengthM
                streetWalkedUncovered[sName] = acc
                val totalUnc = streetTotalUncovered[sName] ?: 0.0
                if (totalUnc > 0.0 && acc >= totalUnc * 0.9) {
                    completedStreetSet.add(sName)
                }
            }
            currentDistM += bestEdge.lengthM
            lastSegmentId = bestEdge.segmentId
            lastStreetName = bestEdge.streetName
            currentKey = bestEdge.to
        }

        // Phase 2: Route back to targetKey only when explicit end is declared
        if (hasExplicitEnd && currentKey != targetKey) {
            val returnPath = shortestPathEdges(adjacency, currentKey, targetKey, visitedSegmentIds)
            for (edge in returnPath) {
                traversedEdges.add(edge)
                visitedSegmentIds.add(edge.segmentId)
                currentDistM += edge.lengthM
            }
        }

        val startPt = TrackPoint(startLat, startLon)
        val explicitEndPt = if (endLat != null && endLon != null) TrackPoint(endLat, endLon) else null
        return buildResult(traversedEdges, startPt, explicitEndPt)
    }

    private fun buildResult(
        edges: List<GraphEdge>,
        startPt: TrackPoint? = null,
        explicitEndPt: TrackPoint? = null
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

        val seenSegments = mutableSetOf<Long>()
        var totalM = 0.0
        var newM = 0.0
        var repM = 0.0
        val streetCenters = mutableMapOf<String, TrackPoint>()
        val streetPolylines = mutableMapOf<String, MutableList<List<TrackPoint>>>()
        val streetNames = mutableListOf<String>()
        val seenStreets = mutableSetOf<String>()
        val streetUncoveredM = mutableMapOf<String, Double>()
        val streetCoveredM = mutableMapOf<String, Double>()
        val streetTotalM = mutableMapOf<String, Double>()
        val routeSegments = mutableListOf<RouteSegmentDto>()
        val points = mutableListOf<TrackPoint>()

        for (edge in edges) {
            totalM += edge.lengthM
            val isFirstVisit = seenSegments.add(edge.segmentId)
            val isRepetition = !isFirstVisit || edge.coveredRatio >= 0.9
            if (edge.points.size >= 2) {
                routeSegments.add(RouteSegmentDto(edge.points, isRepetition))
            }

            if (isFirstVisit) {
                val uncovered = edge.uncoveredLengthM
                val covered = edge.lengthM - uncovered
                newM += uncovered
                repM += covered
                if (edge.streetName.isNotBlank()) {
                    streetCoveredM[edge.streetName] = (streetCoveredM[edge.streetName] ?: 0.0) + covered
                    streetTotalM[edge.streetName] = (streetTotalM[edge.streetName] ?: 0.0) + edge.lengthM
                    if (uncovered > 0.0) {
                        streetUncoveredM[edge.streetName] = (streetUncoveredM[edge.streetName] ?: 0.0) + uncovered
                    }
                }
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
            val uncovered = streetUncoveredM[name] ?: 0.0
            if (uncovered <= 0.0) continue
            val total = streetTotalM[name] ?: 0.0
            val covered = streetCoveredM[name] ?: 0.0
            if (total > 0.0 && covered / total >= 0.99) continue
            if (total > 0.0 && uncovered / total >= 0.9) {
                completedStreets.add(name)
            } else {
                progressedStreets.add(name)
                val beforePct = if (total > 0.0) ((covered / total) * 100.0).roundToLong().toInt().coerceIn(0, 99) else 0
                val afterPct = if (total > 0.0) (((covered + uncovered) / total) * 100.0).roundToLong().toInt().coerceIn(beforePct, 100) else 100
                progressedStreetDetails.add(StreetProgressDto(name, beforePct, afterPct))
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
            progressedStreetDetails = progressedStreetDetails,
            segments = routeSegments,
            streetCenters = streetCenters,
            streetPolylines = streetPolylines,
            points = points
        )
    }

    fun evaluateRoute(points: List<TrackPoint>): OptimalRouteDto {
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

        val lineWkt = points.joinToString(",") { "${it.lon} ${it.lat}" }
        val segLimit = runtimeConfigService?.getRouteSegmentLimit() ?: 12000
        val sql = """
            SELECT
                s.name,
                ss.length_m,
                COALESCE(sc.covered_ratio, 0.0) AS covered_ratio,
                ST_AsGeoJSON(ss.geom) AS geojson
            FROM street_segments ss
            JOIN streets s ON s.id = ss.street_id
            LEFT JOIN street_coverage sc ON sc.segment_id = ss.id
            WHERE ss.geom && ST_Expand(ST_GeomFromText('LINESTRING($lineWkt)', 4326), 0.0003)
              AND ST_DWithin(ss.geom, ST_GeomFromText('LINESTRING($lineWkt)', 4326), 0.00025)
        """.trimIndent()

        var newM = 0.0
        var repM = 0.0
        val streetCenters = mutableMapOf<String, TrackPoint>()
        val streetPolylines = mutableMapOf<String, MutableList<List<TrackPoint>>>()
        val streetNames = mutableListOf<String>()
        val seenStreets = mutableSetOf<String>()
        val streetUncoveredM = mutableMapOf<String, Double>()
        val streetTotalM = mutableMapOf<String, Double>()

        jdbcTemplate.query(sql) { rs ->
            val name = rs.getString("name") ?: ""
            val lengthM = rs.getDouble("length_m")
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
        }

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
            points = points
        )
    }

    fun findNearestCityName(lat: Double, lon: Double): String? {
        val segLimit = runtimeConfigService?.getRouteSegmentLimit() ?: 12000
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
                            val forward = GraphEdge(seg.id, seg.streetName, fromKey, toKey, subLen, seg.coveredRatio, subPts)
                            val backward = GraphEdge(seg.id, seg.streetName, toKey, fromKey, subLen, seg.coveredRatio, subPts.reversed())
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
                val f = GraphEdge(sid, "", key, nearest.key, nearestDist.coerceAtLeast(1.0), 1.0, pts)
                val b = GraphEdge(sid, "", nearest.key, key, nearestDist.coerceAtLeast(1.0), 1.0, pts.reversed())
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
        visitedSegmentIds: Set<Long>,
        remainingBudgetM: Double
    ): List<GraphEdge> {
        val costMap = HashMap<String, Double>()
        val distMap = HashMap<String, Double>()
        val prevEdge = HashMap<String, GraphEdge>()
        val pq = java.util.PriorityQueue<Pair<String, Double>>(compareBy { it.second })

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
                    if (edge.segmentId in visitedSegmentIds || edge.uncoveredLengthM <= 0.0) return@filter false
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
                    if (!preferCloseToStart) return path

                    val minStartDist = uncoveredEdges.minOf { e ->
                        val pt = if (e.points.isNotEmpty()) e.points[e.points.size / 2] else TrackPoint(startLat, startLon)
                        haversineMeters(startLat, startLon, pt.lat, pt.lon)
                    }
                    val combinedScore = minStartDist * 12.0 + d
                    if (combinedScore < bestLocalScore) {
                        bestLocalScore = combinedScore
                        bestLocalPath = path
                    }
                    candidatesEvaluated++
                    if (candidatesEvaluated >= 24) {
                        return bestLocalPath!!
                    }
                }
            }

            for (edge in adjacency[u].orEmpty()) {
                val nd = d + edge.lengthM
                if (nd > remainingBudgetM) continue
                val startBias = if (preferCloseToStart && edge.points.isNotEmpty()) {
                    val pt = edge.points.last()
                    haversineMeters(startLat, startLon, pt.lat, pt.lon) * 0.5
                } else 0.0
                val weight = (when {
                    edge.segmentId in visitedSegmentIds -> edge.lengthM * 25.0
                    edge.coveredRatio >= 0.9 -> edge.lengthM * 10.0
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
        visitedSegmentIds: Set<Long>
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
                    edge.segmentId in visitedSegmentIds -> edge.lengthM * 50.0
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

    private val segmentCache = ConcurrentHashMap<String, CachedSegments>()

    @EventListener
    fun onCoverageUpdated(@Suppress("UNUSED_PARAMETER") event: CoverageUpdatedEvent) {
        segmentCache.clear()
    }

    private fun loadSegmentsNear(
        lat: Double,
        lon: Double,
        radiusMeters: Double,
        orderLat: Double = lat,
        orderLon: Double = lon
    ): List<GraphSegment> {
        val cacheKey = "${(lat * 100).roundToLong()},${(lon * 100).roundToLong()},${(orderLat * 100).roundToLong()},${(orderLon * 100).roundToLong()},${(radiusMeters / 500).roundToLong()}"
        val now = System.currentTimeMillis()
        segmentCache[cacheKey]?.let { cached ->
            if (cached.expiresAtMs > now) return cached.segments
        }

        val segLimit = runtimeConfigService?.getRouteSegmentLimit() ?: 12000
        val sql = """
            SELECT
                ss.id,
                s.name,
                ss.length_m,
                COALESCE(sc.covered_ratio, 0.0) AS covered_ratio,
                ST_AsGeoJSON(ss.geom) AS geojson
            FROM street_segments ss
            JOIN streets s ON s.id = ss.street_id
            LEFT JOIN street_coverage sc ON sc.segment_id = ss.id
            WHERE ST_DWithin(
                ss.geom::geography,
                ST_SetSRID(ST_MakePoint(?, ?), 4326)::geography,
                ?
            )
            ORDER BY ss.geom <-> ST_SetSRID(ST_MakePoint(?, ?), 4326)
            LIMIT $segLimit
        """.trimIndent()

        val segments = jdbcTemplate.query(sql, { rs, _ ->
            val id = rs.getLong("id")
            val name = rs.getString("name") ?: ""
            val lengthM = rs.getDouble("length_m")
            val coveredRatio = rs.getDouble("covered_ratio")
            val geoJson = rs.getString("geojson")
            val points = segmentGeometryCache.getOrPut(id) {
                if (segmentGeometryCache.size > 50000) segmentGeometryCache.clear()
                parseLineStringGeoJson(geoJson)
            }
            GraphSegment(id, name, lengthM, coveredRatio, points)
        }, lon, lat, radiusMeters, orderLon, orderLat)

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
