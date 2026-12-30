ALTER TABLE strava_sync_state ALTER COLUMN id DROP DEFAULT;
ALTER TABLE strava_sync_state RENAME COLUMN id TO user_id;
ALTER TABLE strava_sync_state ALTER COLUMN user_id TYPE BIGINT;

DELETE FROM strava_sync_state WHERE user_id NOT IN (SELECT id FROM users);

ALTER TABLE strava_sync_state
    ADD CONSTRAINT fk_strava_sync_user
    FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE;
