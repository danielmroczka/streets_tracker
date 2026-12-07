-- Add performance indexes for foot-only activities and coverage querying
CREATE INDEX IF NOT EXISTS idx_activities_foot_geom ON activities USING GIST (geom)
WHERE LOWER(TRIM(COALESCE(activity_type, ''))) IN ('walk', 'walking', 'run', 'running', 'hike', 'hiking', 'trail_run', 'trail run', 'trailrun', 'virtualrun');

CREATE INDEX IF NOT EXISTS idx_street_coverage_covered_ratio ON street_coverage (covered_ratio);

-- Recreate city_coverage_summary materialized view with accurate whole-street coverage aggregation
DROP MATERIALIZED VIEW IF EXISTS city_coverage_summary;

CREATE MATERIALIZED VIEW city_coverage_summary AS
WITH street_stats AS (
    SELECT
        s.city_id,
        s.id AS street_id,
        SUM(seg.length_m) AS street_len,
        SUM(seg.length_m * COALESCE(cov.covered_ratio, 0.0)) AS street_cov_len
    FROM streets s
    JOIN street_segments seg ON seg.street_id = s.id
    LEFT JOIN street_coverage cov ON cov.segment_id = seg.id
    GROUP BY s.city_id, s.id
)
SELECT
    c.id AS city_id,
    c.name AS city_name,
    c.country,
    COUNT(st.street_id)::int AS total_streets,
    COUNT(CASE WHEN st.street_len > 0 AND (st.street_cov_len / st.street_len) >= 0.99 THEN 1 END)::int AS covered_streets,
    COALESCE(SUM(st.street_len), 0.0)::float8 AS total_length_m,
    COALESCE(SUM(st.street_cov_len), 0.0)::float8 AS covered_length_m
FROM cities c
LEFT JOIN street_stats st ON st.city_id = c.id
GROUP BY c.id, c.name, c.country;

CREATE UNIQUE INDEX IF NOT EXISTS idx_city_coverage_summary_city_id ON city_coverage_summary (city_id);
