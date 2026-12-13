-- Prepare activities table for multi-user support; all existing and new activities default to user_id = 1.
ALTER TABLE activities ADD COLUMN IF NOT EXISTS user_id BIGINT NOT NULL DEFAULT 1;
CREATE INDEX IF NOT EXISTS idx_activities_user_id ON activities (user_id);
