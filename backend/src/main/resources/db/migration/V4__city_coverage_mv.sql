CREATE MATERIALIZED VIEW IF NOT EXISTS city_coverage_summary AS
SELECT
    c.id AS city_id,
    c.name AS city_name,
    c.country,
    COUNT(DISTINCT s.id) AS total_streets,
    COUNT(DISTINCT CASE WHEN cov.covered_ratio >= 0.99 THEN s.id END) AS covered_streets,
    COALESCE(SUM(seg.length_m), 0.0) AS total_length_m,
    COALESCE(SUM(seg.length_m * COALESCE(cov.covered_ratio, 0.0)), 0.0) AS covered_length_m
FROM cities c
LEFT JOIN streets s ON s.city_id = c.id
LEFT JOIN street_segments seg ON seg.street_id = s.id
LEFT JOIN street_coverage cov ON cov.segment_id = seg.id
GROUP BY c.id, c.name, c.country;

CREATE UNIQUE INDEX IF NOT EXISTS idx_city_coverage_summary_city_id ON city_coverage_summary (city_id);
