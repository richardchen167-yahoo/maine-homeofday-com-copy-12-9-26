/*
# Kentucky New-Schema Infrastructure — Part 1

## Summary
Rebuilds the shared infrastructure tables, RLS policies, and read-only RPC
functions for the Home of Day app, adapted to the NEW Kentucky table schema.

The KY table was re-imported with different column names:
  OLD: OID_, State, County, Post_City, AddNo_Full, StNam_Full, Zip_Code, Latitude, Longitude
  NEW: id, source_county, hash, number, street, unit, city, district, region, postcode, latitude, longitude

All RPC functions that read the state table are rewritten to use the new
column names. The state-agnostic design is preserved: functions accept p_state
and dynamically query the table named by that 2-letter code.

## New Tables
- state_listing_urls: state registry with subdomain URLs
- zip_to_state: ZIP-to-state lookup for cross-state redirects
- locations_cache: cached location/county/city listing counts per state
- daily_state_features: daily featured listing per location per state
- home_counts_cache: total listing count per state

## Security
- RLS enabled on all tables
- Public read (anon + authenticated) on all tables
- service_role write on daily_state_features and cache tables

## Functions Created
- resolve_state_from_zip: instant ZIP-to-state lookup
- refresh_locations_cache: rebuilds locations_cache for a state
- get_all_locations: returns all locations for a state
- get_ranked_locations: returns locations sorted by listing count
- get_total_homes_count: returns total listing count for a state
- count_homes_for_location: returns count for a specific state/county/city
*/

CREATE EXTENSION IF NOT EXISTS pg_trgm;

-- 1. state_listing_urls
CREATE TABLE IF NOT EXISTS state_listing_urls (
  state text PRIMARY KEY,
  state_full text NOT NULL DEFAULT '',
  listings text NOT NULL DEFAULT '0',
  url text NOT NULL DEFAULT ''
);
ALTER TABLE state_listing_urls ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "anon_read_state_listing_urls" ON state_listing_urls;
CREATE POLICY "anon_read_state_listing_urls" ON state_listing_urls
  FOR SELECT TO anon, authenticated USING (true);
GRANT SELECT ON state_listing_urls TO anon, authenticated;

-- 2. zip_to_state
CREATE TABLE IF NOT EXISTS zip_to_state (
  zip_code text PRIMARY KEY,
  state text NOT NULL
);
ALTER TABLE zip_to_state ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "public_read_zip_to_state" ON zip_to_state;
CREATE POLICY "public_read_zip_to_state"
  ON zip_to_state FOR SELECT TO anon, authenticated USING (true);
GRANT SELECT ON zip_to_state TO anon, authenticated;

-- 3. locations_cache
CREATE TABLE IF NOT EXISTS locations_cache (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  state text NOT NULL,
  county_name text NOT NULL DEFAULT '',
  city text NOT NULL DEFAULT '',
  created_at timestamptz DEFAULT now(),
  listing_count bigint NOT NULL DEFAULT 0
);
CREATE UNIQUE INDEX IF NOT EXISTS idx_locations_cache_unique
  ON locations_cache (state, county_name, city);
CREATE INDEX IF NOT EXISTS idx_locations_cache_state
  ON locations_cache (state);
CREATE INDEX IF NOT EXISTS idx_locations_cache_state_county
  ON locations_cache (state, county_name);
ALTER TABLE locations_cache ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "anon_read_locations_cache" ON locations_cache;
CREATE POLICY "anon_read_locations_cache" ON locations_cache
  FOR SELECT TO anon, authenticated USING (true);
GRANT SELECT ON locations_cache TO anon, authenticated;

-- 4. daily_state_features
CREATE TABLE IF NOT EXISTS daily_state_features (
  feature_date date NOT NULL,
  state text NOT NULL,
  county_name text NOT NULL,
  city text NOT NULL,
  home_id text NOT NULL,
  content text NOT NULL,
  image_url text,
  image_url2 text,
  image_url3 text,
  listing_url text,
  latitude double precision,
  longitude double precision,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (feature_date, state, county_name, city)
);
CREATE INDEX IF NOT EXISTS idx_daily_state_features_location
  ON daily_state_features (state, county_name, city, feature_date DESC);
ALTER TABLE daily_state_features ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Public can read daily state features" ON daily_state_features;
CREATE POLICY "Public can read daily state features"
  ON daily_state_features FOR SELECT TO anon, authenticated USING (true);
DROP POLICY IF EXISTS "Service can insert daily state features" ON daily_state_features;
CREATE POLICY "Service can insert daily state features"
  ON daily_state_features FOR INSERT TO service_role WITH CHECK (true);
DROP POLICY IF EXISTS "Service can update daily state features" ON daily_state_features;
CREATE POLICY "Service can update daily state features"
  ON daily_state_features FOR UPDATE TO service_role USING (true) WITH CHECK (true);
DROP POLICY IF EXISTS "Service can delete daily state features" ON daily_state_features;
CREATE POLICY "Service can delete daily state features"
  ON daily_state_features FOR DELETE TO service_role USING (true);

-- 5. home_counts_cache
CREATE TABLE IF NOT EXISTS home_counts_cache (
  source text PRIMARY KEY,
  listing_count bigint NOT NULL DEFAULT 0,
  refreshed_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE home_counts_cache ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "public_read_home_counts_cache" ON home_counts_cache;
CREATE POLICY "public_read_home_counts_cache"
  ON home_counts_cache FOR SELECT TO anon, authenticated USING (true);
GRANT SELECT ON home_counts_cache TO anon, authenticated;

-- 6. resolve_state_from_zip
CREATE OR REPLACE FUNCTION resolve_state_from_zip(p_zip text)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT state FROM zip_to_state WHERE zip_code = trim(p_zip)
  UNION ALL
  SELECT state FROM zip_to_state
  WHERE zip_code = left(trim(p_zip), 3)
  LIMIT 1;
$$;
GRANT EXECUTE ON FUNCTION resolve_state_from_zip(text) TO anon, authenticated;

-- 7. refresh_locations_cache
-- NEW SCHEMA: uses source_county, city, latitude, longitude instead of County, Post_City
CREATE OR REPLACE FUNCTION refresh_locations_cache(p_state text DEFAULT NULL)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $func$
DECLARE
  v_state text;
  v_table_exists boolean;
BEGIN
  IF p_state IS NOT NULL THEN
    v_state := upper(trim(p_state));
    SELECT EXISTS (
      SELECT 1 FROM information_schema.tables
      WHERE table_schema = 'public' AND table_name = v_state
    ) INTO v_table_exists;
    IF NOT v_table_exists THEN
      RAISE NOTICE 'No data table found for state %', v_state;
      RETURN;
    END IF;
    DELETE FROM locations_cache WHERE state = v_state;
    EXECUTE format(
      $sql$INSERT INTO locations_cache (state, county_name, city, listing_count)
       SELECT
         '%s' AS state,
         COALESCE(trim(source_county), '') AS county_name,
         COALESCE(trim(city), '') AS city,
         COUNT(*)::bigint AS listing_count
       FROM %I
       WHERE source_county IS NOT NULL AND latitude IS NOT NULL AND longitude IS NOT NULL
       GROUP BY trim(source_county), trim(city)$sql$,
      v_state, v_state
    );
  ELSE
    FOR v_state IN
      SELECT DISTINCT upper(trim(state)) AS st
      FROM state_listing_urls
      WHERE upper(trim(state)) IN (
        SELECT table_name FROM information_schema.tables
        WHERE table_schema = 'public' AND table_type = 'BASE TABLE'
      )
    LOOP
      DELETE FROM locations_cache WHERE state = v_state;
      EXECUTE format(
        $sql$INSERT INTO locations_cache (state, county_name, city, listing_count)
         SELECT
           '%s' AS state,
           COALESCE(trim(source_county), '') AS county_name,
           COALESCE(trim(city), '') AS city,
           COUNT(*)::bigint AS listing_count
         FROM %I
         WHERE source_county IS NOT NULL AND latitude IS NOT NULL AND longitude IS NOT NULL
         GROUP BY trim(source_county), trim(city)$sql$,
        v_state, v_state
      );
    END LOOP;
  END IF;
END;
$func$;
GRANT EXECUTE ON FUNCTION refresh_locations_cache(text) TO service_role;

-- 8. get_all_locations
CREATE OR REPLACE FUNCTION get_all_locations(p_state text DEFAULT NULL)
RETURNS TABLE (state text, county_name text, city text)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT lc.state, lc.county_name, lc.city
  FROM locations_cache lc
  WHERE (p_state IS NULL OR lc.state = upper(trim(p_state)))
  ORDER BY lc.state, lc.county_name, lc.city;
$$;
GRANT EXECUTE ON FUNCTION get_all_locations(text) TO anon, authenticated;

-- 9. get_ranked_locations
CREATE OR REPLACE FUNCTION get_ranked_locations(p_state text DEFAULT NULL)
RETURNS TABLE (state text, county_name text, city text, listing_count bigint)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT lc.state, lc.county_name, lc.city, lc.listing_count
  FROM locations_cache lc
  WHERE (p_state IS NULL OR lc.state = upper(trim(p_state)))
  ORDER BY lc.listing_count DESC, lc.state, lc.county_name, lc.city;
$$;
GRANT EXECUTE ON FUNCTION get_ranked_locations(text) TO anon, authenticated;

-- 10. get_total_homes_count
CREATE OR REPLACE FUNCTION get_total_homes_count(p_state text DEFAULT NULL)
RETURNS bigint
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT COALESCE(SUM(listing_count), 0)::bigint
  FROM locations_cache
  WHERE (p_state IS NULL OR state = upper(trim(p_state)));
$$;
GRANT EXECUTE ON FUNCTION get_total_homes_count(text) TO anon, authenticated;

-- 11. count_homes_for_location
CREATE OR REPLACE FUNCTION count_homes_for_location(
  p_state text DEFAULT NULL,
  p_county_name text DEFAULT NULL,
  p_city text DEFAULT NULL
)
RETURNS TABLE (source text, total_count bigint)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $function$
  SELECT
    'homes1'::text AS source,
    COALESCE(SUM(lc.listing_count), 0)::bigint AS total_count
  FROM public.locations_cache lc
  WHERE (p_state IS NULL OR lc.state = upper(trim(p_state)))
    AND (p_county_name IS NULL OR lc.county_name = trim(p_county_name))
    AND (
      NULLIF(lower(trim(p_city)), '') IS NULL
      OR lower(trim(p_city)) IN ('not stated', 'unknown', 'n/a')
      OR NOT EXISTS (
        SELECT 1
        FROM public.locations_cache usable
        WHERE usable.state = upper(trim(p_state))
          AND usable.county_name = trim(p_county_name)
          AND usable.city IS NOT NULL
          AND lower(trim(usable.city)) NOT IN ('', 'not stated', 'unknown', 'n/a')
      )
      OR lc.city = trim(p_city)
    );
$function$;
GRANT EXECUTE ON FUNCTION count_homes_for_location(text, text, text) TO anon, authenticated;

NOTIFY pgrst, 'reload schema';
