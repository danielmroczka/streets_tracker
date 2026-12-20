package com.streetstracker.routing

import com.fasterxml.jackson.databind.ObjectMapper
import com.streetstracker.gpx.TrackPoint
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.springframework.jdbc.core.JdbcTemplate
import kotlin.math.PI
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt

class RouteModesStressTest {

    private val service = RouteOptimizerService(
        jdbcTemplate = JdbcTemplate(),
        objectMapper = ObjectMapper()
    )

    private fun haversineM(lat1: Double, lon1: Double, lat2: Double, lon2: Double): Double {
        val r = 6_371_000.0
        val dLat = (lat2 - lat1) * PI / 180.0
        val dLon = (lon2 - lon1) * PI / 180.0
        val a = sin(dLat / 2) * sin(dLat / 2) +
            cos(lat1 * PI / 180.0) * cos(lat2 * PI / 180.0) * sin(dLon / 2) * sin(dLon / 2)
        return r * 2 * atan2(sqrt(a), sqrt(1 - a))
    }

    private fun buildMixedGrid(rows: Int, cols: Int, stepLat: Double = 0.001, stepLon: Double = 0.0015): List<GraphSegment> {
        val segments = mutableListOf<GraphSegment>()
        var segId = 1L
        val rng = java.util.Random(42L)
        for (r in 0 until rows) {
            for (c in 0 until cols - 1) {
                val pA = TrackPoint(50.040 + r * stepLat, 19.820 + c * stepLon)
                val pB = TrackPoint(50.040 + r * stepLat, 19.820 + (c + 1) * stepLon)
                val len = haversineM(pA.lat, pA.lon, pB.lat, pB.lon)
                val cov = when (val roll = rng.nextInt(100)) {
                    in 0..29 -> 1.0
                    in 30..54 -> 0.55 + (roll % 30) / 100.0
                    else -> 0.0
                }
                segments.add(GraphSegment(segId++, "St_H_$r", len, cov, listOf(pA, pB)))
            }
        }
        for (r in 0 until rows - 1) {
            for (c in 0 until cols) {
                val pA = TrackPoint(50.040 + r * stepLat, 19.820 + c * stepLon)
                val pB = TrackPoint(50.040 + (r + 1) * stepLat, 19.820 + c * stepLon)
                val len = haversineM(pA.lat, pA.lon, pB.lat, pB.lon)
                val cov = when (val roll = rng.nextInt(100)) {
                    in 0..29 -> 1.0
                    in 30..54 -> 0.55 + (roll % 30) / 100.0
                    else -> 0.0
                }
                segments.add(GraphSegment(segId++, "St_V_$c", len, cov, listOf(pA, pB)))
            }
        }
        return segments
    }

    private fun buildUniqueStreetGrid(rows: Int, cols: Int): List<GraphSegment> {
        val segments = mutableListOf<GraphSegment>()
        var segId = 1L
        val rng = java.util.Random(7L)
        for (r in 0 until rows) {
            for (c in 0 until cols - 1) {
                val pA = TrackPoint(50.040 + r * 0.001, 19.820 + c * 0.0015)
                val pB = TrackPoint(50.040 + r * 0.001, 19.820 + (c + 1) * 0.0015)
                val cov = when {
                    r < 3 && c < 3 -> if (rng.nextBoolean()) 1.0 else 0.75
                    rng.nextInt(100) < 25 -> 1.0
                    rng.nextInt(100) < 40 -> 0.6
                    else -> 0.0
                }
                segments.add(GraphSegment(segId++, "H_${r}_$c", haversineM(pA.lat, pA.lon, pB.lat, pB.lon), cov, listOf(pA, pB)))
            }
        }
        for (r in 0 until rows - 1) {
            for (c in 0 until cols) {
                val pA = TrackPoint(50.040 + r * 0.001, 19.820 + c * 0.0015)
                val pB = TrackPoint(50.040 + (r + 1) * 0.001, 19.820 + c * 0.0015)
                val cov = when {
                    r < 3 && c < 3 -> if (rng.nextBoolean()) 0.8 else 0.0
                    rng.nextInt(100) < 25 -> 1.0
                    else -> 0.0
                }
                segments.add(GraphSegment(segId++, "V_${r}_$c", haversineM(pA.lat, pA.lon, pB.lat, pB.lon), cov, listOf(pA, pB)))
            }
        }
        return segments
    }

    private fun buildBielanyLikeTopology(): List<GraphSegment> {
        // Simulates user's real Kraków/Bielany screenshots:
        // - Start at hub (50.044, 19.827) on mostly walked main road (Orla / Księcia Józefa)
        // - 4 short unwalked/partial dead-end side streets close to Start (100-180m)
        // - Distant unwalked neighborhood ~1.4km north
        // - One long split OSM arterial leading north (partially covered)
        val s = TrackPoint(50.0440, 19.8270)
        val e1 = TrackPoint(50.0440, 19.8285)
        val e2 = TrackPoint(50.0440, 19.8300)
        val w1 = TrackPoint(50.0440, 19.8255)
        val w2 = TrackPoint(50.0440, 19.8240)
        val cul1 = TrackPoint(50.0449, 19.8270) // Bagatela
        val cul2 = TrackPoint(50.0449, 19.8285) // Zaszkolna
        val cul3 = TrackPoint(50.0431, 19.8255) // Sępia
        val cul4 = TrackPoint(50.0431, 19.8240) // Zakręt
        val n1 = TrackPoint(50.0470, 19.8270)
        val n2 = TrackPoint(50.0500, 19.8270)
        val n3 = TrackPoint(50.0540, 19.8270)
        val n4 = TrackPoint(50.0560, 19.8270)
        val farE = TrackPoint(50.0560, 19.8310)
        val farN = TrackPoint(50.0590, 19.8310)
        val farW = TrackPoint(50.0590, 19.8270)

        return listOf(
            // Walked main road east-west
            GraphSegment(1L, "Księcia Józefa", 110.0, 1.0, listOf(s, e1)),
            GraphSegment(2L, "Księcia Józefa", 110.0, 1.0, listOf(e1, e2)),
            GraphSegment(3L, "Księcia Józefa", 110.0, 1.0, listOf(s, w1)),
            GraphSegment(4L, "Księcia Józefa", 110.0, 1.0, listOf(w1, w2)),
            // Nearby short unwalked/partial dead-ends (should be closed FIRST in local & complete_n!)
            GraphSegment(5L, "Bagatela", 100.0, 0.2, listOf(s, cul1)),
            GraphSegment(6L, "Zaszkolna", 100.0, 0.0, listOf(e1, cul2)),
            GraphSegment(7L, "Sępia", 100.0, 0.3, listOf(w1, cul3)),
            GraphSegment(8L, "Zakręt", 100.0, 0.0, listOf(w2, cul4)),
            // Long split arterial heading north (same segmentId split at n1, n2, n3!)
            GraphSegment(9L, "Orla", 1200.0, 0.0, listOf(cul1, n1, n2, n3, n4)),
            // Far unwalked loop ~1.5km north
            GraphSegment(10L, "Chełmska", 300.0, 0.0, listOf(n4, farE)),
            GraphSegment(11L, "Junacka", 330.0, 0.0, listOf(farE, farN)),
            GraphSegment(12L, "Za Skłonem", 300.0, 0.0, listOf(farN, farW)),
            GraphSegment(13L, "Zakamycze", 330.0, 0.0, listOf(farW, n4)),
        )
    }

    private fun avgDistFromStart(res: OptimalRouteDto, startLat: Double, startLon: Double): Double {
        if (res.points.isEmpty()) return 0.0
        return res.points.map { haversineM(startLat, startLon, it.lat, it.lon) }.average()
    }

    private fun jaccard(a: List<String>, b: List<String>): Double {
        val sa = a.toSet()
        val sb = b.toSet()
        val union = (sa + sb).size
        return if (union == 0) 1.0 else (sa.intersect(sb).size.toDouble() / union)
    }

    private fun printRow(label: String, res: OptimalRouteDto, startLat: Double, startLon: Double, elapsedMs: Long) {
        val avgD = avgDistFromStart(res, startLat, startLon)
        println(
            String.format(
                "| %-28s | %6.2f | %6.2f | %6.2f | %5.1f%% | %4d | %4d | %6.0fm | %4dms |",
                label,
                res.totalDistanceKm,
                res.newCoverageKm,
                res.repetitionKm,
                res.newCoverageRatio * 100.0,
                res.completedStreets.size,
                res.progressedStreets.size,
                avgD,
                elapsedMs
            )
        )
    }

    @Test
    fun `intensive benchmark across all 6 modes and multiple topologies`() {
        val header = "| Scenario / Mode              | DistKm |  NewKm |  RepKm |  New%  | Done | Prog | AvgDist |  Time |"
        val sep    = "|------------------------------|--------|--------|--------|--------|------|------|---------|-------|"

        // --- SCENARIO A: 10x10 Multi-segment named streets (180 segs, 20 streets) ---
        val multiGrid = buildMixedGrid(10, 10)
        val startA = TrackPoint(50.044, 19.826)
        val endA = TrackPoint(50.049, 19.8335)
        println("\n=== SCENARIO A: 10x10 Multi-Segment Streets (20 named streets, 180 segments) ===")
        println(header); println(sep)
        val resultsA = mutableMapOf<String, OptimalRouteDto>()
        for ((label, mode, km, end, ts) in listOf(
            listOf("complete 5km", "complete", 5.0, null, null),
            listOf("no_repeat 5km", "no_repeat", 5.0, null, null),
            listOf("local 5km", "local", 5.0, null, null),
            listOf("point_to_point 5km", "point_to_point", 5.0, endA, null),
            listOf("complete_n (N=5)", "complete_n", 5.0, null, 5),
            listOf("complete_n (N=10)", "complete_n", 5.0, null, 10),
            listOf("complete_city (20)", "complete_city", 5.0, null, 20),
        )) {
            val e = end as TrackPoint?
            val t0 = System.nanoTime()
            val res = service.optimizeFromSegments(
                segments = multiGrid,
                startLat = startA.lat,
                startLon = startA.lon,
                targetKm = km as Double,
                endLat = e?.lat,
                endLon = e?.lon,
                mode = mode as String,
                targetStreets = ts as Int?
            )
            val ms = (System.nanoTime() - t0) / 1_000_000
            resultsA[label as String] = res
            printRow(label, res, startA.lat, startA.lon, ms)
        }
        println(
            String.format(
                "Pairwise Jaccard similarity: complete vs no_repeat=%.2f, complete vs local=%.2f, local vs no_repeat=%.2f",
                jaccard(resultsA.getValue("complete 5km").streetNames, resultsA.getValue("no_repeat 5km").streetNames),
                jaccard(resultsA.getValue("complete 5km").streetNames, resultsA.getValue("local 5km").streetNames),
                jaccard(resultsA.getValue("local 5km").streetNames, resultsA.getValue("no_repeat 5km").streetNames)
            )
        )

        // --- SCENARIO B: Unique-street 10x10 grid (180 distinct streets) ---
        val uniqueGrid = buildUniqueStreetGrid(10, 10)
        println("\n=== SCENARIO B: 10x10 Unique Streets Grid (180 streets) ===")
        println(header); println(sep)
        val resultsB = mutableMapOf<String, OptimalRouteDto>()
        for ((label, mode, km, end, ts) in listOf(
            listOf("complete 3km", "complete", 3.0, null, null),
            listOf("complete 8km", "complete", 8.0, null, null),
            listOf("no_repeat 3km", "no_repeat", 3.0, null, null),
            listOf("no_repeat 8km", "no_repeat", 8.0, null, null),
            listOf("local 3km", "local", 3.0, null, null),
            listOf("local 8km", "local", 8.0, null, null),
            listOf("p2p 3km (tight)", "point_to_point", 3.0, endA, null),
            listOf("p2p 8km (generous)", "point_to_point", 8.0, endA, null),
            listOf("complete_n (N=10)", "complete_n", 5.0, null, 10),
            listOf("complete_n (N=25)", "complete_n", 5.0, null, 25),
            listOf("complete_n (N=50)", "complete_n", 5.0, null, 50),
            listOf("complete_city (all)", "complete_city", 5.0, null, 140),
        )) {
            val e = end as TrackPoint?
            val t0 = System.nanoTime()
            val res = service.optimizeFromSegments(
                segments = uniqueGrid,
                startLat = startA.lat,
                startLon = startA.lon,
                targetKm = km as Double,
                endLat = e?.lat,
                endLon = e?.lon,
                mode = mode as String,
                targetStreets = ts as Int?
            )
            val ms = (System.nanoTime() - t0) / 1_000_000
            resultsB[label as String] = res
            printRow(label, res, startA.lat, startA.lon, ms)
        }
        println(
            String.format(
                "Pairwise Jaccard (8km): complete vs no_repeat=%.2f, complete vs local=%.2f, local vs no_repeat=%.2f",
                jaccard(resultsB.getValue("complete 8km").streetNames, resultsB.getValue("no_repeat 8km").streetNames),
                jaccard(resultsB.getValue("complete 8km").streetNames, resultsB.getValue("local 8km").streetNames),
                jaccard(resultsB.getValue("local 8km").streetNames, resultsB.getValue("no_repeat 8km").streetNames)
            )
        )

        // --- SCENARIO C: Bielany-like real topology ---
        val bielany = buildBielanyLikeTopology()
        val sB = TrackPoint(50.0440, 19.8270)
        println("\n=== SCENARIO C: Bielany-like Hub + Dead-ends + Split Arterial ===")
        println(header); println(sep)
        for ((label, mode, km, ts) in listOf(
            listOf("complete 1.5km", "complete", 1.5, null),
            listOf("no_repeat 1.5km", "no_repeat", 1.5, null),
            listOf("local 1.5km", "local", 1.5, null),
            listOf("complete_n (N=4)", "complete_n", 5.0, 4),
            listOf("complete_city (9)", "complete_city", 5.0, 9),
        )) {
            val t0 = System.nanoTime()
            val res = service.optimizeFromSegments(
                segments = bielany,
                startLat = sB.lat,
                startLon = sB.lon,
                targetKm = km as Double,
                mode = mode as String,
                targetStreets = ts as Int?
            )
            val ms = (System.nanoTime() - t0) / 1_000_000
            printRow(label as String, res, sB.lat, sB.lon, ms)
            println("   -> completed=${res.completedStreets}, progressed=${res.progressedStreets}")
        }

        // --- SCENARIO D: Variant diversity (V0..V9 on complete & no_repeat) ---
        println("\n=== SCENARIO D: Variant Diversity (V0..V9) on 10x10 Unique Grid (5km) ===")
        for (mode in listOf("complete", "no_repeat", "local")) {
            val signatures = mutableSetOf<String>()
            val distances = mutableListOf<Double>()
            for (v in 0..9) {
                val res = service.optimizeFromSegments(uniqueGrid, startA.lat, startA.lon, 5.0, variant = v, mode = mode)
                signatures.add("${res.totalDistanceKm}|${res.newCoverageRatio}|${res.completedStreets.size}|${res.streetNames.take(5)}")
                distances.add(res.totalDistanceKm)
            }
            println("Mode=$mode -> unique signatures: ${signatures.size}/10, dist range: ${distances.minOrNull()}..${distances.maxOrNull()} km")
        }

        // --- SCENARIO E: Nearly finished city (90% covered, scattered 10% stubs) ---
        val sparseGrid = uniqueGrid.mapIndexed { idx, seg ->
            if (idx % 10 == 0) seg.copy(coveredRatio = 0.0) else seg.copy(coveredRatio = 1.0)
        }
        println("\n=== SCENARIO E: 90% Finished City (18 scattered unwalked stubs) ===")
        println(header); println(sep)
        for ((label, mode, km, ts) in listOf(
            listOf("complete 5km", "complete", 5.0, null),
            listOf("no_repeat 5km", "no_repeat", 5.0, null),
            listOf("local 5km", "local", 5.0, null),
            listOf("complete_n (N=10)", "complete_n", 5.0, 10),
            listOf("complete_city (18)", "complete_city", 5.0, 18),
        )) {
            val t0 = System.nanoTime()
            val res = service.optimizeFromSegments(sparseGrid, startA.lat, startA.lon, km as Double, mode = mode as String, targetStreets = ts as Int?)
            val ms = (System.nanoTime() - t0) / 1_000_000
            printRow(label as String, res, startA.lat, startA.lon, ms)
        }

        // Sanity assertion so Gradle passes while printing the complete benchmark
        assertTrue(resultsB.getValue("complete_n (N=10)").completedStreets.size >= 10)
    }
}
