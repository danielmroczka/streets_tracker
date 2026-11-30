package com.streetstracker.coverage

import org.slf4j.LoggerFactory
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.stereotype.Service

data class StreetCoverageDto(
    val streetId: Long,
    val streetName: String,
    val highway: String?,
    val totalLengthM: Double,
    val coveredLengthM: Double,
    val remainingLengthM: Double,
    val coveredRatio: Double,
    val distanceToUserM: Double? = null
)

data class RecalculateSummary(
    val segmentsUpdated: Int
)

data class CityCoverageDto(
    val cityId: Long,
    val cityName: String,
    val country: String?,
    val totalStreets: Int,
    val totalLengthM: Double,
    val coveredLengthM: Double,
    val coveredRatio: Double
)

@Service
class StreetCoverageService(
    private val jdbcTemplate: JdbcTemplate
) {
    private val log = LoggerFactory.getLogger(javaClass)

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
                SELECT ST_Union(ST_Buffer(act.geom::geography, 20.0)::geometry) AS union_geom
                FROM activities act
                WHERE ST_DWithin(seg.geom::geography, act.geom::geography, 20.0)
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

    fun getCurrentStreet(lat: Double, lon: Double): StreetCoverageDto? {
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
            LEFT JOIN street_coverage cov ON cov.segment_id = seg.id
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
        }, lon, lat, lon, lat).firstOrNull()
    }

    fun getNearbyStreets(lat: Double, lon: Double, radiusMeters: Double = 300.0): List<StreetCoverageDto> {
        val sql = """
            SELECT
                s.id AS street_id,
                s.name AS street_name,
                s.highway,
                s.total_length_m,
                COALESCE(SUM(seg.length_m * COALESCE(cov.covered_ratio, 0.0)), 0.0) AS covered_length_m,
                MIN(ST_Distance(seg.geom::geography, ST_SetSRID(ST_MakePoint(?, ?), 4326)::geography)) AS distance_to_user_m
            FROM street_segments seg
            JOIN streets s ON s.id = seg.street_id
            LEFT JOIN street_coverage cov ON cov.segment_id = seg.id
            WHERE ST_DWithin(seg.geom::geography, ST_SetSRID(ST_MakePoint(?, ?), 4326)::geography, ?)
            GROUP BY s.id, s.name, s.highway, s.total_length_m
            ORDER BY distance_to_user_m ASC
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
        }, lon, lat, lon, lat, radiusMeters)
    }

    fun getCityCoverageSummaries(): List<CityCoverageDto> {
        val sql = """
            SELECT
                c.id AS city_id,
                c.name AS city_name,
                c.country,
                COUNT(DISTINCT s.id) AS total_streets,
                COALESCE(SUM(seg.length_m), 0.0) AS total_length_m,
                COALESCE(SUM(seg.length_m * COALESCE(cov.covered_ratio, 0.0)), 0.0) AS covered_length_m
            FROM cities c
            LEFT JOIN streets s ON s.city_id = c.id
            LEFT JOIN street_segments seg ON seg.street_id = s.id
            LEFT JOIN street_coverage cov ON cov.segment_id = seg.id
            GROUP BY c.id, c.name, c.country
            ORDER BY c.name ASC
        """.trimIndent()

        return jdbcTemplate.query(sql) { rs, _ ->
            val total = rs.getDouble("total_length_m")
            val covered = rs.getDouble("covered_length_m").coerceAtMost(total)
            CityCoverageDto(
                cityId = rs.getLong("city_id"),
                cityName = rs.getString("city_name"),
                country = rs.getString("country"),
                totalStreets = rs.getInt("total_streets"),
                totalLengthM = total,
                coveredLengthM = covered,
                coveredRatio = if (total > 0) covered / total else 0.0
            )
        }
    }
}
