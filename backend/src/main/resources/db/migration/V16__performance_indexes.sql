-- V16: Performance indexes for coverage joins, Valhalla way lookups, and per-user activity paging
CREATE INDEX IF NOT EXISTS idx_street_coverage_segment_id ON street_coverage (segment_id);
CREATE INDEX IF NOT EXISTS idx_street_segments_osm_way_id ON street_segments (osm_way_id) WHERE osm_way_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_activities_external_id ON activities (external_id) WHERE external_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_activities_user_started ON activities (user_id, started_at DESC NULLS LAST, id DESC);
