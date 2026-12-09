/*
# Cache ranked location counts for reliable startup selection

## Summary
1. Adds a `listing_count` value to the existing `locations_cache` table.
2. Calculates each state/county/city count once from the three home sources and stores it in the cache.
3. Rewrites `get_ranked_locations()` to read the small cache instead of rescanning the full home tables on every page load.
4. Adds an index for the ranking order used by the cascading selector.

## Modified table
- `locations_cache.listing_count` — total number of eligible listings for the cached state, county, and city combination.

## Security
- No new data is exposed. The existing public read policy on `locations_cache` remains unchanged.
- The ranking function remains `SECURITY DEFINER`, read-only, and available to anonymous and authenticated viewers.

## Important notes
1. This is a performance-only change and does not delete or rename any data.
2. The cached counts represent the current catalog when this migration runs.
3. The frontend can now select a valid highest-volume city without waiting for a full-table aggregation.
*/

ALTER TABLE locations_cache
  ADD COLUMN IF NOT EXISTS listing_count bigint NOT NULL DEFAULT 0;

WITH source_counts AS (
  SELECT
    dc.state::text AS state,
    COALESCE(dc.county, '')::text AS county_name,
    h.county::text AS city,
    count(*)::bigint AS listing_count
  FROM homes h
  INNER JOIN discovered_cities dc
    ON dc.name = h.county
   AND dc.active = true
  WHERE h.image_url IS NOT NULL
  GROUP BY dc.state, dc.county, h.county

  UNION ALL

  SELECT
    h2.state::text,
    h2.county::text,
    h2.city::text,
    count(*)::bigint
  FROM homes2 h2
  WHERE h2."streetviewurl1" IS NOT NULL
  GROUP BY h2.state, h2.county, h2.city

  UNION ALL

  SELECT
    h3."State"::text,
    h3.county::text,
    h3.city::text,
    count(*)::bigint
  FROM homes3 h3
  WHERE h3."streetviewurl1" IS NOT NULL
  GROUP BY h3."State", h3.county, h3.city
), totals AS (
  SELECT state, county_name, city, sum(listing_count)::bigint AS listing_count
  FROM source_counts
  WHERE state <> '' AND city <> ''
  GROUP BY state, county_name, city
)
UPDATE locations_cache AS cache
SET listing_count = totals.listing_count
FROM totals
WHERE cache.state = totals.state
  AND cache.county_name = totals.county_name
  AND cache.city = totals.city;

CREATE INDEX IF NOT EXISTS idx_locations_cache_listing_count
  ON locations_cache (listing_count DESC, state, county_name, city);

CREATE OR REPLACE FUNCTION get_ranked_locations()
RETURNS TABLE (
  state text,
  county_name text,
  city text,
  listing_count bigint
)
LANGUAGE sql
SECURITY DEFINER STABLE SET search_path = public
AS $$
  SELECT cache.state, cache.county_name, cache.city, cache.listing_count
  FROM locations_cache AS cache
  WHERE cache.state <> '' AND cache.city <> ''
  ORDER BY cache.listing_count DESC, cache.state, cache.county_name, cache.city;
$$;

GRANT EXECUTE ON FUNCTION get_ranked_locations() TO anon, authenticated;
NOTIFY pgrst, 'reload schema';