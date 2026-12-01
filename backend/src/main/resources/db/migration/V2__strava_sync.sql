CREATE TABLE strava_sync_state (
    id                INT PRIMARY KEY DEFAULT 1,
    access_token      TEXT,
    auto_sync_enabled BOOLEAN NOT NULL DEFAULT FALSE,
    status            TEXT NOT NULL DEFAULT 'IDLE',
    current_page      INT NOT NULL DEFAULT 1,
    total_estimated   INT NOT NULL DEFAULT 0,
    exported_count    INT NOT NULL DEFAULT 0,
    failed_count      INT NOT NULL DEFAULT 0,
    last_error        TEXT,
    updated_at        TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

INSERT INTO strava_sync_state (id) VALUES (1) ON CONFLICT DO NOTHING;
