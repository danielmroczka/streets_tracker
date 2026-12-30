DROP MATERIALIZED VIEW IF EXISTS city_coverage_summary;

CREATE MATERIALIZED VIEW city_coverage_summary AS
WITH per_street AS (
    SELECT
        c.id AS city_id,
        c.name AS city_name,
        c.country,
        s.id AS street_id,
        COALESCE(SUM(seg.length_m), 0.0) AS street_total_m,
        COALESCE(SUM(seg.length_m * COALESCE(cov.covered_ratio, 0.0)), 0.0) AS street_covered_m
    FROM cities c
    LEFT JOIN streets s ON s.city_id = c.id AND COALESCE(s.excluded, FALSE) = FALSE
    LEFT JOIN street_segments seg ON seg.street_id = s.id
    LEFT JOIN street_coverage cov ON cov.segment_id = seg.id
    GROUP BY c.id, c.name, c.country, s.id
)
SELECT
    city_id,
    city_name,
    country,
    COUNT(street_id) AS total_streets,
    COUNT(street_id) FILTER (
        WHERE street_total_m > 0.0 AND (street_covered_m / street_total_m) >= 0.99
    ) AS covered_streets,
    COALESCE(SUM(street_total_m), 0.0) AS total_length_m,
    COALESCE(SUM(street_covered_m), 0.0) AS covered_length_m
FROM per_street
GROUP BY city_id, city_name, country;

CREATE UNIQUE INDEX IF NOT EXISTS idx_city_coverage_summary_city_id ON city_coverage_summary (city_id);
