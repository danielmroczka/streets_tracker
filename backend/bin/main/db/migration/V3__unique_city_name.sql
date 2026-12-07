-- Permanently merge any existing duplicate cities (case-insensitive) and enforce uniqueness
UPDATE streets s
SET city_id = keep.keep_id
FROM (
    SELECT LOWER(name) AS lname, MIN(id) AS keep_id
    FROM cities
    GROUP BY LOWER(name)
    HAVING COUNT(*) > 1
) keep
JOIN cities dup ON LOWER(dup.name) = keep.lname AND dup.id <> keep.keep_id
WHERE s.city_id = dup.id;

DELETE FROM cities a
USING cities b
WHERE a.id > b.id
  AND LOWER(a.name) = LOWER(b.name);

CREATE UNIQUE INDEX IF NOT EXISTS idx_cities_lower_name ON cities (LOWER(name));
