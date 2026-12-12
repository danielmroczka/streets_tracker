-- Allow same city name in different countries
DROP INDEX IF EXISTS idx_cities_lower_name;
CREATE UNIQUE INDEX IF NOT EXISTS idx_cities_lower_name_country
    ON cities (LOWER(name), LOWER(COALESCE(country, '')));

-- Persistent tracking of auto-discovery grid cells for idempotent retries & error learning
CREATE TABLE IF NOT EXISTS city_discovery_cells (
    cell_key TEXT PRIMARY KEY,
    status TEXT NOT NULL,
    attempt_count INT NOT NULL DEFAULT 0,
    next_retry_at TIMESTAMPTZ,
    last_error TEXT,
    city_name TEXT,
    country TEXT,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_city_discovery_cells_retry
    ON city_discovery_cells (status, next_retry_at);
