-- Make street_coverage per-user while keeping cities, streets, and street_segments shared.
-- All existing coverage rows are assigned to user_id = 1 (the first registered user / admin).

ALTER TABLE street_coverage
    ADD COLUMN IF NOT EXISTS user_id BIGINT NOT NULL DEFAULT 1;

DO $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM pg_constraint
        WHERE conname = 'street_coverage_pkey'
          AND conrelid = 'street_coverage'::regclass
    ) THEN
        ALTER TABLE street_coverage DROP CONSTRAINT street_coverage_pkey;
    END IF;
END $$;

ALTER TABLE street_coverage
    ADD PRIMARY KEY (user_id, segment_id);

CREATE INDEX IF NOT EXISTS idx_street_coverage_user_id ON street_coverage (user_id);

-- Ensure the first user (id = 1) always holds the ADMIN role.
UPDATE users SET role = 'ADMIN' WHERE id = 1;
