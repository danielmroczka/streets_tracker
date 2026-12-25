ALTER TABLE users ADD COLUMN IF NOT EXISTS last_login_at TIMESTAMPTZ;

UPDATE users u
SET last_login_at = s.max_created_at
FROM (
    SELECT user_id, MAX(created_at) AS max_created_at
    FROM user_sessions
    GROUP BY user_id
) s
WHERE u.id = s.user_id
  AND u.last_login_at IS NULL;
