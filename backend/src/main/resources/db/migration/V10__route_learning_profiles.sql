CREATE TABLE IF NOT EXISTS route_learning_profiles (
    profile_key            TEXT PRIMARY KEY,
    mode                   TEXT NOT NULL,
    density_bucket         TEXT NOT NULL,
    samples                INT NOT NULL DEFAULT 0,
    best_score             DOUBLE PRECISION NOT NULL DEFAULT 0.0,
    avg_new_ratio          DOUBLE PRECISION NOT NULL DEFAULT 0.0,
    new_reward_mult        DOUBLE PRECISION NOT NULL DEFAULT 1.0,
    repetition_mult        DOUBLE PRECISION NOT NULL DEFAULT 1.0,
    completion_bonus_mult  DOUBLE PRECISION NOT NULL DEFAULT 1.0,
    proximity_mult         DOUBLE PRECISION NOT NULL DEFAULT 1.0,
    last_updated           TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
