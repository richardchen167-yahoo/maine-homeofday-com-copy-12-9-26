/*
# Montana (SI=MT) turnkey part 1/4: extensions + shared tables

1. Extensions: cube, earthdistance, pg_trgm, pg_cron, pg_net, postgis.
2. New tables: state_listing_urls, zip_to_state, locations_cache, daily_state_features, home_counts_cache — shared infrastructure for the state site.
3. Security: RLS enabled on each table with public-read policies per the shared 12-1-26 turnkey template; grants included in the SQL.
4. Notes: Idempotent; safe to re-run. Source: supabase/turnkey_setup-12-1-26.sql sections 0-6.
*/

-- ============================================================
-- 0. Extensions
-- ============================================================
CREATE EXTENSION IF NOT EXISTS cube WITH SCHEMA extensions;
CREATE EXTENSION IF NOT EXISTS earthdistance;
CREATE EXTENSION IF NOT EXISTS pg_trgm;
CREATE EXTENSION IF NOT EXISTS pg_cron;
CREATE EXTENSION IF NOT EXISTS pg_net;
CREATE EXTENSION IF NOT EXISTS postgis;


-- ============================================================
-- 1. state_listing_urls table
-- ============================================================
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

DROP POLICY IF EXISTS "anon_write_state_listing_urls" ON state_listing_urls;
CREATE POLICY "anon_write_state_listing_urls" ON state_listing_urls
  FOR ALL TO anon, authenticated USING (true) WITH CHECK (true);

-- ============================================================
-- 2. zip_to_state table
-- ============================================================
CREATE TABLE IF NOT EXISTS zip_to_state (
  zip_code text PRIMARY KEY,
  state text NOT NULL
);

ALTER TABLE zip_to_state ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "public_read_zip_to_state" ON zip_to_state;
CREATE POLICY "public_read_zip_to_state"
  ON zip_to_state FOR SELECT TO anon, authenticated USING (true);

GRANT SELECT ON zip_to_state TO anon, authenticated;

-- ============================================================
-- 3. locations_cache table
-- ============================================================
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

-- ============================================================
-- 4. daily_state_features table
-- ============================================================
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

-- ============================================================
-- 5. home_counts_cache table
-- ============================================================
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

-- ============================================================
-- 6. resolve_state_from_zip(p_zip)
-- ============================================================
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

-- ============================================================
-- 7. refresh_locations_cache(p_state)
-- ============================================================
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
      'INSERT INTO locations_cache (state, county_name, city, listing_count)
       SELECT $1, COALESCE(trim("source_county"), ''''), COALESCE(trim("city"), ''''), COUNT(*)::bigint
       FROM %I
       WHERE "source_county" IS NOT NULL AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
       GROUP BY trim("source_county"), trim("city")',
      v_state) USING v_state;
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
        'INSERT INTO locations_cache (state, county_name, city, listing_count)
         SELECT $1, COALESCE(trim("source_county"), ''''), COALESCE(trim("city"), ''''), COUNT(*)::bigint
         FROM %I
         WHERE "source_county" IS NOT NULL AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
         GROUP BY trim("source_county"), trim("city")',
        v_state) USING v_state;
    END LOOP;
  END IF;
END;
$func$;

GRANT EXECUTE ON FUNCTION refresh_locations_cache(text) TO service_role;
