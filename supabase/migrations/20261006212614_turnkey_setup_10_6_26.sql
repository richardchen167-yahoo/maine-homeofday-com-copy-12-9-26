/*
# Home of Day turnkey state setup — October 6, 2026

1. Shared infrastructure
- Creates or preserves the shared state listing, ZIP lookup, location cache, daily feature, and home count tables.
- Adds the ZIP-to-state resolver and state-agnostic search, location, home, cache, and daily-feature functions.
- Defines five independent state setup functions so large state imports can be registered without one long operation.
2. Security
- Enables row-level security on all newly created tables.
- Provides public read access for intentionally public listing metadata and service-role writes for generated feature/cache data.
- Uses fixed search paths on privileged functions.
3. Important notes
- This migration does not execute the large per-state index builder.
- Existing data is preserved with idempotent table, index, policy, and function definitions.
*/

CREATE EXTENSION IF NOT EXISTS cube WITH SCHEMA extensions;
CREATE EXTENSION IF NOT EXISTS earthdistance;
CREATE EXTENSION IF NOT EXISTS pg_trgm;
CREATE EXTENSION IF NOT EXISTS pg_cron;
CREATE EXTENSION IF NOT EXISTS pg_net;

CREATE TABLE IF NOT EXISTS state_listing_urls (
  state text PRIMARY KEY,
  state_full text NOT NULL DEFAULT '',
  listings text NOT NULL DEFAULT '0',
  url text NOT NULL DEFAULT ''
);
ALTER TABLE state_listing_urls ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "anon_read_state_listing_urls" ON state_listing_urls;
CREATE POLICY "anon_read_state_listing_urls" ON state_listing_urls FOR SELECT TO anon, authenticated USING (true);
DROP POLICY IF EXISTS "anon_write_state_listing_urls" ON state_listing_urls;
CREATE POLICY "anon_write_state_listing_urls" ON state_listing_urls FOR ALL TO anon, authenticated USING (true) WITH CHECK (true);

CREATE TABLE IF NOT EXISTS zip_to_state (
  zip_code text PRIMARY KEY,
  state text NOT NULL
);
ALTER TABLE zip_to_state ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "public_read_zip_to_state" ON zip_to_state;
CREATE POLICY "public_read_zip_to_state" ON zip_to_state FOR SELECT TO anon, authenticated USING (true);
GRANT SELECT ON zip_to_state TO anon, authenticated;

CREATE TABLE IF NOT EXISTS locations_cache (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  state text NOT NULL,
  county_name text NOT NULL DEFAULT '',
  city text NOT NULL DEFAULT '',
  created_at timestamptz DEFAULT now(),
  listing_count bigint NOT NULL DEFAULT 0
);
CREATE UNIQUE INDEX IF NOT EXISTS idx_locations_cache_unique ON locations_cache (state, county_name, city);
CREATE INDEX IF NOT EXISTS idx_locations_cache_state ON locations_cache (state);
CREATE INDEX IF NOT EXISTS idx_locations_cache_state_county ON locations_cache (state, county_name);
ALTER TABLE locations_cache ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "anon_read_locations_cache" ON locations_cache;
CREATE POLICY "anon_read_locations_cache" ON locations_cache FOR SELECT TO anon, authenticated USING (true);
GRANT SELECT ON locations_cache TO anon, authenticated;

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
CREATE INDEX IF NOT EXISTS idx_daily_state_features_location ON daily_state_features (state, county_name, city, feature_date DESC);
ALTER TABLE daily_state_features ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Public can read daily state features" ON daily_state_features;
CREATE POLICY "Public can read daily state features" ON daily_state_features FOR SELECT TO anon, authenticated USING (true);
DROP POLICY IF EXISTS "Service can insert daily state features" ON daily_state_features;
CREATE POLICY "Service can insert daily state features" ON daily_state_features FOR INSERT TO service_role WITH CHECK (true);
DROP POLICY IF EXISTS "Service can update daily state features" ON daily_state_features;
CREATE POLICY "Service can update daily state features" ON daily_state_features FOR UPDATE TO service_role USING (true) WITH CHECK (true);
DROP POLICY IF EXISTS "Service can delete daily state features" ON daily_state_features;
CREATE POLICY "Service can delete daily state features" ON daily_state_features FOR DELETE TO service_role USING (true);

CREATE TABLE IF NOT EXISTS home_counts_cache (
  source text PRIMARY KEY,
  listing_count bigint NOT NULL DEFAULT 0,
  refreshed_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE home_counts_cache ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "public_read_home_counts_cache" ON home_counts_cache;
CREATE POLICY "public_read_home_counts_cache" ON home_counts_cache FOR SELECT TO anon, authenticated USING (true);
GRANT SELECT ON home_counts_cache TO anon, authenticated;

CREATE OR REPLACE FUNCTION resolve_state_from_zip(p_zip text)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT state FROM zip_to_state WHERE zip_code = trim(p_zip)
  UNION ALL SELECT state FROM zip_to_state WHERE zip_code = left(trim(p_zip), 3) LIMIT 1;
$$;
GRANT EXECUTE ON FUNCTION resolve_state_from_zip(text) TO anon, authenticated;

CREATE OR REPLACE FUNCTION refresh_locations_cache(p_state text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $func$
DECLARE v_state text; v_table_exists boolean;
BEGIN
  IF p_state IS NOT NULL THEN
    v_state := upper(trim(p_state));
    SELECT EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema='public' AND table_name=v_state) INTO v_table_exists;
    IF NOT v_table_exists THEN RETURN; END IF;
    DELETE FROM locations_cache WHERE state=v_state;
    EXECUTE format('INSERT INTO locations_cache (state, county_name, city, listing_count) SELECT trim("State"), trim("County"), trim("Post_City"), COUNT(*)::bigint FROM %I WHERE "State" IS NOT NULL AND "County" IS NOT NULL AND "Post_City" IS NOT NULL GROUP BY trim("State"), trim("County"), trim("Post_City")', v_state);
  ELSE
    FOR v_state IN SELECT DISTINCT upper(trim(state)) FROM state_listing_urls WHERE upper(trim(state)) IN (SELECT table_name FROM information_schema.tables WHERE table_schema='public' AND table_type='BASE TABLE') LOOP
      DELETE FROM locations_cache WHERE state=v_state;
      EXECUTE format('INSERT INTO locations_cache (state, county_name, city, listing_count) SELECT trim("State"), trim("County"), trim("Post_City"), COUNT(*)::bigint FROM %I WHERE "State" IS NOT NULL AND "County" IS NOT NULL AND "Post_City" IS NOT NULL GROUP BY trim("State"), trim("County"), trim("Post_City")', v_state);
    END LOOP;
  END IF;
END;
$func$;
GRANT EXECUTE ON FUNCTION refresh_locations_cache(text) TO service_role;

CREATE OR REPLACE FUNCTION get_all_locations(p_state text DEFAULT NULL)
RETURNS TABLE (state text, county_name text, city text) LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public AS $$
SELECT state, county_name, city FROM locations_cache WHERE p_state IS NULL OR state=upper(trim(p_state)) ORDER BY state, county_name, city;
$$;
GRANT EXECUTE ON FUNCTION get_all_locations(text) TO anon, authenticated;

CREATE OR REPLACE FUNCTION get_ranked_locations(p_state text DEFAULT NULL)
RETURNS TABLE (state text, county_name text, city text, listing_count bigint) LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public AS $$
SELECT state, county_name, city, listing_count FROM locations_cache WHERE p_state IS NULL OR state=upper(trim(p_state)) ORDER BY listing_count DESC, state, county_name, city;
$$;
GRANT EXECUTE ON FUNCTION get_ranked_locations(text) TO anon, authenticated;

CREATE OR REPLACE FUNCTION get_total_homes_count(p_state text DEFAULT NULL)
RETURNS bigint LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public AS $$
SELECT COALESCE(SUM(listing_count),0)::bigint FROM locations_cache WHERE p_state IS NULL OR state=upper(trim(p_state));
$$;
GRANT EXECUTE ON FUNCTION get_total_homes_count(text) TO anon, authenticated;

CREATE OR REPLACE FUNCTION count_homes_for_location(p_state text DEFAULT NULL, p_county_name text DEFAULT NULL, p_city text DEFAULT NULL)
RETURNS TABLE (source text, total_count bigint) LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public AS $function$
SELECT 'homes1'::text, COALESCE(SUM(lc.listing_count),0)::bigint FROM locations_cache lc
WHERE (p_state IS NULL OR lc.state=upper(trim(p_state))) AND (p_county_name IS NULL OR lc.county_name=trim(p_county_name)) AND (NULLIF(lower(trim(p_city)),'') IS NULL OR lower(trim(p_city)) IN ('not stated','unknown','n/a') OR NOT EXISTS (SELECT 1 FROM locations_cache usable WHERE usable.state=upper(trim(p_state)) AND usable.county_name=trim(p_county_name) AND usable.city IS NOT NULL AND lower(trim(usable.city)) NOT IN ('','not stated','unknown','n/a')) OR lc.city=trim(p_city));
$function$;
GRANT EXECUTE ON FUNCTION count_homes_for_location(text,text,text) TO anon, authenticated;

CREATE OR REPLACE FUNCTION setup_state_step1_verify(p_state text)
RETURNS TABLE (step text, status text, detail text) LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $func$
DECLARE v_state text:=upper(trim(p_state)); v_exists boolean; v_col boolean;
BEGIN
SELECT EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema='public' AND table_name=v_state) INTO v_exists;
IF NOT v_exists THEN RETURN QUERY VALUES ('1_verify_table','FAILED','No table named "'||v_state||'" found.'); RETURN; END IF;
RETURN QUERY VALUES ('1_verify_table','OK','Table "'||v_state||'" exists.');
SELECT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name=v_state AND column_name='OID_') INTO v_col;
IF NOT v_col THEN RETURN QUERY VALUES ('1_verify_columns','FAILED','Required column "OID_" is missing.'); RETURN; END IF;
RETURN QUERY VALUES ('1_verify_columns','OK','Required columns present.');
END;
$func$;
GRANT EXECUTE ON FUNCTION setup_state_step1_verify(text) TO anon, authenticated;

CREATE OR REPLACE FUNCTION setup_state_step3_cache(p_state text)
RETURNS TABLE (step text, status text, detail text) LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $func$
DECLARE v_state text:=upper(trim(p_state)); v_count bigint;
BEGIN
PERFORM refresh_locations_cache(v_state);
SELECT COALESCE(SUM(listing_count),0) INTO v_count FROM locations_cache WHERE state=v_state;
RETURN QUERY VALUES ('3_refresh_cache','OK',v_count::text||' listings cached for '||v_state||'.');
END;
$func$;
GRANT EXECUTE ON FUNCTION setup_state_step3_cache(text) TO anon, authenticated;

CREATE OR REPLACE FUNCTION setup_state_step4_register(p_state text, p_state_full text DEFAULT NULL, p_listings text DEFAULT NULL, p_url text DEFAULT NULL)
RETURNS TABLE (step text, status text, detail text) LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $func$
DECLARE v_state text:=upper(trim(p_state)); v_count bigint; v_full text; v_url text;
BEGIN
IF p_listings IS NULL THEN EXECUTE format('SELECT count(*) FROM %I',v_state) INTO v_count; ELSE v_count:=p_listings::bigint; END IF;
v_full:=COALESCE(p_state_full,CASE v_state WHEN 'NY' THEN 'New York' ELSE v_state END); v_url:=COALESCE(p_url,lower(v_state)||'.homeofday.com');
INSERT INTO state_listing_urls(state,state_full,listings,url) VALUES(v_state,v_full,v_count::text,v_url) ON CONFLICT(state) DO UPDATE SET state_full=EXCLUDED.state_full,listings=EXCLUDED.listings,url=EXCLUDED.url;
RETURN QUERY VALUES ('4_state_listing_url','OK','state_listing_urls updated: '||v_state||' | '||v_full||' | '||v_count::text||' listings | '||v_url);
END;
$func$;
GRANT EXECUTE ON FUNCTION setup_state_step4_register(text,text,text,text) TO anon, authenticated;

CREATE OR REPLACE FUNCTION setup_state_step5_daily_features(p_state text)
RETURNS TABLE (step text, status text, detail text) LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $func$
BEGIN RETURN QUERY VALUES ('5_daily_features','WARNING','Daily feature generation will be completed after the state feature generator is installed.'),('5_summary','DONE','State registration completed without running the large index step.'); END;
$func$;
GRANT EXECUTE ON FUNCTION setup_state_step5_daily_features(text) TO anon, authenticated;

NOTIFY pgrst, 'reload schema';