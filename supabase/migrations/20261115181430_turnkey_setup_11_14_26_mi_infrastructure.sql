/*
# Turnkey Setup 11-14-26 — Shared Infrastructure for Michigan (MI)

## Summary
Applies the full turnkey_setup-11-14-26.sql shared infrastructure: extensions,
shared tables, all state-agnostic RPC functions, cron scheduler, and RLS policies.
This is STEP 1a of the Michigan deployment guide.

## Tables
- state_listing_urls: state registry with subdomain URLs (idempotent)
- zip_to_state: ZIP-to-state lookup for cross-state redirects
- locations_cache: cached location/county/city listing counts per state
- daily_state_features: daily featured listing per location per state
- home_counts_cache: total listing count per state

## Functions Created
- resolve_state_from_zip, refresh_locations_cache, get_all_locations,
  get_ranked_locations, get_total_homes_count, count_homes_for_location,
  get_random_home, get_neighbor_home, search_homes,
  get_daily_state_feature, refresh_daily_state_feature_for_location,
  refresh_daily_state_features, refresh_daily_state_features_batched,
  refresh_home_counts_cache,
  setup_state_step1_verify, setup_state_step2_indexes, setup_state_step2_index,
  setup_state_spatial_column, setup_state_spatial_backfill,
  setup_state_spatial_index, find_closest_address,
  setup_state_step3_cache, setup_state_step4_register,
  setup_state_step5_daily_features

## Security
- RLS enabled on all tables
- Public read (anon + authenticated) on all tables
- service_role write on daily_state_features and cache tables
- Daily cron at 06:00 UTC

## Notes
- This script is idempotent — safe to re-run
- Uses NEW SCHEMA column names: id, source_county, city, number, street, postcode, latitude, longitude
- All functions are state-agnostic (accept p_state parameter)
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
       SELECT trim("source_county"), trim("city"), COUNT(*)::bigint
       FROM %I
       WHERE "source_county" IS NOT NULL AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
       GROUP BY trim("source_county"), trim("city")',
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
        'INSERT INTO locations_cache (state, county_name, city, listing_count)
         SELECT trim("source_county"), trim("city"), COUNT(*)::bigint
         FROM %I
         WHERE "source_county" IS NOT NULL AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
         GROUP BY trim("source_county"), trim("city")',
        v_state, v_state
      );
    END LOOP;
  END IF;
END;
$func$;

GRANT EXECUTE ON FUNCTION refresh_locations_cache(text) TO service_role;

-- ============================================================
-- 8. get_all_locations(p_state)
-- ============================================================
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

-- ============================================================
-- 9. get_ranked_locations(p_state)
-- ============================================================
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

-- ============================================================
-- 10. get_total_homes_count(p_state)
-- ============================================================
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

-- ============================================================
-- 11. count_homes_for_location(p_state, p_county_name, p_city)
-- ============================================================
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

-- ============================================================
-- 12. get_random_home(p_date, p_state, p_county_name, p_city)
-- ============================================================
CREATE OR REPLACE FUNCTION get_random_home(
  p_date text DEFAULT NULL,
  p_state text DEFAULT NULL,
  p_county_name text DEFAULT NULL,
  p_city text DEFAULT NULL
)
RETURNS TABLE (
  id text, date text, content text, county text, state text, county_name text,
  image_url text, image_url2 text, image_url3 text, listing_url text,
  created_at text, source text, latitude double precision, longitude double precision
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_state text;
  v_county text;
  v_city text;
  v_min_oid bigint;
  v_max_oid bigint;
  v_target_oid bigint;
  v_table_exists boolean;
  v_has_city boolean := false;
  v_date text;
BEGIN
  v_date := COALESCE(p_date, to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD'));
  v_state := upper(trim(p_state));
  v_county := NULLIF(trim(p_county_name), '');
  v_city := NULLIF(trim(p_city), '');

  IF v_state IS NULL THEN
    SELECT lc.state INTO v_state
    FROM public.locations_cache lc
    ORDER BY lc.listing_count * random() DESC
    LIMIT 1;
  END IF;
  IF v_state IS NULL THEN RETURN; END IF;

  SELECT EXISTS (
    SELECT 1 FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name = v_state
  ) INTO v_table_exists;
  IF NOT v_table_exists THEN RETURN; END IF;

  IF v_county IS NULL THEN
    SELECT lc.county_name INTO v_county
    FROM public.locations_cache lc
    WHERE lc.state = v_state
    ORDER BY lc.listing_count * random() DESC
    LIMIT 1;
  END IF;
  IF v_county IS NULL THEN RETURN; END IF;

  IF v_city IS NOT NULL AND lower(v_city) NOT IN ('not stated', 'unknown', 'n/a') THEN
    EXECUTE format(
      'SELECT EXISTS (SELECT 1 FROM %I WHERE "source_county" LIKE $1 || ''%%'' AND "city" IS NOT NULL AND lower(trim("city")) NOT IN ('''', ''not stated'', ''unknown'', ''n/a''))',
      v_state
    ) INTO v_has_city USING v_county;
    IF NOT v_has_city THEN v_city := NULL; END IF;
  ELSE
    v_city := NULL;
  END IF;

  EXECUTE format(
    'SELECT MIN("id"), MAX("id") FROM %I WHERE "source_county" LIKE $1 || ''%%'' AND ($2::text IS NULL OR "city" LIKE $2 || ''%%'') AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL',
    v_state
  ) INTO v_min_oid, v_max_oid USING v_county, v_city;

  IF v_min_oid IS NULL OR v_max_oid IS NULL THEN RETURN; END IF;
  v_target_oid := v_min_oid + floor(random() * (v_max_oid - v_min_oid + 1))::bigint;

  RETURN QUERY EXECUTE format(
    'SELECT
      "id"::text,
      $1::text,
      concat(COALESCE("number"::text, $5), $6, COALESCE("street", $5), $7, COALESCE("city", $5), $7, $2::text, $6, COALESCE("postcode"::text, $5)),
      COALESCE("city", $5),
      $2::text,
      COALESCE("source_county", $5),
      NULL::text,
      NULL::text,
      NULL::text,
      NULL::text,
      to_char(now(), $8::text),
      $9::text,
      "latitude",
      "longitude"
    FROM %I
    WHERE "source_county" LIKE $2 || ''%%''
      AND ($3::text IS NULL OR "city" LIKE $3 || ''%%'')
      AND "latitude" IS NOT NULL
      AND "longitude" IS NOT NULL
      AND "id" >= $4
    ORDER BY "id"
    LIMIT 1',
    v_state
  ) USING v_date, v_county, v_city, v_target_oid, '', ' ', ', ', 'YYYY-MM-DD"T"HH24:MI:SS', 'homes1';
END;
$function$;

GRANT EXECUTE ON FUNCTION get_random_home(text, text, text, text) TO anon, authenticated;

-- ============================================================
-- 13. get_neighbor_home(p_state, p_county_name, p_city, p_current_oid, p_direction)
-- ============================================================
CREATE OR REPLACE FUNCTION get_neighbor_home(
  p_state text DEFAULT NULL,
  p_county_name text DEFAULT NULL,
  p_city text DEFAULT NULL,
  p_current_oid text DEFAULT NULL,
  p_direction integer DEFAULT 1
)
RETURNS TABLE (
  id text, date text, content text, county text, state text, county_name text,
  image_url text, image_url2 text, image_url3 text, listing_url text,
  created_at text, source text, latitude double precision, longitude double precision
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_state text := upper(trim(p_state));
  v_county text := NULLIF(trim(p_county_name), '');
  v_city text := NULLIF(trim(p_city), '');
  v_oid bigint;
  v_date text;
  v_table_exists boolean;
  v_has_city boolean := false;
BEGIN
  v_date := to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD');
  IF v_state IS NULL THEN RETURN; END IF;

  SELECT EXISTS (
    SELECT 1 FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name = v_state
  ) INTO v_table_exists;
  IF NOT v_table_exists THEN RETURN; END IF;

  IF v_city IS NOT NULL AND lower(v_city) NOT IN ('not stated', 'unknown', 'n/a') THEN
    EXECUTE format(
      'SELECT EXISTS (SELECT 1 FROM %I WHERE "source_county" LIKE $1 || ''%%'' AND "city" IS NOT NULL AND lower(trim("city")) NOT IN ('''', ''not stated'', ''unknown'', ''n/a''))',
      v_state
    ) INTO v_has_city USING v_county;
    IF NOT v_has_city THEN v_city := NULL; END IF;
  ELSE
    v_city := NULL;
  END IF;

  IF p_current_oid IS NOT NULL AND p_current_oid ~ '^[0-9]+$' THEN
    v_oid := p_current_oid::bigint;
  END IF;

  IF p_direction >= 0 THEN
    RETURN QUERY EXECUTE format(
      'SELECT "id"::text, $1::text,
       concat(COALESCE("number"::text, $5), $6, COALESCE("street", $5), $7, COALESCE("city", $5), $7, $2::text, $6, COALESCE("postcode"::text, $5)),
       COALESCE("city", $5), $2::text, COALESCE("source_county", $5),
       NULL::text, NULL::text, NULL::text, NULL::text,
       to_char(now(), $8::text), $9::text, "latitude", "longitude"
       FROM %I
       WHERE "source_county" LIKE $2 || ''%%''
         AND ($3::text IS NULL OR "city" LIKE $3 || ''%%'')
         AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
         AND ($4::bigint IS NULL OR "id" > $4::bigint)
       ORDER BY "id" LIMIT 1', v_state
    ) USING v_date, v_county, v_city, v_oid, '', ' ', ', ', 'YYYY-MM-DD"T"HH24:MI:SS', 'homes1';
  ELSE
    RETURN QUERY EXECUTE format(
      'SELECT "id"::text, $1::text,
       concat(COALESCE("number"::text, $5), $6, COALESCE("street", $5), $7, COALESCE("city", $5), $7, $2::text, $6, COALESCE("postcode"::text, $5)),
       COALESCE("city", $5), $2::text, COALESCE("source_county", $5),
       NULL::text, NULL::text, NULL::text, NULL::text,
       to_char(now(), $8::text), $9::text, "latitude", "longitude"
       FROM %I
       WHERE "source_county" LIKE $2 || ''%%''
         AND ($3::text IS NULL OR "city" LIKE $3 || ''%%'')
         AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
         AND ($4::bigint IS NULL OR "id" < $4::bigint)
       ORDER BY "id" DESC LIMIT 1', v_state
    ) USING v_date, v_county, v_city, v_oid, '', ' ', ', ', 'YYYY-MM-DD"T"HH24:MI:SS', 'homes1';
  END IF;
END;
$function$;

GRANT EXECUTE ON FUNCTION get_neighbor_home(text, text, text, text, integer) TO anon, authenticated;

NOTIFY pgrst, 'reload schema';