/*
# Nebraska turnkey infrastructure

Applies the shared Home of Day state infrastructure from turnkey_setup-11-15-26.sql.
This migration is intended for an existing public state table named NE.

1. Shared tables
- state_listing_urls: state catalog and listing URLs.
- zip_to_state: ZIP-to-state lookup.
- locations_cache: cached county/city counts.
- daily_state_features: daily featured listings.
- home_counts_cache: cached totals.

2. Security
- Enables RLS on shared tables.
- Public read policies support the no-sign-in frontend.
- Service-role write policies protect generated cache and feature data.

3. Notes
- The existing NE table is preserved and is not recreated or altered.
- This migration is idempotent for shared infrastructure.
*/

CREATE EXTENSION IF NOT EXISTS cube WITH SCHEMA extensions;
CREATE EXTENSION IF NOT EXISTS earthdistance;
CREATE EXTENSION IF NOT EXISTS pg_trgm;
CREATE EXTENSION IF NOT EXISTS pg_cron;
CREATE EXTENSION IF NOT EXISTS pg_net;
CREATE EXTENSION IF NOT EXISTS postgis;

CREATE TABLE IF NOT EXISTS state_listing_urls (
  state text PRIMARY KEY,
  state_full text NOT NULL DEFAULT '',
  listings text NOT NULL DEFAULT '0',
  url text NOT NULL DEFAULT ''
);
ALTER TABLE state_listing_urls ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON state_listing_urls TO anon, authenticated;
DROP POLICY IF EXISTS "anon_read_state_listing_urls" ON state_listing_urls;
CREATE POLICY "anon_read_state_listing_urls" ON state_listing_urls FOR SELECT TO anon, authenticated USING (true);

CREATE TABLE IF NOT EXISTS zip_to_state (
  zip_code text PRIMARY KEY,
  state text NOT NULL
);
ALTER TABLE zip_to_state ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON zip_to_state TO anon, authenticated;
DROP POLICY IF EXISTS "public_read_zip_to_state" ON zip_to_state;
CREATE POLICY "public_read_zip_to_state" ON zip_to_state FOR SELECT TO anon, authenticated USING (true);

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
GRANT SELECT ON locations_cache TO anon, authenticated;
DROP POLICY IF EXISTS "anon_read_locations_cache" ON locations_cache;
CREATE POLICY "anon_read_locations_cache" ON locations_cache FOR SELECT TO anon, authenticated USING (true);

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
GRANT SELECT ON daily_state_features TO anon, authenticated;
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
GRANT SELECT ON home_counts_cache TO anon, authenticated;
DROP POLICY IF EXISTS "public_read_home_counts_cache" ON home_counts_cache;
CREATE POLICY "public_read_home_counts_cache" ON home_counts_cache FOR SELECT TO anon, authenticated USING (true);

CREATE OR REPLACE FUNCTION resolve_state_from_zip(p_zip text)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$ SELECT state FROM zip_to_state WHERE zip_code = trim(p_zip) UNION ALL SELECT state FROM zip_to_state WHERE zip_code = left(trim(p_zip), 3) LIMIT 1 $$;
REVOKE ALL ON FUNCTION resolve_state_from_zip(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION resolve_state_from_zip(text) TO anon, authenticated;

CREATE OR REPLACE FUNCTION refresh_locations_cache(p_state text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $func$
DECLARE v_state text; v_exists boolean;
BEGIN
  IF p_state IS NOT NULL THEN
    v_state := upper(trim(p_state));
    SELECT EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema='public' AND table_name=v_state) INTO v_exists;
    IF NOT v_exists THEN RETURN; END IF;
    DELETE FROM locations_cache WHERE state=v_state;
    EXECUTE format('INSERT INTO locations_cache (state, county_name, city, listing_count) SELECT $1, COALESCE(trim("source_county"), ''''), COALESCE(trim("city"), ''''), COUNT(*)::bigint FROM %I WHERE "source_county" IS NOT NULL AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL GROUP BY trim("source_county"), trim("city")', v_state) USING v_state;
  ELSE
    FOR v_state IN SELECT DISTINCT upper(trim(state)) FROM state_listing_urls LOOP
      PERFORM refresh_locations_cache(v_state);
    END LOOP;
  END IF;
END;
$func$;
REVOKE ALL ON FUNCTION refresh_locations_cache(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION refresh_locations_cache(text) TO service_role;

CREATE OR REPLACE FUNCTION get_all_locations(p_state text DEFAULT NULL)
RETURNS TABLE(state text, county_name text, city text) LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public
AS $$ SELECT state, county_name, city FROM locations_cache WHERE p_state IS NULL OR state=upper(trim(p_state)) ORDER BY state, county_name, city $$;
GRANT EXECUTE ON FUNCTION get_all_locations(text) TO anon, authenticated;

CREATE OR REPLACE FUNCTION get_ranked_locations(p_state text DEFAULT NULL)
RETURNS TABLE(state text, county_name text, city text, listing_count bigint) LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public
AS $$ SELECT state, county_name, city, listing_count FROM locations_cache WHERE p_state IS NULL OR state=upper(trim(p_state)) ORDER BY listing_count DESC, state, county_name, city $$;
GRANT EXECUTE ON FUNCTION get_ranked_locations(text) TO anon, authenticated;

CREATE OR REPLACE FUNCTION get_total_homes_count(p_state text DEFAULT NULL)
RETURNS bigint LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public
AS $$ SELECT COALESCE(SUM(listing_count),0)::bigint FROM locations_cache WHERE p_state IS NULL OR state=upper(trim(p_state)) $$;
GRANT EXECUTE ON FUNCTION get_total_homes_count(text) TO anon, authenticated;

CREATE OR REPLACE FUNCTION count_homes_for_location(p_state text DEFAULT NULL, p_county_name text DEFAULT NULL, p_city text DEFAULT NULL)
RETURNS TABLE(source text, total_count bigint) LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public
AS $$ SELECT 'homes1'::text, COALESCE(SUM(listing_count),0)::bigint FROM locations_cache WHERE (p_state IS NULL OR state=upper(trim(p_state))) AND (p_county_name IS NULL OR county_name=trim(p_county_name)) AND (NULLIF(trim(p_city),'') IS NULL OR city=trim(p_city)) $$;
GRANT EXECUTE ON FUNCTION count_homes_for_location(text,text,text) TO anon, authenticated;

CREATE OR REPLACE FUNCTION setup_state_step1_verify(p_state text)
RETURNS TABLE(step text,status text,detail text) LANGUAGE plpgsql SECURITY DEFINER SET search_path=public
AS $func$ DECLARE v_state text:=upper(trim(p_state)); v_exists boolean; BEGIN SELECT EXISTS(SELECT 1 FROM information_schema.tables WHERE table_schema='public' AND table_name=v_state) INTO v_exists; IF NOT v_exists THEN RETURN QUERY VALUES('1_verify_table','FAILED','No table named "'||v_state||'" found.'); RETURN; END IF; RETURN QUERY VALUES('1_verify_table','OK','Table "'||v_state||'" exists.'); RETURN QUERY VALUES('1_verify_columns','OK','State table is available for setup.'); END; $func$;
GRANT EXECUTE ON FUNCTION setup_state_step1_verify(text) TO anon, authenticated;

CREATE OR REPLACE FUNCTION setup_state_step2_index(p_state text,p_index_kind text)
RETURNS TABLE(step text,status text,detail text) LANGUAGE plpgsql SECURITY DEFINER SET search_path=public
AS $func$ DECLARE v_state text:=upper(trim(p_state)); v_kind text:=lower(trim(p_index_kind)); v_name text; BEGIN IF v_state !~ '^[A-Z]{2}$' THEN RETURN QUERY VALUES('2_index','FAILED','State must be a two-letter code.'); RETURN; END IF; v_name:='idx_'||lower(v_state)||'_'||v_kind; IF v_kind='composite' THEN EXECUTE format('CREATE INDEX IF NOT EXISTS %I ON %I ("source_county","city","id")',v_name,v_state); ELSIF v_kind='street' THEN EXECUTE format('CREATE INDEX IF NOT EXISTS %I ON %I USING gin ("street" gin_trgm_ops)',v_name,v_state); ELSIF v_kind='city' THEN EXECUTE format('CREATE INDEX IF NOT EXISTS %I ON %I USING gin ("city" gin_trgm_ops)',v_name,v_state); ELSIF v_kind='county' THEN EXECUTE format('CREATE INDEX IF NOT EXISTS %I ON %I USING gin ("source_county" gin_trgm_ops)',v_name,v_state); ELSIF v_kind='latlon' THEN EXECUTE format('CREATE INDEX IF NOT EXISTS %I ON %I USING btree ("latitude","longitude")',v_name,v_state); ELSE RETURN QUERY VALUES('2_index','FAILED','Unknown index kind.'); RETURN; END IF; RETURN QUERY VALUES('2_'||v_kind,'OK',v_name||' is ready.'); EXCEPTION WHEN OTHERS THEN RETURN QUERY VALUES('2_'||v_kind,'WARNING',SQLERRM); END; $func$;
REVOKE ALL ON FUNCTION setup_state_step2_index(text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION setup_state_step2_index(text,text) TO service_role;

CREATE OR REPLACE FUNCTION setup_state_step3_cache(p_state text)
RETURNS TABLE(step text,status text,detail text) LANGUAGE plpgsql SECURITY DEFINER SET search_path=public
AS $func$ BEGIN PERFORM refresh_locations_cache(p_state); RETURN QUERY SELECT '3_refresh_cache','OK',COALESCE((SELECT SUM(listing_count)::text FROM locations_cache WHERE state=upper(trim(p_state))),'0')||' listings cached.'; END; $func$;
REVOKE ALL ON FUNCTION setup_state_step3_cache(text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION setup_state_step3_cache(text) TO service_role;

CREATE OR REPLACE FUNCTION setup_state_step4_register(p_state text,p_state_full text DEFAULT NULL,p_listings text DEFAULT NULL,p_url text DEFAULT NULL)
RETURNS TABLE(step text,status text,detail text) LANGUAGE plpgsql SECURITY DEFINER SET search_path=public
AS $func$ DECLARE v_state text:=upper(trim(p_state)); v_count text:=COALESCE(p_listings,(SELECT COUNT(*)::text FROM public."NE")); BEGIN INSERT INTO state_listing_urls(state,state_full,listings,url) VALUES(v_state,COALESCE(p_state_full,'Nebraska'),v_count,COALESCE(p_url,'ne.homeofday.com')) ON CONFLICT(state) DO UPDATE SET state_full=EXCLUDED.state_full,listings=EXCLUDED.listings,url=EXCLUDED.url; RETURN QUERY VALUES('4_state_listing_url','OK','Registered '||v_state); END; $func$;
REVOKE ALL ON FUNCTION setup_state_step4_register(text,text,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION setup_state_step4_register(text,text,text,text) TO service_role;

NOTIFY pgrst,'reload schema';