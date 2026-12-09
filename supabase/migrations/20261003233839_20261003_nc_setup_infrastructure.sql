/*
# NC State Setup: Shared Infrastructure

1. Purpose
- Create the shared tables needed for the state-agnostic platform: locations_cache, state_listing_urls, daily_state_features, home_counts_cache.
- These tables support all registered states. No per-state tables are created here.

2. New Tables
- locations_cache: cached distinct state/county/city combinations with listing counts from state data tables.
- state_listing_urls: registry of states with full name, listing count, and subdomain URL.
- daily_state_features: one featured listing per state/county/city per date.
- home_counts_cache: cached total listing counts per source.

3. Security
- RLS enabled on all new tables.
- Public read (anon + authenticated) on locations_cache, state_listing_urls, daily_state_features, home_counts_cache.
- Service role write access on daily_state_features and home_counts_cache.
*/

-- ============================================================
-- 1. locations_cache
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
-- 2. state_listing_urls
-- ============================================================
CREATE TABLE IF NOT EXISTS state_listing_urls (
  state text PRIMARY KEY,
  state_full text,
  listings text,
  url text
);

ALTER TABLE state_listing_urls ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "anon_read_state_listing_urls" ON state_listing_urls;
CREATE POLICY "anon_read_state_listing_urls" ON state_listing_urls
  FOR SELECT TO anon, authenticated USING (true);

GRANT SELECT ON state_listing_urls TO anon, authenticated;

-- ============================================================
-- 3. daily_state_features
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
  ON daily_state_features FOR SELECT
  TO anon, authenticated USING (true);

DROP POLICY IF EXISTS "Service can insert daily state features" ON daily_state_features;
CREATE POLICY "Service can insert daily state features"
  ON daily_state_features FOR INSERT
  TO service_role WITH CHECK (true);

DROP POLICY IF EXISTS "Service can update daily state features" ON daily_state_features;
CREATE POLICY "Service can update daily state features"
  ON daily_state_features FOR UPDATE
  TO service_role USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS "Service can delete daily state features" ON daily_state_features;
CREATE POLICY "Service can delete daily state features"
  ON daily_state_features FOR DELETE
  TO service_role USING (true);

-- ============================================================
-- 4. home_counts_cache
-- ============================================================
CREATE TABLE IF NOT EXISTS home_counts_cache (
  source text PRIMARY KEY,
  listing_count bigint NOT NULL DEFAULT 0,
  refreshed_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE home_counts_cache ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "public_read_home_counts_cache" ON home_counts_cache;
CREATE POLICY "public_read_home_counts_cache"
  ON home_counts_cache FOR SELECT
  TO anon, authenticated USING (true);

GRANT SELECT ON home_counts_cache TO anon, authenticated;

-- ============================================================
-- 5. Enable pg_cron
-- ============================================================
CREATE EXTENSION IF NOT EXISTS pg_cron;

NOTIFY pgrst, 'reload schema';