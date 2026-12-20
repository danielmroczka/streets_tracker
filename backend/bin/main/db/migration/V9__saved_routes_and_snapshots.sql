CREATE TABLE IF NOT EXISTS saved_routes (
    id BIGSERIAL PRIMARY KEY,
    name TEXT NOT NULL,
    mode VARCHAR(32) NOT NULL DEFAULT 'complete',
    target_km DOUBLE PRECISION NOT NULL DEFAULT 5.0,
    total_distance_km DOUBLE PRECISION NOT NULL DEFAULT 0.0,
    new_coverage_km DOUBLE PRECISION NOT NULL DEFAULT 0.0,
    points_json TEXT NOT NULL,
    notes TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS city_coverage_snapshots (
    id BIGSERIAL PRIMARY KEY,
    city_id BIGINT NOT NULL REFERENCES cities(id) ON DELETE CASCADE,
    snapshot_date DATE NOT NULL DEFAULT CURRENT_DATE,
    total_streets INTEGER NOT NULL,
    covered_streets INTEGER NOT NULL,
    total_length_m DOUBLE PRECISION NOT NULL,
    covered_length_m DOUBLE PRECISION NOT NULL,
    UNIQUE (city_id, snapshot_date)
);

CREATE INDEX IF NOT EXISTS idx_city_coverage_snapshots_city_date
    ON city_coverage_snapshots (city_id, snapshot_date);
