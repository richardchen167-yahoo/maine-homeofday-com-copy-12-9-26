/*
# Create pre-materialized locations cache for instant State/County/City dropdown

## Problem
The `get_all_locations()` RPC scans 250K+ rows across homes2 and homes3 
with no indexes on state/county/city, causing a statement timeout (57014).
The browser sees a 500 error and the dropdowns stay empty.

## Solution
1. Create a `locations_cache` table with just state, county_name, city columns.
2. Populate it with the 120 distinct location rows from all three sources.
3. Rewrite `get_all_locations()` to SELECT from `locations_cache` (instant, ~120 rows).
4. Add indexes on homes2 and homes3 for state/county/city for future query use.
5. Grant anon + authenticated SELECT on `locations_cache`.

## Security
- RLS enabled on `locations_cache` with anon+authenticated SELECT policy 
  (data is intentionally public — it's just location names for dropdowns)
- No sensitive property data exposed
*/

-- 1. Create the cache table
CREATE TABLE IF NOT EXISTS locations_cache (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  state text NOT NULL,
  county_name text NOT NULL DEFAULT '',
  city text NOT NULL,
  created_at timestamptz DEFAULT now()
);

ALTER TABLE locations_cache ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "anon_select_locations_cache" ON locations_cache;
CREATE POLICY "anon_select_locations_cache" ON locations_cache
  FOR SELECT TO anon, authenticated USING (true);

GRANT SELECT ON locations_cache TO anon, authenticated;

-- 2. Populate it with distinct locations from all three sources
INSERT INTO locations_cache (state, county_name, city)
SELECT DISTINCT
  dc.state,
  COALESCE(dc.county, '') AS county_name,
  h.county AS city
FROM homes h
INNER JOIN discovered_cities dc ON dc.name = h.county AND dc.active = true
WHERE dc.state IS NOT NULL AND dc.state <> ''
  AND h.county IS NOT NULL AND h.county <> ''

UNION

SELECT DISTINCT
  h2.state,
  COALESCE(h2.county, '') AS county_name,
  h2.city
FROM homes2 h2
WHERE h2.state IS NOT NULL AND h2.state <> ''
  AND h2.county IS NOT NULL AND h2.county <> ''
  AND h2.city IS NOT NULL AND h2.city <> ''

UNION

SELECT DISTINCT
  h3."State" AS state,
  COALESCE(h3.county, '') AS county_name,
  h3.city
FROM homes3 h3
WHERE h3."State" IS NOT NULL AND h3."State" <> ''
  AND h3.county IS NOT NULL AND h3.county <> ''
  AND h3.city IS NOT NULL AND h3.city <> ''

ON CONFLICT DO NOTHING;

-- 3. Rewrite get_all_locations() to read from the cache (instant)
CREATE OR REPLACE FUNCTION get_all_locations()
RETURNS TABLE (
  state text,
  county_name text,
  city text
)
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT state, county_name, city
  FROM locations_cache
  ORDER BY state, county_name, city;
$$;

GRANT EXECUTE ON FUNCTION get_all_locations() TO anon, authenticated;

-- 4. Add indexes on homes2 and homes3 for future filtered queries
CREATE INDEX IF NOT EXISTS idx_homes2_state_county_city ON homes2 (state, county, city);
CREATE INDEX IF NOT EXISTS idx_homes3_state_county_city ON homes3 ("State", county, city);

-- 5. Refresh API schema
NOTIFY pgrst, 'reload schema';
