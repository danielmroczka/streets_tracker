-- Composite indexes for fast per-user duplicate detection during activity imports.
CREATE INDEX IF NOT EXISTS idx_activities_user_file_hash ON activities (user_id, file_hash);
CREATE INDEX IF NOT EXISTS idx_activities_user_started_at ON activities (user_id, started_at) WHERE started_at IS NOT NULL;
