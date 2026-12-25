-- Change file_hash uniqueness from global to per-user so multiple users can import the same GPX/FIT/TCX files.
ALTER TABLE activities DROP CONSTRAINT IF EXISTS activities_file_hash_key;
ALTER TABLE activities ADD CONSTRAINT uq_activities_user_file_hash UNIQUE (user_id, file_hash);
