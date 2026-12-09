/*
=====================================================================================
 HOME OF DAY — TURNKEY STATE SETUP (LARGE DATABASE variant, December 1, 2026)
=====================================================================================
Based on turnkey_setup-LARGEDB-11-15-26.sql, updated 12-1-26 with all fixes
from the RI deployment (496K rows) that also apply to large state tables.
Based originally on turnkey_setup-11-14-26.sql, modified for state tables
with 3M+ rows.

WHAT'S NEW IN 12-1-26 (transplanted from the 12-1-26 regular turnkey /
RI deployment):
  1. search_homes(): every dynamic statement is now a dollar-quoted $q$
     string. The old doubled-quote style mixed with format() specifiers
     failed at runtime with 'type "s" does not exist' (42704).
  2. search_homes(): the dynamic SELECT list now matches the 14-column
     RETURNS TABLE exactly (the old list produced 16 expressions, error
     42804 'returned types does not match expected').
  3. get_random_home / get_neighbor_home / search_homes: all RETURN QUERY
     EXECUTE projections cast "latitude"/"longitude" to double precision.
     State CSV loaders may type these columns real/float4, which fails the
     return-type match uncast (error 42804). The RI table needed this.
  4. Literal % wildcards inside format() strings are written %% even when
     the string itself is dollar-quoted (error 22023 otherwise).
  5. Note on empty-city cache rows: refresh_locations_cache writes city=''
     rows, but daily features store those features under city=county_name.
     setup_state_step5_daily_features can therefore report PARTIAL forever
     for exactly one location. Check daily_state_features content before
     looping (the RI 'Providence' case); the feature exists and is served.
  6. Apply via the Supabase MCP apply_migration tool in 3-4 parts
     (tables / core RPCs / daily+setup) — a single ~1,500-line migration
     can hit tool output caps. The RI deployment split even the regular
     script and it worked cleanly.

WHAT THIS VARIANT OMITS (to avoid disk/WAL exhaustion on 5M+ row tables):
  - PostGIS extension and ALL spatial functions (spatial_column, spatial_backfill,
    spatial_index, find_closest_address). PostGIS geometry backfill on 5M rows
    requires ~100 batched UPDATE calls and generates massive WAL.
  - pg_cron daily scheduler. The automatic nightly cron scans the full state
    table county-by-county. On 5M+ rows this can exhaust disk. Daily features
    are generated manually in small batches instead.
  - hash column creation/population on state tables. A mass UPDATE on 5M rows
    to populate hash values exhausted WAL/disk on the previous MI project.
  - Primary key creation on state tables. Adding a PK creates a large index
    that consumes significant disk on 5M rows. The id column from the CSV
    import is used as-is without a formal PK constraint.
  - refresh_home_counts_cache(). This function does SELECT count(*) on the
    full state table. On 5M rows this is a heavy sequential scan. The home
    counts cache table is created but the refresh function is omitted.

WHAT THIS VARIANT KEEPS (essential, low-load infrastructure):
  - All shared tables (state_listing_urls, zip_to_state, locations_cache,
    daily_state_features, home_counts_cache) — tiny empty structures
  - Extensions: earthdistance, pg_trgm (for trigram search syntax), pg_net
    (pg_cron is enabled but no jobs are scheduled)
  - All RPC function definitions (search_homes, get_random_home,
    get_neighbor_home, get_all_locations, get_ranked_locations,
    count_homes_for_location, get_total_homes_count, resolve_state_from_zip,
    get_daily_state_feature, refresh_daily_state_feature_for_location,
    refresh_daily_state_features, refresh_daily_state_features_batched,
    refresh_locations_cache)
  - All RLS policies and grants
  - Setup step functions: step1_verify, step2_index (one-at-a-time),
    step3_cache, step4_register, step5_daily_features
  - The three bug fixes from the 11-14-26 MI deployment:
    a. refresh_locations_cache: adds $1 (state) as first SELECT expression
       (lesson 13c — INSERT had 4 target columns but only 3 SELECT expressions)
    b. refresh_daily_state_features: uses only format() placeholders for
       static values and $1/$2 for parameterized USING values (fixes
       format() parameter conflict that caused silent failures)
    c. daily_state_features: image_url, image_url2, image_url3, listing_url
       are all nullable (fixes NOT NULL violations that caused silent
       EXCEPTION block failures)

WHAT THIS VARIANT MODIFIES for large-DB safety:
  - setup_state_step4_register: when p_listings is NULL, does NOT do
    SELECT count(*) on the state table (heavy on 5M rows). Instead uses
    '0' as a placeholder. Pass the known row count as p_listings.
  - refresh_locations_cache: kept (the GROUP BY scan is unavoidable for
    the city/county dropdown to work). Documented as a heavy operation.
  - setup_state_step5_daily_features: kept but should be run via the
    batched function with group_size 2-3 for 5M+ row tables.
  - No cron.schedule call — daily features are generated manually.

NEW SCHEMA (11-08-26):
  State tables use columns:
    id, source_county, hash, number, street, unit, city, district,
    region, postcode, latitude, longitude

PREREQUISITE:
  Import your state CSV into Supabase as a public table named with the
  two-letter state code (e.g. MI). Required columns:
    id, source_county, number, street, city, postcode, latitude, longitude
  The hash column is NOT required (omitted in this variant).
  The id column does NOT need a primary key constraint (omitted in this variant).

USAGE (molecular setup for large databases):
  Step 1 — Apply this shared infrastructure script once.
  Step 2 — Import the state CSV as table "MI" (already done if rows are present).
  Step 3 — Verify:
           SELECT * FROM setup_state_step1_verify('MI');
  Step 4 — Build each index separately, checking disk space after EACH:
           SELECT * FROM setup_state_step2_index('MI', 'composite');
           -- Check disk space. If OK, continue:
           SELECT * FROM setup_state_step2_index('MI', 'street');
           -- Check disk space. If OK, continue:
           SELECT * FROM setup_state_step2_index('MI', 'city');
           -- Check disk space. If OK, continue:
           SELECT * FROM setup_state_step2_index('MI', 'county');
           -- Check disk space. If OK, continue:
           SELECT * FROM setup_state_step2_index('MI', 'latlon');
  Step 5 — Refresh location cache (scans full table — may take several minutes):
           SELECT * FROM setup_state_step3_cache('MI');
  Step 6 — Register with known row count (AVOID count(*) on 5M rows):
           SELECT * FROM setup_state_step4_register('MI', NULL, '5173418', NULL);
  Step 7 — Populate zip_to_state:
           INSERT INTO zip_to_state (zip_code, state)
           SELECT DISTINCT postcode, 'MI' FROM "MI"
           WHERE postcode IS NOT NULL AND trim(postcode) <> ''
           ON CONFLICT (zip_code) DO NOTHING;
  Step 8 — Daily features in TINY batches (2 counties at a time for 5M+ rows):
           SELECT * FROM refresh_daily_state_features_batched(CURRENT_DATE, 'MI', 2);
           -- Repeat until it returns 0. Each call processes 2 counties.

  Replace MI with your state code. If any operation fails or times out,
  stop there and resume from that exact operation.

  FOR MAINTENANCE WINDOW (optional, do NOT attempt during initial setup):
  - Add hash column: ALTER TABLE "MI" ADD COLUMN IF NOT EXISTS hash text
    DEFAULT md5("id"::text); (uses DEFAULT, no mass UPDATE)
  - Add primary key: ALTER TABLE "MI" ALTER COLUMN id SET NOT NULL;
    ALTER TABLE "MI" ADD PRIMARY KEY (id);
  - Enable PostGIS spatial backfill in bounded batches
  - Schedule cron for automatic daily features

CORRECTED 11-15-26 — MASTER LOOKUPS
  fetchStateListingUrls() and stateResolver.ts state_listing_urls lookups must
  use masterSupabase. ZIP resolution and all state-specific RPCs remain on the
  current-state supabase client. If the master anon key is missing or still a
  placeholder, the selector shows Coming Soon for every state and Homes Available
  shows a dash.

FRONTEND:
  The shared frontend uses two public Supabase connections:
    VITE_SUPABASE_URL / VITE_SUPABASE_ANON_KEY
      Current-state database for Box3, search, daily features, and RPCs.
    VITE_MASTER_SUPABASE_URL / VITE_MASTER_SUPABASE_ANON_KEY
      Shared master database (rnnympqmqnczburucqxn.supabase.co) for
      state_listing_urls, the state selector, and the all-state
      Homes Available total. Each new state must be registered in
      BOTH the local and master state_listing_urls.

This script is idempotent — safe to run multiple times.
It does NOT drop or delete any existing data.
=====================================================================================
*/

-- ============================================================
-- 0. Extensions (PostGIS OMITTED for large-DB variant)
-- ============================================================
CREATE EXTENSION IF NOT EXISTS cube WITH SCHEMA extensions;
CREATE EXTENSION IF NOT EXISTS earthdistance;
CREATE EXTENSION IF NOT EXISTS pg_trgm;
CREATE EXTENSION IF NOT EXISTS pg_cron;
CREATE EXTENSION IF NOT EXISTS pg_net;


-- ============================================================
-- 1. state_listing_urls table
-- ============================================================
-- This table is required locally for state-agnostic cache refresh and setup
-- functions. The shared frontend reads the master database's copy for the
-- state selector and all-state Homes Available total. Register each new state
-- in both the state database and the master database.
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
-- 4. daily_state_features table (nullable image columns — bug fix 13c)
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
--    FIX 13c: INSERT has 4 target columns (state, county_name, city,
--    listing_count) and SELECT now has 4 expressions — $1 as state,
--    then county, city, count. COALESCE handles NULL city values.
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
       SELECT $1, trim("source_county"), COALESCE(trim("city"), ''''), COUNT(*)::bigint
       FROM %I
       WHERE "source_county" IS NOT NULL AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
       GROUP BY trim("source_county"), COALESCE(trim("city"), '''')',
      v_state
    ) USING v_state;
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
         SELECT $1, trim("source_county"), COALESCE(trim("city"), ''''), COUNT(*)::bigint
         FROM %I
         WHERE "source_county" IS NOT NULL AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
         GROUP BY trim("source_county"), COALESCE(trim("city"), '''')',
        v_state
      ) USING v_state;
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
      "latitude"::double precision,
      "longitude"::double precision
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
       to_char(now(), $8::text), $9::text, "latitude"::double precision, "longitude"::double precision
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
       to_char(now(), $8::text), $9::text, "latitude"::double precision, "longitude"::double precision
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

-- ============================================================
-- 14. search_homes(p_term, p_state, p_limit, p_lat, p_lon)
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
  PERFORM set_config('statement_timeout', '45000', true);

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
  -- 12-1-26 FIX: every dynamic statement below is a dollar-quoted $q$
  -- string (the old doubled-quote style broke at runtime with
  -- 'type "s" does not exist'), literal % wildcards are written %%
  -- because they pass through format(), the SELECT list matches the
  -- 14-column RETURNS TABLE exactly (the old list returned 16), and
  -- latitude/longitude are cast to double precision (state CSVs may
  -- type them as real, which fails the return-type match uncast).
  IF v_has_coordinates THEN
    RETURN QUERY EXECUTE format(
      $q$SELECT "id"::text,
              $4::text,
              concat(COALESCE("number"::text, ''), ' ', COALESCE("street", ''), ', ', COALESCE("city", ''), ', ', '%s', ' ', COALESCE("postcode"::text, '')),
              COALESCE("city", ''),
              $2::text,
              COALESCE("source_county", ''),
              NULL::text, NULL::text, NULL::text, NULL::text,
              to_char(now(), 'YYYY-MM-DD"T"HH24:MI:SS'),
              'homes1',
              "latitude"::double precision, "longitude"::double precision
       FROM public.%I
       WHERE "latitude" IS NOT NULL AND "longitude" IS NOT NULL
         AND "latitude" BETWEEN $1 - 0.1 AND $1 + 0.1
         AND "longitude" BETWEEN $2 - 0.1 AND $2 + 0.1
       ORDER BY (("latitude" - $1) ^ 2 + ("longitude" - $2) ^ 2)
       LIMIT $3$q$, v_state
    ) USING p_lat, p_lon, v_limit, to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD');
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    IF v_rows > 0 THEN RETURN; END IF;
  END IF;

  -- 2. Numbered address: match number + street ONLY, no fallback
  IF v_is_address THEN
    RETURN QUERY EXECUTE format(
      $q$SELECT "id"::text,
              $4::text,
              concat(COALESCE("number"::text, ''), ' ', COALESCE("street", ''), ', ', COALESCE("city", ''), ', ', '%s', ' ', COALESCE("postcode"::text, '')),
              COALESCE("city", ''),
              $2::text,
              COALESCE("source_county", ''),
              NULL::text, NULL::text, NULL::text, NULL::text,
              to_char(now(), 'YYYY-MM-DD"T"HH24:MI:SS'),
              'homes1',
              "latitude"::double precision, "longitude"::double precision
       FROM public.%I
       WHERE "number" = $1
         AND "street" ILIKE '%%' || $2 || '%%'
         AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
       ORDER BY similarity("street", $2) DESC, "id"
       LIMIT $3$q$, v_state
    ) USING v_address_number, v_street_term, v_limit, to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD');
    RETURN;
  END IF;

  -- 3. ZIP code search
  IF v_is_zip THEN
    RETURN QUERY EXECUTE format(
      $q$SELECT "id"::text,
              $3::text,
              concat(COALESCE("number"::text, ''), ' ', COALESCE("street", ''), ', ', COALESCE("city", ''), ', ', '%s', ' ', COALESCE("postcode"::text, '')),
              COALESCE("city", ''),
              $2::text,
              COALESCE("source_county", ''),
              NULL::text, NULL::text, NULL::text, NULL::text,
              to_char(now(), 'YYYY-MM-DD"T"HH24:MI:SS'),
              'homes1',
              "latitude"::double precision, "longitude"::double precision
       FROM public.%I
       WHERE "postcode" = $1 AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
       ORDER BY "id" LIMIT $4$q$, v_state
    ) USING v_zip, v_term, to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD'), v_limit;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    IF v_rows > 0 THEN RETURN; END IF;
  END IF;

  -- 4. City name search
  RETURN QUERY EXECUTE format(
    $q$SELECT "id"::text,
            $3::text,
            concat(COALESCE("number"::text, ''), ' ', COALESCE("street", ''), ', ', COALESCE("city", ''), ', ', '%s', ' ', COALESCE("postcode"::text, '')),
            COALESCE("city", ''),
            $2::text,
            COALESCE("source_county", ''),
            NULL::text, NULL::text, NULL::text, NULL::text,
            to_char(now(), 'YYYY-MM-DD"T"HH24:MI:SS'),
            'homes1',
            "latitude"::double precision, "longitude"::double precision
     FROM public.%I
     WHERE "city" ILIKE $1 || '%%'
       AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
     ORDER BY "id" LIMIT $4$q$, v_state
  ) USING v_term, v_state, to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD'), v_limit;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows > 0 THEN RETURN; END IF;

  -- 5. County name search
  RETURN QUERY EXECUTE format(
    $q$SELECT "id"::text,
            $3::text,
            concat(COALESCE("number"::text, ''), ' ', COALESCE("street", ''), ', ', COALESCE("city", ''), ', ', '%s', ' ', COALESCE("postcode"::text, '')),
            COALESCE("city", ''),
            $2::text,
            COALESCE("source_county", ''),
            NULL::text, NULL::text, NULL::text, NULL::text,
            to_char(now(), 'YYYY-MM-DD"T"HH24:MI:SS'),
            'homes1',
            "latitude"::double precision, "longitude"::double precision
     FROM public.%I
     WHERE "source_county" ILIKE $1 || '%%'
       AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
     ORDER BY "id" LIMIT $4$q$, v_state
  ) USING v_term, v_state, to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD'), v_limit;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows > 0 THEN RETURN; END IF;

  -- 6. Street name (trigram) search
  RETURN QUERY EXECUTE format(
    $q$SELECT "id"::text,
            $3::text,
            concat(COALESCE("number"::text, ''), ' ', COALESCE("street", ''), ', ', COALESCE("city", ''), ', ', '%s', ' ', COALESCE("postcode"::text, '')),
            COALESCE("city", ''),
            $2::text,
            COALESCE("source_county", ''),
            NULL::text, NULL::text, NULL::text, NULL::text,
            to_char(now(), 'YYYY-MM-DD"T"HH24:MI:SS'),
            'homes1',
            "latitude"::double precision, "longitude"::double precision
     FROM public.%I
     WHERE "street" %% $1
       AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
     ORDER BY similarity("street", $1) DESC, "id"
     LIMIT $4$q$, v_state
  ) USING v_term, v_state, to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD'), v_limit;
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
      'SELECT EXISTS (SELECT 1 FROM %I WHERE "source_county" LIKE $1 || ''%%'' AND "city" IS NOT NULL AND lower(trim("city")) NOT IN ('''', ''not stated'', ''unknown'', ''n/a''))',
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
      SELECT "id"::text AS oid_text,
        concat(COALESCE("number"::text, ''''), '' '', COALESCE("street", ''''), '', '', COALESCE("city", ''''), '', '', $2::text, '' '', COALESCE("postcode"::text, '''')) AS content,
        "latitude"::double precision AS lat, "longitude"::double precision AS lon
      FROM %I WHERE "source_county" LIKE $1 || ''%%'' AND ($2::text IS NULL OR "city" LIKE $2 || ''%%'')
        AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
        AND ($3::bigint IS NULL OR "id" > $3) ORDER BY "id" LIMIT 1
    ) x', v_state
  ) INTO v_id, v_content, v_latitude, v_longitude USING v_county, v_city, v_previous_id;

  IF v_id IS NULL THEN
    EXECUTE format(
      'SELECT x.oid_text, x.content, x.lat, x.lon FROM (
        SELECT "id"::text AS oid_text,
          concat(COALESCE("number"::text, ''''), '' '', COALESCE("street", ''''), '', '', COALESCE("city", ''''), '', '', $2::text, '' '', COALESCE("postcode"::text, '''')) AS content,
          "latitude"::double precision AS lat, "longitude"::double precision AS lon
        FROM %I WHERE "source_county" LIKE $1 || ''%%'' AND ($2::text IS NULL OR "city" LIKE $2 || ''%%'')
          AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL ORDER BY "id" LIMIT 1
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
--     FIX: uses only format() placeholders for static values and
--     $1/$2 for parameterized USING values (fixes param binding conflict)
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
  v_county text;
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

    FOR v_county IN
      SELECT DISTINCT county_name
      FROM public.locations_cache
      WHERE state = v_state
      ORDER BY county_name
    LOOP
      BEGIN
        EXECUTE format($sql$
          INSERT INTO public.daily_state_features (
            feature_date, state, county_name, city, home_id, content,
            image_url, image_url2, image_url3, listing_url, latitude, longitude
          )
          SELECT $1, %L, t.county_name, t.city_key, t.oid_text, t.content,
                 NULL, NULL, NULL, NULL, t.lat, t.lon
          FROM (
            SELECT DISTINCT ON (
              trim("source_county"),
              CASE WHEN lower(trim("city")) IN ('', 'not stated', 'unknown', 'n/a')
                THEN trim("source_county") ELSE trim("city") END
            )
              trim("source_county") AS county_name,
              CASE WHEN lower(trim("city")) IN ('', 'not stated', 'unknown', 'n/a')
                THEN trim("source_county") ELSE trim("city") END AS city_key,
              "id"::text AS oid_text,
              concat(COALESCE("number"::text, ''), ' ', COALESCE("street", ''),
                ', ', COALESCE("city", ''), ', ', %L,
                ' ', COALESCE("postcode"::text, '')) AS content,
              "latitude"::double precision AS lat,
              "longitude"::double precision AS lon
            FROM public.%I
            WHERE trim("source_county") = $2
              AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
            ORDER BY trim("source_county"),
              CASE WHEN lower(trim("city")) IN ('', 'not stated', 'unknown', 'n/a')
                THEN trim("source_county") ELSE trim("city") END,
              "id"
          ) t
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
        $sql$, v_state, v_state, v_state) USING p_date, v_county;

        GET DIAGNOSTICS v_count = ROW_COUNT;
        v_written := v_written + v_count;
      EXCEPTION WHEN OTHERS THEN
        RAISE NOTICE 'County % failed: %', v_county, SQLERRM;
      END;
    END LOOP;
  END LOOP;

  RETURN v_written;
END;
$function$;

REVOKE ALL ON FUNCTION refresh_daily_state_features(date, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION refresh_daily_state_features(date, text) TO service_role;

-- ============================================================
-- 17a. refresh_daily_state_features_batched(p_date, p_state, p_county_group_size)
--      For 5M+ row states, use group_size 2 to keep each call lightweight.
-- ============================================================
CREATE OR REPLACE FUNCTION refresh_daily_state_features_batched(
  p_date date DEFAULT CURRENT_DATE,
  p_state text DEFAULT NULL,
  p_county_group_size integer DEFAULT 8
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_state text := upper(trim(p_state));
  v_county text;
  v_group_size integer := greatest(1, least(p_county_group_size, 20));
  v_written integer := 0;
  v_count integer;
  v_processed integer := 0;
BEGIN
  IF v_state IS NULL OR v_state = '' THEN
    RETURN -1;
  END IF;

  FOR v_county IN
    SELECT lc.county_name
    FROM public.locations_cache lc
    WHERE lc.state = v_state
      AND NOT EXISTS (
        SELECT 1 FROM public.daily_state_features dsf
        WHERE dsf.feature_date = p_date
          AND dsf.state = v_state
          AND dsf.county_name = lc.county_name
          AND dsf.city = lc.city
      )
    ORDER BY lc.county_name
    LIMIT v_group_size
  LOOP
    BEGIN
      EXECUTE format($sql$
        INSERT INTO public.daily_state_features (
          feature_date, state, county_name, city, home_id, content,
          image_url, image_url2, image_url3, listing_url, latitude, longitude
        )
        SELECT $1, %L, t.county_name, t.city_key, t.oid_text, t.content,
               NULL, NULL, NULL, NULL, t.lat, t.lon
        FROM (
          SELECT DISTINCT ON (
            trim("source_county"),
            CASE WHEN lower(trim("city")) IN ('', 'not stated', 'unknown', 'n/a')
              THEN trim("source_county") ELSE trim("city") END
          )
            trim("source_county") AS county_name,
            CASE WHEN lower(trim("city")) IN ('', 'not stated', 'unknown', 'n/a')
              THEN trim("source_county") ELSE trim("city") END AS city_key,
            "id"::text AS oid_text,
            concat(COALESCE("number"::text, ''), ' ', COALESCE("street", ''),
              ', ', COALESCE("city", ''), ', ', %L,
              ' ', COALESCE("postcode"::text, '')) AS content,
            "latitude"::double precision AS lat,
            "longitude"::double precision AS lon
          FROM public.%I
          WHERE trim("source_county") = $2
            AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
          ORDER BY trim("source_county"),
            CASE WHEN lower(trim("city")) IN ('', 'not stated', 'unknown', 'n/a')
              THEN trim("source_county") ELSE trim("city") END,
            "id"
        ) t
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
      $sql$, v_state, v_state, v_state) USING p_date, v_county;

      GET DIAGNOSTICS v_count = ROW_COUNT;
      v_written := v_written + v_count;
      v_processed := v_processed + 1;
    EXCEPTION WHEN OTHERS THEN
      RAISE NOTICE 'County % failed: %', v_county, SQLERRM;
    END;
  END LOOP;

  RETURN v_written;
END;
$function$;

REVOKE ALL ON FUNCTION refresh_daily_state_features_batched(date, text, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION refresh_daily_state_features_batched(date, text, integer) TO service_role;

-- ============================================================
-- 18. setup_state_step1_verify(p_state)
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
    AND column_name = 'id'
  ) INTO v_col_exists;

  IF NOT v_col_exists THEN
    RETURN QUERY VALUES
      ('1_verify_columns', 'FAILED', 'Table "' || v_state || '" is missing required column "id". Ensure the CSV has: id, source_county, number, street, city, postcode, latitude, longitude.');
    RETURN;
  END IF;

  RETURN QUERY VALUES
    ('1_verify_columns', 'OK', 'Required columns present.');
END;
$func$;

GRANT EXECUTE ON FUNCTION setup_state_step1_verify(text) TO anon, authenticated;

-- ============================================================
-- 19. setup_state_step2_indexes(p_state) — kept for compatibility
--     but for 5M+ row tables, use setup_state_step2_index (singular) instead.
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
      'CREATE INDEX IF NOT EXISTS idx_%s_county_city_id ON %I ("source_county", "city", "id")',
      lower(v_state), v_state
    );
    RETURN QUERY VALUES
      ('2_composite_index', 'OK', 'Composite btree index created on ("source_county", "city", "id").');
  EXCEPTION WHEN OTHERS THEN
    RETURN QUERY VALUES
      ('2_composite_index', 'WARNING', 'Composite index creation skipped: ' || SQLERRM);
  END;

  BEGIN
    EXECUTE format(
      'CREATE INDEX IF NOT EXISTS idx_%s_stnam_trgm ON %I USING gin ("street" gin_trgm_ops)',
      lower(v_state), v_state
    );
    EXECUTE format(
      'CREATE INDEX IF NOT EXISTS idx_%s_postcity_trgm ON %I USING gin ("city" gin_trgm_ops)',
      lower(v_state), v_state
    );
    EXECUTE format(
      'CREATE INDEX IF NOT EXISTS idx_%s_county_trgm ON %I USING gin ("source_county" gin_trgm_ops)',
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
      'CREATE INDEX IF NOT EXISTS idx_%s_lat_lon ON %I USING btree ("latitude", "longitude")',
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
-- 20. setup_state_step3_cache(p_state)
--     WARNING: This scans the full state table (GROUP BY). On 5M+ rows
--     it may take several minutes and generate significant temp disk usage.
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
-- 21. setup_state_step4_register(p_state, p_state_full, p_listings, p_url)
--     LARGEDB FIX: when p_listings is NULL, does NOT do SELECT count(*)
--     on the state table. Uses '0' as placeholder. Pass the known row
--     count as p_listings to avoid a heavy full-table scan.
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
  v_row_count text;
  v_state_full text;
  v_url text;
BEGIN
  -- LARGEDB: use provided count or '0' — never SELECT count(*) on 5M rows
  v_row_count := COALESCE(p_listings, '0');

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
  VALUES (v_state, v_state_full, v_row_count, v_url)
  ON CONFLICT (state) DO UPDATE SET
    state_full = EXCLUDED.state_full,
    listings = EXCLUDED.listings,
    url = EXCLUDED.url;

  RETURN QUERY VALUES
    ('4_state_listing_url', 'OK', 'state_listing_urls updated: ' || v_state || ' | ' || v_state_full || ' | ' || v_row_count || ' listings | ' || v_url);
END;
$func$;

GRANT EXECUTE ON FUNCTION setup_state_step4_register(text, text, text, text) TO anon, authenticated;

-- ============================================================
-- 22. setup_state_step5_daily_features(p_state)
--     For 5M+ row tables, this may time out. Use the batched function
--     directly with group_size 2:
--     SELECT * FROM refresh_daily_state_features_batched(CURRENT_DATE, 'MI', 2);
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
  v_remaining integer;
BEGIN
  PERFORM refresh_daily_state_features(CURRENT_DATE, v_state);

  SELECT count(*) INTO v_remaining
  FROM public.locations_cache lc
  WHERE lc.state = v_state
    AND NOT EXISTS (
      SELECT 1 FROM public.daily_state_features dsf
      WHERE dsf.feature_date = CURRENT_DATE
        AND dsf.state = v_state
        AND dsf.county_name = lc.county_name
        AND dsf.city = lc.city
    );

  IF v_remaining > 0 THEN
    RETURN QUERY VALUES
      ('5_daily_features', 'PARTIAL', v_remaining::text || ' locations still missing. Run: SELECT * FROM refresh_daily_state_features_batched(CURRENT_DATE, ''' || v_state || ''', 2);'),
      ('5_summary', 'PARTIAL', 'State ' || v_state || ' partially ready. ' || v_remaining::text || ' locations need retry with group_size 2.');
  ELSE
    RETURN QUERY VALUES
      ('5_daily_features', 'OK', 'Daily features generated for ' || to_char(CURRENT_DATE, 'YYYY-MM-DD') || '.'),
      ('5_summary', 'DONE', 'State ' || v_state || ' is ready. Build with: SI=' || v_state || ' npm run build');
  END IF;
END;
$func$;

GRANT EXECUTE ON FUNCTION setup_state_step5_daily_features(text) TO anon, authenticated;

-- ============================================================
-- 23. setup_state_step2_index(p_state, p_index_kind) — one index per call
--     For 5M+ row tables, create each index separately and check disk
--     space after EACH one. If disk is low, STOP and defer remaining
--     indexes to a maintenance window.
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
    v_sql := format('CREATE INDEX IF NOT EXISTS %I ON %I ("source_county", "city", "id")', v_index_name, v_state);
  ELSIF v_kind = 'street' THEN
    v_index_name := 'idx_' || lower(v_state) || '_stnam_trgm';
    v_sql := format('CREATE INDEX IF NOT EXISTS %I ON %I USING gin ("street" gin_trgm_ops)', v_index_name, v_state);
  ELSIF v_kind = 'city' THEN
    v_index_name := 'idx_' || lower(v_state) || '_postcity_trgm';
    v_sql := format('CREATE INDEX IF NOT EXISTS %I ON %I USING gin ("city" gin_trgm_ops)', v_index_name, v_state);
  ELSIF v_kind = 'county' THEN
    v_index_name := 'idx_' || lower(v_state) || '_county_trgm';
    v_sql := format('CREATE INDEX IF NOT EXISTS %I ON %I USING gin ("source_county" gin_trgm_ops)', v_index_name, v_state);
  ELSIF v_kind = 'latlon' THEN
    v_index_name := 'idx_' || lower(v_state) || '_lat_lon';
    v_sql := format('CREATE INDEX IF NOT EXISTS %I ON %I USING btree ("latitude", "longitude")', v_index_name, v_state);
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
-- NO pg_cron schedule (LARGEDB variant omits automatic daily scans)
-- NO PostGIS spatial functions (LARGEDB variant omits geometry backfill)
-- NO refresh_home_counts_cache (LARGEDB variant omits full-table count)
-- ============================================================

-- ============================================================
-- Reload schema cache
-- ============================================================
NOTIFY pgrst, 'reload schema';

-- ============================================================
-- LARGE-DATABASE SETUP SEQUENCE (5M+ rows)
-- ============================================================
-- 1. SELECT * FROM setup_state_step1_verify('MI');
-- 2. SELECT * FROM setup_state_step2_index('MI', 'composite');
--    CHECK DISK SPACE before continuing
-- 3. SELECT * FROM setup_state_step2_index('MI', 'street');
--    CHECK DISK SPACE
-- 4. SELECT * FROM setup_state_step2_index('MI', 'city');
--    CHECK DISK SPACE
-- 5. SELECT * FROM setup_state_step2_index('MI', 'county');
--    CHECK DISK SPACE
-- 6. SELECT * FROM setup_state_step2_index('MI', 'latlon');
--    CHECK DISK SPACE
-- 7. SELECT * FROM setup_state_step3_cache('MI');  -- heavy: full table scan
-- 8. SELECT * FROM setup_state_step4_register('MI', NULL, '5173418', NULL);
-- 9. INSERT INTO zip_to_state (zip_code, state)
--    SELECT DISTINCT postcode, 'MI' FROM "MI"
--    WHERE postcode IS NOT NULL AND trim(postcode) <> ''
--    ON CONFLICT (zip_code) DO NOTHING;
-- 10. SELECT * FROM refresh_daily_state_features_batched(CURRENT_DATE, 'MI', 2);
--     REPEAT until it returns 0. Each call processes 2 counties.
--
-- MAINTENANCE WINDOW (optional, NOT during initial setup):
-- -- Add hash column with DEFAULT (no mass UPDATE):
-- ALTER TABLE "MI" ADD COLUMN IF NOT EXISTS hash text DEFAULT md5("id"::text);
-- -- Add primary key:
-- ALTER TABLE "MI" ALTER COLUMN id SET NOT NULL;
-- ALTER TABLE "MI" ADD PRIMARY KEY (id);
-- -- Schedule daily cron:
-- SELECT cron.schedule('daily-state-features', '0 6 * * *',
--   'SELECT public.refresh_daily_state_features(CURRENT_DATE, NULL);');
NOTIFY pgrst, 'reload schema';
