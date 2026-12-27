-- Non-countable walkable OSM ways (unnamed streets, roundabouts, service, path, track, cycleway, steps, links)
-- used strictly for routing graph connectivity so named city streets are not stranded as disconnected islands.
CREATE TABLE routing_connectors (
    id          BIGSERIAL PRIMARY KEY,
    city_id     BIGINT NOT NULL REFERENCES cities(id) ON DELETE CASCADE,
    osm_way_id  BIGINT,
    highway     TEXT,
    geom        GEOMETRY(LineString, 4326) NOT NULL,
    length_m    DOUBLE PRECISION NOT NULL
);

CREATE INDEX idx_routing_connectors_city_id ON routing_connectors(city_id);
CREATE INDEX idx_routing_connectors_geom ON routing_connectors USING GIST (geom);
CREATE UNIQUE INDEX idx_routing_connectors_city_osm_way
    ON routing_connectors(city_id, osm_way_id)
    WHERE osm_way_id IS NOT NULL;
