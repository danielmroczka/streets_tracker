-- Spatial index on cities.boundary for fast ST_Intersects / ST_Contains lookups
CREATE INDEX IF NOT EXISTS idx_cities_boundary ON cities USING GIST (boundary);
