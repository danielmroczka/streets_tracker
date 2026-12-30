CREATE TABLE IF NOT EXISTS user_favorite_cities (
    user_id    BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    city_id    BIGINT NOT NULL REFERENCES cities(id) ON DELETE CASCADE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (user_id, city_id)
);

CREATE INDEX IF NOT EXISTS idx_user_favorite_cities_user_id
    ON user_favorite_cities(user_id);
