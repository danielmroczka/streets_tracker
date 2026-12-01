CREATE EXTENSION IF NOT EXISTS postgis;

-- Cities / regions loaded from OSM
CREATE TABLE cities (
    id          BIGSERIAL PRIMARY KEY,
    name        TEXT NOT NULL,
    country     TEXT,
    boundary    GEOMETRY(MultiPolygon, 4326),
    created_at  TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Logical streets (grouped by name + city)
CREATE TABLE streets (
    id          BIGSERIAL PRIMARY KEY,
    city_id     BIGINT NOT NULL REFERENCES cities(id) ON DELETE CASCADE,
    name        TEXT NOT NULL,
    highway     TEXT,
    total_length_m DOUBLE PRECISION NOT NULL DEFAULT 0
);

CREATE INDEX idx_streets_city_name ON streets(city_id, name);

-- Individual OSM street segments (LineString in WGS84 / 4326)
CREATE TABLE street_segments (
    id          BIGSERIAL PRIMARY KEY,
    street_id   BIGINT NOT NULL REFERENCES streets(id) ON DELETE CASCADE,
    osm_way_id  BIGINT,
    geom        GEOMETRY(LineString, 4326) NOT NULL,
    length_m    DOUBLE PRECISION NOT NULL
);

CREATE INDEX idx_street_segments_geom ON street_segments USING GIST (geom);
CREATE INDEX idx_street_segments_street_id ON street_segments(street_id);

-- Imported GPX / Strava activities
CREATE TABLE activities (
    id              BIGSERIAL PRIMARY KEY,
    external_id     TEXT,
    file_hash       CHAR(64) NOT NULL UNIQUE,
    name            TEXT,
    activity_type   TEXT,
    started_at      TIMESTAMPTZ,
    distance_m      DOUBLE PRECISION,
    -- Simplified geometry (Douglas-Peucker) for disk-optimal storage
    geom            GEOMETRY(LineString, 4326) NOT NULL,
    imported_at     TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_activities_geom ON activities USING GIST (geom);
CREATE INDEX idx_activities_started_at ON activities(started_at);

-- Precomputed coverage per street segment (0.0 to 1.0 fractions along the segment)
CREATE TABLE street_coverage (
    segment_id      BIGINT PRIMARY KEY REFERENCES street_segments(id) ON DELETE CASCADE,
    covered_ratio   DOUBLE PRECISION NOT NULL DEFAULT 0.0,
    covered_geom    GEOMETRY(MultiLineString, 4326),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
