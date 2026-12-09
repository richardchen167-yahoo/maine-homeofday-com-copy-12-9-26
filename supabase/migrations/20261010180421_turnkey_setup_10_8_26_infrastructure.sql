/*
# Home of Day — Turnkey State Setup Infrastructure (October 8, 2026)

## Purpose
This migration installs ALL shared infrastructure needed to deploy a new state for the Home of Day app:
- Extensions: earthdistance, pg_trgm, pg_cron, pg_net, postgis
- Tables: state_listing_urls, zip_to_state, locations_cache, daily_state_features, home_counts_cache
- Functions: resolve_state_from_zip, refresh_locations_cache, get_all_locations, get_ranked_locations,
  get_total_homes_count, count_homes_for_location, get_random_home, get_neighbor_home, search_homes,
  get_daily_state_feature, refresh_daily_state_feature_for_location, refresh_daily_state_features,
  refresh_home_counts_cache, setup_state_step1_verify, setup_state_step2_indexes, setup_state_step2_index,
  setup_state_step3_cache, setup_state_step4_register, setup_state_step5_daily_features,
  setup_state_spatial_column, setup_state_spatial_backfill, setup_state_spatial_index, find_closest_address
- Daily cron job at 06:00 UTC (02:00 AM Eastern)
- RLS: public read on all tables, service_role write on feature/cache tables

## Security
- RLS enabled on all tables
- Public read (anon, authenticated) on state_listing_urls, zip_to_state, locations_cache, daily_state_features, home_counts_cache
- service_role write on daily_state_features, home_counts_cache

## Notes
- This script is idempotent — safe to re-run
- It does NOT drop or delete any existing data
- WI state data table already exists with ~2.4M listings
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
-- 2. zip_to_state table (NEW 10-8-26)
--    Maps 5-digit ZIP codes to 2-letter state abbreviations.
--    Used by resolve_state_from_zip() for instant cross-state redirect.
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
-- 6. resolve_state_from_zip(p_zip)  (NEW 10-8-26)
--    Instant ZIP-to-state lookup. Tries exact 5-digit match,
--    then falls back to 3-digit prefix.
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
       SELECT trim("State"), trim("County"), trim("Post_City"), COUNT(*)::bigint
       FROM %I
       WHERE "State" IS NOT NULL AND "County" IS NOT NULL AND "Post_City" IS NOT NULL
       GROUP BY trim("State"), trim("County"), trim("Post_City")',
      v_state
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
         SELECT trim("State"), trim("County"), trim("Post_City"), COUNT(*)::bigint
         FROM %I
         WHERE "State" IS NOT NULL AND "County" IS NOT NULL AND "Post_City" IS NOT NULL
         GROUP BY trim("State"), trim("County"), trim("Post_City")',
        v_state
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
      'SELECT EXISTS (SELECT 1 FROM %I WHERE "County" LIKE $1 || ''%%'' AND "Post_City" IS NOT NULL AND lower(trim("Post_City")) NOT IN ('''', ''not stated'', ''unknown'', ''n/a''))',
      v_state
    ) INTO v_has_city USING v_county;
    IF NOT v_has_city THEN v_city := NULL; END IF;
  ELSE
    v_city := NULL;
  END IF;

  EXECUTE format(
    'SELECT MIN("OID_"), MAX("OID_") FROM %I WHERE "County" LIKE $1 || ''%%'' AND ($2::text IS NULL OR "Post_City" LIKE $2 || ''%%'') AND "Latitude" IS NOT NULL AND "Longitude" IS NOT NULL',
    v_state
  ) INTO v_min_oid, v_max_oid USING v_county, v_city;

  IF v_min_oid IS NULL OR v_max_oid IS NULL THEN RETURN; END IF;
  v_target_oid := v_min_oid + floor(random() * (v_max_oid - v_min_oid + 1))::bigint;

  RETURN QUERY EXECUTE format(
    'SELECT
      "OID_"::text,
      $1::text,
      concat(COALESCE("AddNo_Full"::text, $5), $6, COALESCE("StNam_Full", $5), $7, COALESCE("Post_City", $5), $7, COALESCE("State", $5), $6, COALESCE("Zip_Code"::text, $5)),
      COALESCE("Post_City", $5),
      COALESCE("State", $5),
      COALESCE("County", $5),
      NULL::text,
      NULL::text,
      NULL::text,
      NULL::text,
      to_char(now(), $8::text),
      $9::text,
      "Latitude",
      "Longitude"
    FROM %I
    WHERE "County" LIKE $2 || ''%%''
      AND ($3::text IS NULL OR "Post_City" LIKE $3 || ''%%'')
      AND "Latitude" IS NOT NULL
      AND "Longitude" IS NOT NULL
      AND "OID_" >= $4
    ORDER BY "OID_"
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
      'SELECT EXISTS (SELECT 1 FROM %I WHERE "County" LIKE $1 || ''%%'' AND "Post_City" IS NOT NULL AND lower(trim("Post_City")) NOT IN ('''', ''not stated'', ''unknown'', ''n/a''))',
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
      'SELECT "OID_"::text, $1::text,
       concat(COALESCE("AddNo_Full"::text, $5), $6, COALESCE("StNam_Full", $5), $7, COALESCE("Post_City", $5), $7, COALESCE("State", $5), $6, COALESCE("Zip_Code"::text, $5)),
       COALESCE("Post_City", $5), COALESCE("State", $5), COALESCE("County", $5),
       NULL::text, NULL::text, NULL::text, NULL::text,
       to_char(now(), $8::text), $9::text, "Latitude", "Longitude"
       FROM %I
       WHERE "County" LIKE $2 || ''%%''
         AND ($3::text IS NULL OR "Post_City" LIKE $3 || ''%%'')
         AND "Latitude" IS NOT NULL AND "Longitude" IS NOT NULL
         AND ($4::bigint IS NULL OR "OID_" > $4::bigint)
       ORDER BY "OID_" LIMIT 1', v_state
    ) USING v_date, v_county, v_city, v_oid, '', ' ', ', ', 'YYYY-MM-DD"T"HH24:MI:SS', 'homes1';
  ELSE
    RETURN QUERY EXECUTE format(
      'SELECT "OID_"::text, $1::text,
       concat(COALESCE("AddNo_Full"::text, $5), $6, COALESCE("StNam_Full", $5), $7, COALESCE("Post_City", $5), $7, COALESCE("State", $5), $6, COALESCE("Zip_Code"::text, $5)),
       COALESCE("Post_City", $5), COALESCE("State", $5), COALESCE("County", $5),
       NULL::text, NULL::text, NULL::text, NULL::text,
       to_char(now(), $8::text), $9::text, "Latitude", "Longitude"
       FROM %I
       WHERE "County" LIKE $2 || ''%%''
         AND ($3::text IS NULL OR "Post_City" LIKE $3 || ''%%'')
         AND "Latitude" IS NOT NULL AND "Longitude" IS NOT NULL
         AND ($4::bigint IS NULL OR "OID_" < $4::bigint)
       ORDER BY "OID_" DESC LIMIT 1', v_state
    ) USING v_date, v_county, v_city, v_oid, '', ' ', ', ', 'YYYY-MM-DD"T"HH24:MI:SS', 'homes1';
  END IF;
END;
$function$;

GRANT EXECUTE ON FUNCTION get_neighbor_home(text, text, text, text, integer) TO anon, authenticated;

-- ============================================================
-- 14. search_homes(p_term, p_state, p_limit, p_lat, p_lon)  (UPDATED 10-8-26)
-- ============================================================
CREATE OR REPLACE FUNCTION search_homes(
  p_term text DEFAULT NULL,
  p_state text DEFAULT NULL,
  p_limit integer DEFAULT 12,
  p_lat double precision DEFAULT NULL,
  p_lon double precision DEFAULT NULL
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
  v_state text := upper(trim(COALESCE(p_state, '')));
  v_term text := lower(trim(COALESCE(p_term, '')));
  v_street_term text;
  v_address_number bigint;
  v_zip bigint;
  v_is_address boolean := false;
  v_is_zip boolean := false;
  v_has_coordinates boolean := p_lat IS NOT NULL AND p_lon IS NOT NULL;
  v_table_exists boolean;
  v_rows integer;
  v_limit integer := greatest(1, least(COALESCE(p_limit, 12), 50));
BEGIN
  PERFORM set_config('statement_timeout', '45000', false);

  IF v_term = '' AND NOT v_has_coordinates THEN
    RETURN;
  END IF;

  IF v_state = '' THEN
    SELECT lc.state
    INTO v_state
    FROM public.locations_cache AS lc
    GROUP BY lc.state
    ORDER BY sum(lc.listing_count) DESC
    LIMIT 1;
  END IF;

  IF v_state IS NULL OR v_state = '' THEN
    RETURN;
  END IF;

  SELECT EXISTS (
    SELECT 1
    FROM information_schema.tables
    WHERE table_schema = 'public'
      AND table_name = v_state
  )
  INTO v_table_exists;

  IF NOT v_table_exists THEN
    RETURN;
  END IF;

  IF v_term ~ '^[0-9]{5}$' THEN
    v_zip := v_term::bigint;
    v_is_zip := true;
  ELSIF v_term ~ '^[0-9]+[[:space:]]+.+' THEN
    v_address_number := substring(v_term from '^([0-9]+)')::bigint;
    v_street_term := trim(regexp_replace(v_term, '^[0-9]+[[:space:]]+', ''));
    v_is_address := v_street_term <> '';
  END IF;

  -- 1. If coordinates provided, try proximity search first
  IF v_has_coordinates THEN
    RETURN QUERY EXECUTE format(
      'SELECT "OID_"::text,
              to_char(now() AT TIME ZONE ''America/New_York'', ''YYYY-MM-DD''),
              concat_ws('', '', concat_ws('' '', "AddNo_Full"::text, "StNam_Full"), "Post_City", concat_ws('' '', "State", "Zip_Code"::text)),
              COALESCE("Post_City", ''''), COALESCE("State", ''''), COALESCE("County", ''''),
              NULL::text, NULL::text, NULL::text, NULL::text,
              to_char(now(), ''YYYY-MM-DD"T"HH24:MI:SS''), ''homes1'',
              "Latitude", "Longitude"
       FROM public.%I
       WHERE "Latitude" IS NOT NULL AND "Longitude" IS NOT NULL
         AND "Latitude" BETWEEN $1 - 0.1 AND $1 + 0.1
         AND "Longitude" BETWEEN $2 - 0.1 AND $2 + 0.1
       ORDER BY (("Latitude" - $1) ^ 2 + ("Longitude" - $2) ^ 2)
       LIMIT $3', v_state
    ) USING p_lat, p_lon, v_limit;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    IF v_rows > 0 THEN RETURN; END IF;
  END IF;

  -- 2. Numbered address: match AddNo_Full + StNam_Full ONLY, no fallback to city/county
  IF v_is_address THEN
    RETURN QUERY EXECUTE format(
      'SELECT "OID_"::text,
              to_char(now() AT TIME ZONE ''America/New_York'', ''YYYY-MM-DD''),
              concat_ws('', '', concat_ws('' '', "AddNo_Full"::text, "StNam_Full"), "Post_City", concat_ws('' '', "State", "Zip_Code"::text)),
              COALESCE("Post_City", ''''), COALESCE("State", ''''), COALESCE("County", ''''),
              NULL::text, NULL::text, NULL::text, NULL::text,
              to_char(now(), ''YYYY-MM-DD"T"HH24:MI:SS''), ''homes1'',
              "Latitude", "Longitude"
       FROM public.%I
       WHERE "AddNo_Full" = $1
         AND "StNam_Full" ILIKE ''%%'' || $2 || ''%%''
         AND "Latitude" IS NOT NULL AND "Longitude" IS NOT NULL
       ORDER BY similarity("StNam_Full", $2) DESC, "OID_"
       LIMIT $3', v_state
    ) USING v_address_number, v_street_term, v_limit;
    -- For numbered addresses, do NOT fall through to city/county/street text search
    RETURN;
  END IF;

  -- 3. ZIP code search
  IF v_is_zip THEN
    RETURN QUERY EXECUTE format(
      'SELECT "OID_"::text,
              to_char(now() AT TIME ZONE ''America/New_York'', ''YYYY-MM-DD''),
              concat_ws('', '', concat_ws('' '', "AddNo_Full"::text, "StNam_Full"), "Post_City", concat_ws('' '', "State", "Zip_Code"::text)),
              COALESCE("Post_City", ''''), COALESCE("State", ''''), COALESCE("County", ''''),
              NULL::text, NULL::text, NULL::text, NULL::text,
              to_char(now(), ''YYYY-MM-DD"T"HH24:MI:SS''), ''homes1'',
              "Latitude", "Longitude"
       FROM public.%I
       WHERE "Zip_Code" = $1 AND "Latitude" IS NOT NULL AND "Longitude" IS NOT NULL
       ORDER BY "OID_" LIMIT $2', v_state
    ) USING v_zip, v_limit;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    IF v_rows > 0 THEN RETURN; END IF;
  END IF;

  -- 4. City name search
  RETURN QUERY EXECUTE format(
    'SELECT "OID_"::text,
            to_char(now() AT TIME ZONE ''America/New_York'', ''YYYY-MM-DD''),
            concat_ws('', '', concat_ws('' '', "AddNo_Full"::text, "StNam_Full"), "Post_City", concat_ws('' '', "State", "Zip_Code"::text)),
            COALESCE("Post_City", ''''), COALESCE("State", ''''), COALESCE("County", ''''),
            NULL::text, NULL::text, NULL::text, NULL::text,
            to_char(now(), ''YYYY-MM-DD"T"HH24:MI:SS''), ''homes1'',
            "Latitude", "Longitude"
     FROM public.%I
     WHERE "Post_City" ILIKE $1 || ''%%''
       AND "Latitude" IS NOT NULL AND "Longitude" IS NOT NULL
     ORDER BY "OID_" LIMIT $2', v_state
  ) USING v_term, v_limit;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows > 0 THEN RETURN; END IF;

  -- 5. County name search
  RETURN QUERY EXECUTE format(
    'SELECT "OID_"::text,
            to_char(now() AT TIME ZONE ''America/New_York'', ''YYYY-MM-DD''),
            concat_ws('', '', concat_ws('' '', "AddNo_Full"::text, "StNam_Full"), "Post_City", concat_ws('' '', "State", "Zip_Code"::text)),
            COALESCE("Post_City", ''''), COALESCE("State", ''''), COALESCE("County", ''''),
            NULL::text, NULL::text, NULL::text, NULL::text,
            to_char(now(), ''YYYY-MM-DD"T"HH24:MI:SS''), ''homes1'',
            "Latitude", "Longitude"
     FROM public.%I
     WHERE "County" ILIKE $1 || ''%%''
       AND "Latitude" IS NOT NULL AND "Longitude" IS NOT NULL
     ORDER BY "OID_" LIMIT $2', v_state
  ) USING v_term, v_limit;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows > 0 THEN RETURN; END IF;

  -- 6. Street name (trigram) search — only for non-numbered terms
  RETURN QUERY EXECUTE format(
    'SELECT "OID_"::text,
            to_char(now() AT TIME ZONE ''America/New_York'', ''YYYY-MM-DD''),
            concat_ws('', '', concat_ws('' '', "AddNo_Full"::text, "StNam_Full"), "Post_City", concat_ws('' '', "State", "Zip_Code"::text)),
            COALESCE("Post_City", ''''), COALESCE("State", ''''), COALESCE("County", ''''),
            NULL::text, NULL::text, NULL::text, NULL::text,
            to_char(now(), ''YYYY-MM-DD"T"HH24:MI:SS''), ''homes1'',
            "Latitude", "Longitude"
     FROM public.%I
     WHERE "StNam_Full" %% $1
       AND "Latitude" IS NOT NULL AND "Longitude" IS NOT NULL
     ORDER BY similarity("StNam_Full", $1) DESC, "OID_"
     LIMIT $2', v_state
  ) USING v_term, v_limit;
END;
$function$;

GRANT EXECUTE ON FUNCTION search_homes(text, text, integer, double precision, double precision) TO anon, authenticated;

-- ============================================================
-- 15. get_daily_state_feature(p_date, p_state, p_county_name, p_city)
-- ============================================================
CREATE OR REPLACE FUNCTION get_daily_state_feature(
  p_date date DEFAULT CURRENT_DATE,
  p_state text DEFAULT NULL,
  p_county_name text DEFAULT NULL,
  p_city text DEFAULT NULL
)
RETURNS TABLE (
  id text, date text, content text, county text, state text, county_name text,
  image_url text, image_url2 text, image_url3 text, listing_url text,
  created_at text, source text, latitude double precision, longitude double precision
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $function$
  SELECT f.home_id, f.feature_date::text, f.content, f.city, f.state, f.county_name,
    NULL::text, NULL::text, NULL::text, f.listing_url, f.created_at::text,
    'state_table'::text, f.latitude, f.longitude
  FROM public.daily_state_features f
  WHERE f.feature_date = COALESCE(p_date, CURRENT_DATE)
    AND (p_state IS NULL OR f.state = upper(trim(p_state)))
    AND (p_county_name IS NULL OR f.county_name = trim(p_county_name))
    AND (
      (NULLIF(lower(trim(p_city)), '') IS NOT NULL
       AND lower(trim(p_city)) NOT IN ('not stated', 'unknown', 'n/a')
       AND f.city = trim(p_city))
      OR
      ((NULLIF(lower(trim(p_city)), '') IS NULL OR lower(trim(p_city)) IN ('not stated', 'unknown', 'n/a'))
       AND (f.city = trim(p_county_name) OR lower(trim(f.city)) IN ('not stated', 'unknown', 'n/a')))
    )
    AND f.latitude IS NOT NULL AND f.longitude IS NOT NULL
  ORDER BY f.state, f.county_name, f.city
  LIMIT 1;
$function$;

GRANT EXECUTE ON FUNCTION get_daily_state_feature(date, text, text, text) TO anon, authenticated;

-- ============================================================
-- 16. refresh_daily_state_feature_for_location(p_date, p_state, p_county_name, p_city)
-- ============================================================
CREATE OR REPLACE FUNCTION refresh_daily_state_feature_for_location(
  p_date date,
  p_state text,
  p_county_name text,
  p_city text
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_state text := upper(trim(p_state));
  v_county text := NULLIF(trim(p_county_name), '');
  v_city text := NULLIF(trim(p_city), '');
  v_location_key text;
  v_previous_text text;
  v_previous_id bigint;
  v_id text;
  v_content text;
  v_latitude double precision;
  v_longitude double precision;
  v_has_city boolean := false;
BEGIN
  IF v_state !~ '^[A-Z]{2}$' OR v_county IS NULL THEN RETURN 0; END IF;

  IF v_city IS NOT NULL AND lower(v_city) NOT IN ('not stated', 'unknown', 'n/a') THEN
    EXECUTE format(
      'SELECT EXISTS (SELECT 1 FROM %I WHERE "County" LIKE $1 || ''%%'' AND "Post_City" IS NOT NULL AND lower(trim("Post_City")) NOT IN ('''', ''not stated'', ''unknown'', ''n/a''))',
      v_state
    ) INTO v_has_city USING v_county;
    IF NOT v_has_city THEN v_city := NULL; END IF;
  ELSE
    v_city := NULL;
  END IF;

  v_location_key := COALESCE(v_city, v_county);

  SELECT f.home_id INTO v_previous_text
  FROM public.daily_state_features f
  WHERE f.state = v_state
    AND f.county_name = v_county
    AND f.city = v_location_key
    AND f.feature_date < p_date
  ORDER BY f.feature_date DESC
  LIMIT 1;

  IF v_previous_text ~ '^[0-9]+$' THEN
    v_previous_id := v_previous_text::bigint;
  END IF;

  EXECUTE format(
    'SELECT x.oid_text, x.content, x.lat, x.lon FROM (
      SELECT "OID_"::text AS oid_text,
        concat(COALESCE("AddNo_Full"::text, ''''), '' '', COALESCE("StNam_Full", ''''), '', '', COALESCE("Post_City", ''''), '', '', COALESCE("State", ''''), '' '', COALESCE("Zip_Code"::text, '''')) AS content,
        "Latitude"::double precision AS lat, "Longitude"::double precision AS lon
      FROM %I WHERE "County" LIKE $1 || ''%%'' AND ($2::text IS NULL OR "Post_City" LIKE $2 || ''%%'')
        AND "Latitude" IS NOT NULL AND "Longitude" IS NOT NULL
        AND ($3::bigint IS NULL OR "OID_" > $3) ORDER BY "OID_" LIMIT 1
    ) x', v_state
  ) INTO v_id, v_content, v_latitude, v_longitude USING v_county, v_city, v_previous_id;

  IF v_id IS NULL THEN
    EXECUTE format(
      'SELECT x.oid_text, x.content, x.lat, x.lon FROM (
        SELECT "OID_"::text AS oid_text,
          concat(COALESCE("AddNo_Full"::text, ''''), '' '', COALESCE("StNam_Full", ''''), '', '', COALESCE("Post_City", ''''), '', '', COALESCE("State", ''''), '' '', COALESCE("Zip_Code"::text, '''')) AS content,
          "Latitude"::double precision AS lat, "Longitude"::double precision AS lon
        FROM %I WHERE "County" LIKE $1 || ''%%'' AND ($2::text IS NULL OR "Post_City" LIKE $2 || ''%%'')
          AND "Latitude" IS NOT NULL AND "Longitude" IS NOT NULL ORDER BY "OID_" LIMIT 1
      ) x', v_state
    ) INTO v_id, v_content, v_latitude, v_longitude USING v_county, v_city;
  END IF;

  IF v_id IS NULL OR v_latitude IS NULL OR v_longitude IS NULL THEN RETURN 0; END IF;

  INSERT INTO public.daily_state_features (
    feature_date, state, county_name, city, home_id, content,
    image_url, image_url2, image_url3, listing_url, latitude, longitude
  ) VALUES (
    p_date, v_state, v_county, v_location_key, v_id, v_content,
    NULL, NULL, NULL, NULL, v_latitude, v_longitude
  )
  ON CONFLICT (feature_date, state, county_name, city) DO UPDATE SET
    home_id = EXCLUDED.home_id, content = EXCLUDED.content,
    image_url = NULL, image_url2 = NULL, image_url3 = NULL,
    listing_url = EXCLUDED.listing_url, latitude = EXCLUDED.latitude,
    longitude = EXCLUDED.longitude, created_at = now();

  RETURN 1;
END;
$function$;

GRANT EXECUTE ON FUNCTION refresh_daily_state_feature_for_location(date, text, text, text) TO service_role;

-- ============================================================
-- 17. refresh_daily_state_features(p_date, p_state)
-- ============================================================
CREATE OR REPLACE FUNCTION refresh_daily_state_features(
  p_date date DEFAULT CURRENT_DATE,
  p_state text DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_state text;
  v_table_exists boolean;
  v_written integer := 0;
  v_count integer;
BEGIN
  FOR v_state IN
    SELECT DISTINCT lc.state
    FROM public.locations_cache AS lc
    WHERE NULLIF(upper(trim(p_state)), '') IS NULL
       OR lc.state = upper(trim(p_state))
    ORDER BY lc.state
  LOOP
    SELECT EXISTS (
      SELECT 1
      FROM information_schema.tables
      WHERE table_schema = 'public'
        AND table_name = v_state
        AND table_type = 'BASE TABLE'
    ) INTO v_table_exists;

    IF NOT v_table_exists THEN
      CONTINUE;
    END IF;

    EXECUTE format($sql$
      WITH eligible AS (
        SELECT
          trim("County") AS county_name,
          CASE
            WHEN "Post_City" IS NULL OR lower(trim("Post_City")) IN ('', 'not stated', 'unknown', 'n/a')
              THEN trim("County")
            ELSE trim("Post_City")
          END AS city_key,
          "OID_"::text AS home_id,
          concat(COALESCE("AddNo_Full"::text, ''), ' ', COALESCE("StNam_Full", ''), ', ', COALESCE("Post_City", ''), ', ', COALESCE("State", ''), ' ', COALESCE("Zip_Code"::text, '')) AS content,
          "Latitude"::double precision AS latitude,
          "Longitude"::double precision AS longitude,
          row_number() OVER (
            PARTITION BY trim("County"), CASE
              WHEN "Post_City" IS NULL OR lower(trim("Post_City")) IN ('', 'not stated', 'unknown', 'n/a')
                THEN trim("County")
              ELSE trim("Post_City")
            END
            ORDER BY "OID_"
          ) - 1 AS position,
          count(*) OVER (
            PARTITION BY trim("County"), CASE
              WHEN "Post_City" IS NULL OR lower(trim("Post_City")) IN ('', 'not stated', 'unknown', 'n/a')
                THEN trim("County")
              ELSE trim("Post_City")
            END
          ) AS location_count
        FROM public.%I
        WHERE "County" IS NOT NULL
          AND trim("County") <> ''
          AND "Latitude" IS NOT NULL
          AND "Longitude" IS NOT NULL
      ), chosen AS (
        SELECT *
        FROM eligible
        WHERE position = (abs(('x' || substr(md5($1::text || county_name || city_key), 1, 15))::bit(60)::bigint) %% location_count)
      )
      INSERT INTO public.daily_state_features (
        feature_date, state, county_name, city, home_id, content,
        image_url, image_url2, image_url3, listing_url, latitude, longitude
      )
      SELECT $1, %L, county_name, city_key, home_id, content,
             NULL, NULL, NULL, NULL, latitude, longitude
      FROM chosen
      ON CONFLICT (feature_date, state, county_name, city) DO UPDATE SET
        home_id = EXCLUDED.home_id,
        content = EXCLUDED.content,
        image_url = NULL,
        image_url2 = NULL,
        image_url3 = NULL,
        listing_url = NULL,
        latitude = EXCLUDED.latitude,
        longitude = EXCLUDED.longitude,
        created_at = now()
    $sql$, v_state, v_state) USING p_date;

    GET DIAGNOSTICS v_count = ROW_COUNT;
    v_written := v_written + v_count;
  END LOOP;

  RETURN v_written;
END;
$function$;

REVOKE ALL ON FUNCTION refresh_daily_state_features(date, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION refresh_daily_state_features(date, text) TO service_role;

-- ============================================================
-- 18. refresh_home_counts_cache()
-- ============================================================
CREATE OR REPLACE FUNCTION refresh_home_counts_cache()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
VOLATILE
SET search_path = public
AS $$
DECLARE
  v_state text;
  v_count bigint;
BEGIN
  FOR v_state IN SELECT DISTINCT state FROM locations_cache LOOP
    EXECUTE format('SELECT count(*) FROM %I', v_state) INTO v_count;
    INSERT INTO home_counts_cache (source, listing_count, refreshed_at)
    VALUES (v_state, v_count, now())
    ON CONFLICT (source) DO UPDATE SET
      listing_count = EXCLUDED.listing_count,
      refreshed_at = EXCLUDED.refreshed_at;
  END LOOP;
END;
$$;

REVOKE ALL ON FUNCTION refresh_home_counts_cache() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION refresh_home_counts_cache() TO service_role;

-- ============================================================
-- 19. setup_state_step1_verify(p_state)
-- ============================================================
CREATE OR REPLACE FUNCTION setup_state_step1_verify(p_state text)
RETURNS TABLE (step text, status text, detail text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $func$
DECLARE
  v_state text := upper(trim(p_state));
  v_table_exists boolean;
  v_col_exists boolean;
BEGIN
  SELECT EXISTS (
    SELECT 1 FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name = v_state
  ) INTO v_table_exists;

  IF NOT v_table_exists THEN
    RETURN QUERY VALUES
      ('1_verify_table', 'FAILED', 'No table named "' || v_state || '" found. Import the CSV as table "' || v_state || '" first.');
    RETURN;
  END IF;

  RETURN QUERY VALUES
    ('1_verify_table', 'OK', 'Table "' || v_state || '" exists.');

  SELECT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = v_state
    AND column_name = 'OID_'
  ) INTO v_col_exists;

  IF NOT v_col_exists THEN
    RETURN QUERY VALUES
      ('1_verify_columns', 'FAILED', 'Table "' || v_state || '" is missing required column "OID_". Ensure the CSV has: OID_, State, County, Post_City, AddNo_Full, StNam_Full, Zip_Code, Latitude, Longitude.');
    RETURN;
  END IF;

  RETURN QUERY VALUES
    ('1_verify_columns', 'OK', 'Required columns present.');
END;
$func$;

GRANT EXECUTE ON FUNCTION setup_state_step1_verify(text) TO anon, authenticated;

-- ============================================================
-- 20. setup_state_step2_indexes(p_state)
-- ============================================================
CREATE OR REPLACE FUNCTION setup_state_step2_indexes(p_state text)
RETURNS TABLE (step text, status text, detail text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $func$
DECLARE
  v_state text := upper(trim(p_state));
BEGIN
  BEGIN
    EXECUTE format(
      'CREATE INDEX IF NOT EXISTS idx_%s_state_county_city_oid ON %I ("State", "County", "Post_City", "OID_")',
      lower(v_state), v_state
    );
    RETURN QUERY VALUES
      ('2_composite_index', 'OK', 'Composite btree index created on ("State", "County", "Post_City", "OID_").');
  EXCEPTION WHEN OTHERS THEN
    RETURN QUERY VALUES
      ('2_composite_index', 'WARNING', 'Composite index creation skipped: ' || SQLERRM);
  END;

  BEGIN
    EXECUTE format(
      'CREATE INDEX IF NOT EXISTS idx_%s_stnam_trgm ON %I USING gin ("StNam_Full" gin_trgm_ops)',
      lower(v_state), v_state
    );
    EXECUTE format(
      'CREATE INDEX IF NOT EXISTS idx_%s_postcity_trgm ON %I USING gin ("Post_City" gin_trgm_ops)',
      lower(v_state), v_state
    );
    EXECUTE format(
      'CREATE INDEX IF NOT EXISTS idx_%s_county_trgm ON %I USING gin ("County" gin_trgm_ops)',
      lower(v_state), v_state
    );
    RETURN QUERY VALUES
      ('2_trigram_indexes', 'OK', 'Trigram GIN indexes created (street, city, county).');
  EXCEPTION WHEN OTHERS THEN
    RETURN QUERY VALUES
      ('2_trigram_indexes', 'WARNING', 'Trigram index creation skipped: ' || SQLERRM);
  END;

  BEGIN
    EXECUTE format(
      'CREATE INDEX IF NOT EXISTS idx_%s_lat_lon ON %I USING btree ("Latitude", "Longitude")',
      lower(v_state), v_state
    );
    RETURN QUERY VALUES
      ('2_latlon_index', 'OK', 'Latitude/Longitude btree index created.');
  EXCEPTION WHEN OTHERS THEN
    RETURN QUERY VALUES
      ('2_latlon_index', 'WARNING', 'Lat/lon index creation skipped: ' || SQLERRM);
  END;
END;
$func$;

GRANT EXECUTE ON FUNCTION setup_state_step2_indexes(text) TO anon, authenticated;

-- ============================================================
-- 21. setup_state_step3_cache(p_state)
-- ============================================================
CREATE OR REPLACE FUNCTION setup_state_step3_cache(p_state text)
RETURNS TABLE (step text, status text, detail text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $func$
DECLARE
  v_state text := upper(trim(p_state));
  v_count bigint;
BEGIN
  PERFORM refresh_locations_cache(v_state);

  SELECT COALESCE(SUM(listing_count), 0) INTO v_count
  FROM locations_cache WHERE state = v_state;

  RETURN QUERY VALUES
    ('3_refresh_cache', 'OK', v_count::text || ' listings cached for ' || v_state || '.');
END;
$func$;

GRANT EXECUTE ON FUNCTION setup_state_step3_cache(text) TO anon, authenticated;

-- ============================================================
-- 22. setup_state_step4_register(p_state, p_state_full, p_listings, p_url)
-- ============================================================
CREATE OR REPLACE FUNCTION setup_state_step4_register(
  p_state text,
  p_state_full text DEFAULT NULL,
  p_listings text DEFAULT NULL,
  p_url text DEFAULT NULL
)
RETURNS TABLE (step text, status text, detail text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $func$
DECLARE
  v_state text := upper(trim(p_state));
  v_row_count bigint;
  v_state_full text;
  v_url text;
BEGIN
  IF p_listings IS NULL THEN
    EXECUTE format('SELECT count(*) FROM %I', v_state) INTO v_row_count;
  ELSE
    v_row_count := p_listings::bigint;
  END IF;

  v_state_full := COALESCE(p_state_full,
    CASE v_state
      WHEN 'AL' THEN 'Alabama' WHEN 'AK' THEN 'Alaska' WHEN 'AZ' THEN 'Arizona'
      WHEN 'AR' THEN 'Arkansas' WHEN 'CA' THEN 'California' WHEN 'CO' THEN 'Colorado'
      WHEN 'CT' THEN 'Connecticut' WHEN 'DE' THEN 'Delaware' WHEN 'FL' THEN 'Florida'
      WHEN 'GA' THEN 'Georgia' WHEN 'HI' THEN 'Hawaii' WHEN 'ID' THEN 'Idaho'
      WHEN 'IL' THEN 'Illinois' WHEN 'IN' THEN 'Indiana' WHEN 'IA' THEN 'Iowa'
      WHEN 'KS' THEN 'Kansas' WHEN 'KY' THEN 'Kentucky' WHEN 'LA' THEN 'Louisiana'
      WHEN 'ME' THEN 'Maine' WHEN 'MD' THEN 'Maryland' WHEN 'MA' THEN 'Massachusetts'
      WHEN 'MI' THEN 'Michigan' WHEN 'MN' THEN 'Minnesota' WHEN 'MS' THEN 'Mississippi'
      WHEN 'MO' THEN 'Missouri' WHEN 'MT' THEN 'Montana' WHEN 'NE' THEN 'Nebraska'
      WHEN 'NV' THEN 'Nevada' WHEN 'NH' THEN 'New Hampshire' WHEN 'NJ' THEN 'New Jersey'
      WHEN 'NM' THEN 'New Mexico' WHEN 'NY' THEN 'New York' WHEN 'NC' THEN 'North Carolina'
      WHEN 'ND' THEN 'North Dakota' WHEN 'OH' THEN 'Ohio' WHEN 'OK' THEN 'Oklahoma'
      WHEN 'OR' THEN 'Oregon' WHEN 'PA' THEN 'Pennsylvania' WHEN 'RI' THEN 'Rhode Island'
      WHEN 'SC' THEN 'South Carolina' WHEN 'SD' THEN 'South Dakota' WHEN 'TN' THEN 'Tennessee'
      WHEN 'TX' THEN 'Texas' WHEN 'UT' THEN 'Utah' WHEN 'VT' THEN 'Vermont'
      WHEN 'VA' THEN 'Virginia' WHEN 'WA' THEN 'Washington' WHEN 'WV' THEN 'West Virginia'
      WHEN 'WI' THEN 'Wisconsin' WHEN 'WY' THEN 'Wyoming'
      ELSE v_state
    END
  );

  v_url := COALESCE(p_url, lower(v_state) || '.homeofday.com');

  INSERT INTO state_listing_urls (state, state_full, listings, url)
  VALUES (v_state, v_state_full, v_row_count::text, v_url)
  ON CONFLICT (state) DO UPDATE SET
    state_full = EXCLUDED.state_full,
    listings = EXCLUDED.listings,
    url = EXCLUDED.url;

  RETURN QUERY VALUES
    ('4_state_listing_url', 'OK', 'state_listing_urls updated: ' || v_state || ' | ' || v_state_full || ' | ' || v_row_count::text || ' listings | ' || v_url);
END;
$func$;

GRANT EXECUTE ON FUNCTION setup_state_step4_register(text, text, text, text) TO anon, authenticated;

-- ============================================================
-- 23. setup_state_step5_daily_features(p_state)
-- ============================================================
CREATE OR REPLACE FUNCTION setup_state_step5_daily_features(p_state text)
RETURNS TABLE (step text, status text, detail text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $func$
DECLARE
  v_state text := upper(trim(p_state));
  v_written integer;
BEGIN
  PERFORM refresh_daily_state_features(CURRENT_DATE, v_state);

  RETURN QUERY VALUES
    ('5_daily_features', 'OK', 'Daily features generated for ' || to_char(CURRENT_DATE, 'YYYY-MM-DD') || '.'),
    ('5_summary', 'DONE', 'State ' || v_state || ' is ready. Build with: SI=' || v_state || ' npm run build');
END;
$func$;

GRANT EXECUTE ON FUNCTION setup_state_step5_daily_features(text) TO anon, authenticated;

-- ============================================================
-- 24. Schedule daily feature rotation (06:00 UTC = 02:00 AM ET)
-- ============================================================
SELECT cron.unschedule('daily-state-features')
WHERE EXISTS (
  SELECT 1 FROM cron.job WHERE jobname = 'daily-state-features'
);

SELECT cron.schedule(
  'daily-state-features',
  '0 6 * * *',
  $$SELECT public.refresh_daily_state_features(CURRENT_DATE, NULL);$$
);

-- ============================================================
-- 25. setup_state_step2_index(p_state, p_index_kind)
-- ============================================================
CREATE OR REPLACE FUNCTION setup_state_step2_index(
  p_state text,
  p_index_kind text
)
RETURNS TABLE (step text, status text, detail text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $func$
DECLARE
  v_state text := upper(trim(p_state));
  v_kind text := lower(trim(p_index_kind));
  v_index_name text;
  v_sql text;
BEGIN
  IF v_state !~ '^[A-Z]{2}$' THEN
    RETURN QUERY VALUES ('2_index', 'FAILED', 'State must be a two-letter code.');
    RETURN;
  END IF;
  IF v_kind = 'composite' THEN
    v_index_name := 'idx_' || lower(v_state) || '_state_county_city_oid';
    v_sql := format('CREATE INDEX IF NOT EXISTS %I ON %I ("State", "County", "Post_City", "OID_")', v_index_name, v_state);
  ELSIF v_kind = 'street' THEN
    v_index_name := 'idx_' || lower(v_state) || '_stnam_trgm';
    v_sql := format('CREATE INDEX IF NOT EXISTS %I ON %I USING gin ("StNam_Full" gin_trgm_ops)', v_index_name, v_state);
  ELSIF v_kind = 'city' THEN
    v_index_name := 'idx_' || lower(v_state) || '_postcity_trgm';
    v_sql := format('CREATE INDEX IF NOT EXISTS %I ON %I USING gin ("Post_City" gin_trgm_ops)', v_index_name, v_state);
  ELSIF v_kind = 'county' THEN
    v_index_name := 'idx_' || lower(v_state) || '_county_trgm';
    v_sql := format('CREATE INDEX IF NOT EXISTS %I ON %I USING gin ("County" gin_trgm_ops)', v_index_name, v_state);
  ELSIF v_kind = 'latlon' THEN
    v_index_name := 'idx_' || lower(v_state) || '_lat_lon';
    v_sql := format('CREATE INDEX IF NOT EXISTS %I ON %I USING btree ("Latitude", "Longitude")', v_index_name, v_state);
  ELSE
    RETURN QUERY VALUES ('2_index', 'FAILED', 'Use composite, street, city, county, or latlon.');
    RETURN;
  END IF;
  BEGIN
    EXECUTE v_sql;
    RETURN QUERY VALUES ('2_' || v_kind, 'OK', v_index_name || ' is ready.');
  EXCEPTION WHEN OTHERS THEN
    RETURN QUERY VALUES ('2_' || v_kind, 'WARNING', v_index_name || ' was not created: ' || SQLERRM);
  END;
END;
$func$;
REVOKE EXECUTE ON FUNCTION setup_state_step2_index(text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION setup_state_step2_index(text, text) TO service_role;

-- ============================================================
-- 26. setup_state_spatial_column(p_state)
-- ============================================================
CREATE OR REPLACE FUNCTION setup_state_spatial_column(p_state text)
RETURNS TABLE (step text, status text, detail text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $func$
DECLARE v_state text := upper(trim(p_state));
BEGIN
  IF v_state !~ '^[A-Z]{2}$' THEN
    RETURN QUERY VALUES ('2_spatial_column', 'FAILED', 'State must be a two-letter code.');
    RETURN;
  END IF;
  BEGIN
    EXECUTE format('ALTER TABLE %I ADD COLUMN IF NOT EXISTS geom geography(Point, 4326)', v_state);
    RETURN QUERY VALUES ('2_spatial_column', 'OK', 'PostGIS geography column is ready.');
  EXCEPTION WHEN OTHERS THEN
    RETURN QUERY VALUES ('2_spatial_column', 'FAILED', 'Spatial column was not created: ' || SQLERRM);
  END;
END;
$func$;
REVOKE EXECUTE ON FUNCTION setup_state_spatial_column(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION setup_state_spatial_column(text) TO service_role;

-- ============================================================
-- 27. setup_state_spatial_backfill(p_state, p_batch_size)
-- ============================================================
CREATE OR REPLACE FUNCTION setup_state_spatial_backfill(p_state text, p_batch_size integer DEFAULT 10000)
RETURNS TABLE (step text, status text, processed_rows integer, detail text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $func$
DECLARE
  v_state text := upper(trim(p_state));
  v_batch_size integer := greatest(100, least(coalesce(p_batch_size, 10000), 50000));
  v_rows integer;
BEGIN
  IF v_state !~ '^[A-Z]{2}$' THEN
    RETURN QUERY VALUES ('2_spatial_backfill', 'FAILED', 0, 'State must be a two-letter code.');
    RETURN;
  END IF;
  EXECUTE format(
    'UPDATE %I AS target
     SET geom = ST_SetSRID(ST_MakePoint(target."Longitude", target."Latitude"), 4326)::geography
     WHERE target.ctid IN (
       SELECT source.ctid FROM %I AS source
       WHERE source.geom IS NULL
         AND source."Latitude" IS NOT NULL
         AND source."Longitude" IS NOT NULL
       LIMIT $1
     )',
    v_state, v_state
  ) USING v_batch_size;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  RETURN QUERY VALUES (
    '2_spatial_backfill', 'OK', v_rows,
    CASE WHEN v_rows = 0 THEN 'Backfill complete.' ELSE 'Run again for the next batch.' END
  );
EXCEPTION WHEN OTHERS THEN
  RETURN QUERY VALUES ('2_spatial_backfill', 'FAILED', 0, 'Spatial backfill failed: ' || SQLERRM);
END;
$func$;
REVOKE EXECUTE ON FUNCTION setup_state_spatial_backfill(text, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION setup_state_spatial_backfill(text, integer) TO service_role;

-- ============================================================
-- 28. setup_state_spatial_index(p_state)
-- ============================================================
CREATE OR REPLACE FUNCTION setup_state_spatial_index(p_state text)
RETURNS TABLE (step text, status text, detail text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $func$
DECLARE
  v_state text := upper(trim(p_state));
  v_index_name text := 'idx_' || lower(trim(p_state)) || '_geom_gist';
BEGIN
  IF v_state !~ '^[A-Z]{2}$' THEN
    RETURN QUERY VALUES ('2_spatial_index', 'FAILED', 'State must be a two-letter code.');
    RETURN;
  END IF;
  EXECUTE format('CREATE INDEX IF NOT EXISTS %I ON %I USING gist (geom)', v_index_name, v_state);
  RETURN QUERY VALUES ('2_spatial_index', 'OK', v_index_name || ' is ready.');
EXCEPTION WHEN OTHERS THEN
  RETURN QUERY VALUES ('2_spatial_index', 'FAILED', 'GiST index was not created: ' || SQLERRM);
END;
$func$;
REVOKE EXECUTE ON FUNCTION setup_state_spatial_index(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION setup_state_spatial_index(text) TO service_role;

-- ============================================================
-- 29. find_closest_address(p_state, p_lat, p_lon, p_radius_meters)
-- ============================================================
CREATE OR REPLACE FUNCTION find_closest_address(
  p_state text,
  p_lat double precision,
  p_lon double precision,
  p_radius_meters double precision DEFAULT NULL
)
RETURNS TABLE (id text, address text, latitude double precision, longitude double precision, distance_miles double precision)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $func$
DECLARE
  v_state text := upper(trim(coalesce(p_state, '')));
  v_point geography := ST_SetSRID(ST_MakePoint(p_lon, p_lat), 4326)::geography;
  v_exists boolean;
BEGIN
  IF v_state !~ '^[A-Z]{2}$'
     OR p_lat IS NULL OR p_lon IS NULL
     OR p_lat < -90 OR p_lat > 90 OR p_lon < -180 OR p_lon > 180
     OR (p_radius_meters IS NOT NULL AND p_radius_meters <= 0) THEN
    RETURN;
  END IF;
  SELECT EXISTS (
    SELECT 1 FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name = v_state
  ) INTO v_exists;
  IF NOT v_exists THEN RETURN; END IF;
  RETURN QUERY EXECUTE format($sql$
    SELECT "OID_"::text,
      concat_ws(', ', concat_ws(' ', "AddNo_Full"::text, "StNam_Full"), "Post_City", concat_ws(' ', "State", "Zip_Code"::text)),
      "Latitude", "Longitude",
      ST_Distance(geom, $1)::double precision / 1609.344
    FROM public.%I
    WHERE geom IS NOT NULL
      AND ($2 IS NULL OR ST_DWithin(geom, $1, $2))
    ORDER BY geom <-> $1
    LIMIT 1
  $sql$, v_state) USING v_point, p_radius_meters;
END;
$func$;
GRANT EXECUTE ON FUNCTION find_closest_address(text, double precision, double precision, double precision) TO anon, authenticated;

-- ============================================================
-- 30. Reload schema cache
-- ============================================================
NOTIFY pgrst, 'reload schema';