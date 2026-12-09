/*
PORTABLE RELEASE — 12-1-26 (supersedes 11-25-26)
=================================================
Use the clean export, NOT a whole-project copy, for the next server. This
12-1-26 release carries forward the 11-25-26 regular-database setup and is
generalized to install ANY randomly selected state on a NEW platform — the
target state is filled in at run time via the XX/FL placeholders below.
Shared src/, public/, root build configuration,
all ten functions, config.toml, and these two dated setup files ARE the template
versions. Their file inventory is in the generated template-manifest.json.

CONVERSION: SI=XX npm run template (replace XX with the randomly selected
two-letter state). This creates a separate state-template-12-1-26-XX
directory and persists
VITE_STATE_INITIAL=XX there, so ordinary preview/publish builds use that state.
A bare SI=XX is an environment assignment, not a complete deployment command.
The assistant instruction "setup SI=XX" means follow the checklist below;
it cannot provision a server, import state data, or transfer secrets by itself.

Excluded from export: any state's .env/credentials, deploy fingerprints, historical
migrations, .bolt metadata, node_modules, dist, imported CSVs, old backup sources.
Never replay the old migrations on a new database. Keep destination credentials;
set the shared master connection separately. Never store Google/Census server
secrets in the exported files. Browser Google Places key is still shared by
current source; review its approved referrers for the destination before launch.

DEPLOYMENT GATES (do not claim completion before checking each):
1. Import target table XX with NEW SCHEMA columns; verify id, nullable city,
   quoted identifiers, row count, indexes, caches and daily features using the
   staged SQL steps below. Do not run this SQL against an existing live state
   project for a port.
2. Apply turnkey_setup-12-1-26.sql through the destination database tooling.
   The SQL is shared infrastructure, not a complete frontend/functions deploy.
3. Preserve target database credentials; persist target state XX. Configure
   shared master state_listing_urls: state, state_full, listings (text), url.
   Trim state/count strings and commas; Coming soon is not a numeric count.
   Homes Available must sum master counts, not target-only counts (the
   all-state total is read live from the master database; it is not a
   permanent hardcoded expected total).
4. Register target in BOTH local and master state_listing_urls. A master row
   makes the selector active; it does not automatically publish the target site.
5. Deploy all ten functions from this export with a fresh deployment record;
   confirm their actual presence, not just "nothing changed". Each destination
   needs GOOGLE_MAPS_API_KEY and CENSUS_API_KEY (US_CENSUS_API_KEY fallback);
   ZILLAPI_KEY is optional for valuation. Confirm names without recording values.
6. Test native database text search AND Google address fallback. Both must show
   Overview, Demographics, Nearby, map and Street View when coordinates exist.
   Wikipedia uses city/full state, county fallback, free search and skips
   disambiguation. Demographics keeps WI-style Neighborhood/City/County bars.
7. Preview without an SI shell override AND published target domain: home state
   must be XX even after previously saving Texas. Test Census, Wikipedia,
   resolve-state, Street View, county/city selection and daily browsing.
8. Known remaining limitation: Google address badge can still read
   ", <source state code>" when
   city is absent; AreaInfo parses the city separately. Do not claim that badge
   was repaired. Browser checks and a fresh destination deployment remain
   required. Export verification is not proof a new database is ready.

CHAT LESSON CROSS-REFERENCE: missing Census key/fallback name (STEP 4), stale
function deploy hashes (15), Wikipedia lookup (16), missing master connection
(17), AreaInfo hidden on Google searches (18), missing persistent home state
and Texas fallback (19). All original detailed lessons are retained below.

*/
/*
=====================================================================================
 HOME OF DAY — TURNKEY STATE SETUP (December 1, 2026; supersedes 11-25-26)
=====================================================================================

This single SQL script sets up EVERYTHING needed for a new state:
  - All shared tables (locations_cache, daily_state_features, home_counts_cache,
    state_listing_urls, zip_to_state)
  - All extensions (earthdistance, pg_trgm, pg_cron, pg_net)
  - All state-agnostic RPC functions (search, random, neighbor, daily features, counts)
  - resolve_state_from_zip function for instant ZIP-to-state lookup
  - The daily cron scheduler (runs at 06:00 UTC / 02:00 AM Eastern)
  - All RLS policies (public read, service_role write)
  - Individual setup_state_step1 through setup_state_step5 functions
  - setup_state_step2_index(state, index_kind) for one-index-at-a-time setup
  - PostGIS spatial setup, batched geometry backfill, GiST indexing, and
    find_closest_address() for fast nearest-address and distance lookups
    (replaces the single setup_state() to avoid timeouts on large states)

 THIS REPO IS BOTH (a) the live site for its own state and (b) the template
 for the next randomly selected state on a NEW platform via
 "setup SI={State_Initials}". The full template inventory,
 working-vs-template differences and the master checklist
 are at the top of Setup_state-deployment-12-1-26.txt. This SQL covers the
 database only (STEP 1). After it: STEP 2a/2 frontend, STEP 3 URL registration,
 STEP 4 server functions + secrets + Area Information checks (all 10 functions).
 Project-specific, do NOT carry over: supabase/functions-deploy-state.json
 (forces skipped deploys), .env, secrets, supabase/migrations/ history.

WHAT'S NEW IN 12-1-26 (fixes found during the RI deployment, 496K rows):
  1. refresh_locations_cache(): removed the stray ");" after the two
     EXECUTE format(...) USING statements (syntax error 42601 on apply).
  2. Daily cron: the schedule command now uses the $job$ dollar-quote tag.
     The old $SELECT...$ form raised 42601 because the inner statement
     ended with ";" inside the tag.
  3. search_homes(): every dynamic statement is now a dollar-quoted $q$
     string. The old doubled-quote style mixed with format() specifiers
     failed at runtime with 'type "s" does not exist' (42704).
  4. search_homes(): the dynamic SELECT list now matches the 14-column
     RETURNS TABLE exactly (the old list produced 16 expressions, error
     42804 'returned types does not match expected').
  5. All RETURN QUERY EXECUTE projections cast "latitude"/"longitude" to
     double precision. State CSV loaders may type these columns real/float4,
     which fails the return-type match uncast (get_random_home,
     get_neighbor_home, search_homes; error 42804).
  6. Literal % wildcards inside format() strings are written %% even when
     the string itself is dollar-quoted (error 22023 otherwise).
  7. Note on empty-city cache rows: refresh_locations_cache writes city=''
     rows, but daily features store those features under city=county_name.
     setup_state_step5_daily_features can therefore report PARTIAL forever
     for exactly one location. Check daily_state_features content before
     looping (the RI 'Providence' case); the feature exists and is served.
  8. The RI deployment applied this script in 4 parts via apply_migration
     (tables / core RPCs / daily+setup+cron / spatial) because a single
     ~1,800-line migration can hit tool output caps. Splitting is optional
     but recommended on slow links.

WHAT'S NEW IN 11-10-26 (changes from 10-10-26):
  1. The shared frontend uses two Supabase connections: the current-state
     database for Box3 and state-specific RPCs, and a separate master database
     for state_listing_urls, the state selector, and the all-state total.
  2. The state subdomain is authoritative. ky.homeofday.com always initializes
     Kentucky, regardless of saved location, query parameter, or build setting.
  3. The master state_listing_urls listings values are the sole source for the
     all-state Homes Available headline; do not use a single-state count RPC.
  4. After registering a state locally, its state_listing_urls row must also be
     created or updated in the shared master database.
  5. FRONTEND BUILD FIX (rolldown-vite): Bolt's deployment platform uses
     rolldown-vite instead of the real vite package, causing ERR_MODULE_NOT_FOUND
     when vite.config.ts imports from 'vite' or '@vitejs/plugin-react'. The fix
     replaces vite.config.ts with a zero-import vite.config.mjs using esbuild's
     built-in JSX automatic runtime. This is state-agnostic and already applied.
     See Setup_state-deployment-12-1-26.txt STEP 2a for full details and
     supabase/frontend-templates/ for reference copies.

LESSONS FROM IN DEPLOYMENT (1.65M rows, 12 counties, 220 locations):
  - State CSV data may have NULL city values. refresh_locations_cache() and
    refresh_daily_state_features() now use COALESCE(trim("city"), '') to handle
    NULLs. If a new state fails with a NOT NULL violation on city, check for
    NULL/empty city values and apply the same COALESCE pattern.
  - Large state tables imported without an id column require a 3-step migration
    (add column, populate via sequence, add primary key) to avoid timeouts.
    Do not attempt all three in a single migration on 1M+ row tables.
  - The rolldown-vite build fix was discovered during IN deployment. See STEP 2a
    in the deployment guide and supabase/frontend-templates/ for reference.
  - Edge functions were NOT deployed on IN even though the deploy tool said
    "nothing changed": supabase/functions-deploy-state.json was copied from KY.
    Always run list_edge_functions after setup; if fewer than 10, touch each
    index.ts and redeploy (guide lesson 15 / STEP 4).
  - CENSUS_API_KEY was missing on IN, so Demographics was blank. Secrets are
    per Supabase project and must be added for each new state.
  - wikipedia-summary now resolves "City, <Full State Name>" then "<County>
    County, <State>" then free search, so Overview fills in for small towns.
  - Demographics tab redesigned to the wi.homeofday.com style (metric cards
    with Neighborhood/City/County bars). Shared frontend; see guide STEP 4e.
  - area-demographics reads CENSUS_API_KEY, falling back to US_CENSUS_API_KEY.
  - Homes Available / state selector showed one state + "Coming soon" because
    .env lacked VITE_MASTER_SUPABASE_URL/ANON_KEY (silent fallback to the state
    DB). Master = https://rnnympqmqnczburucqxn.supabase.co. Add both lines to
    every new state's .env and register the state in the MASTER
    state_listing_urls (guide lesson 17).
  - Area Information (Overview/Demographics/Nearby) was hidden for text-search
    results matched via Google addresses. Frontend now shows it for native-DB
    AND Google matches; city is parsed from the address text when missing,
    county falls back to the Census county name (guide lesson 18).
  - Preview/publish opened on Texas: Bolt builds without SI=XX. Add
    VITE_STATE_INITIAL=XX to every state's .env (IN: VITE_STATE_INITIAL=IN);
    the frontend uses it when no subdomain/?SI= is present (guide lesson 19).

WHAT'S NEW IN 10-10-26 (changes from 10-8-26):
  1. refresh_daily_state_features() REWRITTEN to process counties one at a
     time using DISTINCT ON instead of window functions. The 10-8-26 version
     used row_number() and count() OVER PARTITION which exhausted temp disk
     space on 2M+ row state tables (MN required 6 manual county-group batches).
     The new version processes one county at a time, never materializing the
     full table in a window query.
  2. New function refresh_daily_state_features_batched(p_date, p_state,
     p_county_group_size) processes counties in configurable groups for
     large states. Use this instead of the single-call version when a state
     has more than 500K rows.
  3. setup_state_step5_daily_features() updated to report PARTIAL status
     if some locations are still missing, with the exact retry command.
  4. Daily cron job updated to use the county-at-a-time approach.

LESSONS FROM WI DEPLOYMENT (2.39M rows, 72 counties, 823 locations):
  - The entire turnkey script applies cleanly as a single MCP migration.
  - All five indexes completed with no disk space issues (unlike NY's
    latlon failure — this is not universal; check after each index).
  - The county-at-a-time refresh_daily_state_features() completed all
    820 features in a SINGLE call with no timeout. The batched fallback
    was not needed even for a 2.39M-row table.
  - Spatial backfill is the most time-consuming step (~48 calls at 50K
    batch size for 2.39M rows). It is OPTIONAL — defer it if it requires
    too many calls. Run steps 3-5 (cache, register, ZIP, daily features)
    first. The app works fully without the spatial column.
  - Run independent operations in parallel: backfill batches and index
    creation are independent; the five index types are independent of
    each other.

WHAT'S NEW IN 10-8-26 (carried forward):
  1. zip_to_state table + resolve_state_from_zip function added
  2. setup_state() split into 5 individual step functions to avoid timeouts
  3. setup_state_step2_index() added so large-state indexes can be built
     independently and retried without rerunning other indexes
  4. search_homes updated: address searches use number + street only,
     never searching street text in city

PREREQUISITE:
  Import your state CSV into Supabase as a public table named with the
  two-letter state code (e.g. FL, GA, VA). Required columns:
    id, source_county, city, number, street, postcode, latitude, longitude

USAGE (molecular setup):
  Step 1 — Run this shared infrastructure script once in the Supabase SQL Editor.
  Step 2 — Import the state CSV as its two-letter public table and run:
           SELECT * FROM setup_state_step1_verify('FL');
  Step 3 — Build each text/index operation separately, checking the result
           before starting the next one:
           SELECT * FROM setup_state_spatial_column('FL');
           SELECT * FROM setup_state_spatial_backfill('FL', 10000);
           Repeat the backfill call until processed_rows = 0.
           SELECT * FROM setup_state_spatial_index('FL');

           Then create the regular state indexes separately:
           SELECT * FROM setup_state_step2_index('FL', 'composite');
           SELECT * FROM setup_state_step2_index('FL', 'street');
           SELECT * FROM setup_state_step2_index('FL', 'city');
           SELECT * FROM setup_state_step2_index('FL', 'county');
           SELECT * FROM setup_state_step2_index('FL', 'latlon');
  Step 4 — Refresh and register independently:
           SELECT * FROM setup_state_step3_cache('FL');
           SELECT * FROM setup_state_step4_register('FL');
  Step 5 — Populate zip_to_state, then run daily features separately:
           INSERT INTO zip_to_state (zip_code, state)
           SELECT DISTINCT "postcode"::text, 'FL' FROM "FL"
           WHERE "postcode" IS NOT NULL AND trim("postcode") <> ''
           ON CONFLICT (zip_code) DO NOTHING;
           SELECT * FROM setup_state_step5_daily_features('FL');

  FOR LARGE STATES (500K+ rows):
  Step 5 may still time out. If so, run the batched version directly:
           SELECT * FROM refresh_daily_state_features_batched(CURRENT_DATE, 'FL', 8);
  Repeat until it returns 0. Each call processes 8 counties at a time.
  For very large states (2M+ rows), use group_size 5 or fewer.

  Replace FL with your state code. If any operation fails or times out,
  stop there and resume from that exact operation.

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
      Shared master database for state_listing_urls, the state selector, and
      the all-state Homes Available total.

  Build with:  npm run build
  Or use a state subdomain:  https://ky.homeofday.com/
  The subdomain is authoritative; query/build state settings are only used on
  the main site when no state subdomain is present.

This script is idempotent — safe to run multiple times.
It does NOT drop or delete any existing data.
=====================================================================================

 EXTERNAL API SECRETS (configured outside SQL)
   - GOOGLE_MAPS_API_KEY: streetview-image, resolve-state, homes-daily-update,
     homes-generic-crawler edge functions.
   - CENSUS_API_KEY: area-demographics edge function (Census now REQUIRES a key).
   - ZILLAPI_KEY (optional): property-sales edge function.
   CORRECTED 11-10-26: every state is its own Supabase project, so secrets must be
   added per state project (Bolt > database icon > Secrets). Verify with
   list_edge_function_secrets. Never place secret values in migrations, CSVs,
   frontend code, or this turnkey file. The frontend calls edge functions instead.
   After running this SQL, complete STEP 4 of Setup_state-deployment-12-1-26.txt
   (deploy all 10 edge functions + Area Information smoke test).
=====================================================================================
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
-- 14. search_homes(p_term, p_state, p_limit, p_lat, p_lon)  (UPDATED 10-8-26)
--     Searches by ZIP, city, county, street name, address number+street,
--     or lat/lon proximity. Uses trigram indexes.
--
--     ADDRESS SEARCH FIX (10-8-26):
--       When the search term is a numbered address (e.g. "88 Straight"),
--       the function matches AddNo_Full + StNam_Full only. It does NOT
--       fall through to Post_City or County text matching, because that
--       would return wrong results for street names that happen to match
--       a city name. If the exact address search returns nothing, no
--       proximity fallback is attempted for numbered addresses.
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

  -- 2. Numbered address: match AddNo_Full + StNam_Full ONLY, no fallback to city/county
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
    -- For numbered addresses, do NOT fall through to city/county/street text search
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

  -- 6. Street name (trigram) search — only for non-numbered terms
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
--     REWRITTEN 10-10-26: processes one county at a time using
--     DISTINCT ON instead of window functions. The 10-8-26 version
--     used row_number() + count() OVER PARTITION which exhausted
--     temp disk space on 2M+ row state tables.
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
        EXECUTE format(
          'INSERT INTO public.daily_state_features (
            feature_date, state, county_name, city, home_id, content,
            image_url, image_url2, image_url3, listing_url, latitude, longitude
          )
          SELECT $1, %L, t.county_name, t.city_key, t.oid_text, t.content,
                 NULL, NULL, NULL, NULL, t.lat, t.lon
          FROM (
            SELECT DISTINCT ON (
              trim("source_county"),
              CASE WHEN lower(trim(COALESCE("city", ''''))) IN ('''', ''not stated'', ''unknown'', ''n/a'')
                THEN trim("source_county") ELSE trim("city") END
            )
              trim("source_county") AS county_name,
              CASE WHEN lower(trim(COALESCE("city", ''''))) IN ('''', ''not stated'', ''unknown'', ''n/a'')
                THEN trim("source_county") ELSE trim("city") END AS city_key,
              "id"::text AS oid_text,
              concat(COALESCE("number"::text, ''''), '' '', COALESCE("street", ''''),
                '', '', COALESCE("city", ''''), '', '', %L,
                '' '', COALESCE("postcode"::text, '''')) AS content,
              "latitude"::double precision AS lat,
              "longitude"::double precision AS lon
            FROM public.%I
            WHERE trim("source_county") = $2
              AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
            ORDER BY trim("source_county"),
              CASE WHEN lower(trim(COALESCE("city", ''''))) IN ('''', ''not stated'', ''unknown'', ''n/a'')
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
            created_at = now()',
          v_state, v_state, v_state
        ) USING p_date, v_county;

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

-- Also fix the batched version with the same approach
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
      EXECUTE format(
        'INSERT INTO public.daily_state_features (
          feature_date, state, county_name, city, home_id, content,
          image_url, image_url2, image_url3, listing_url, latitude, longitude
        )
        SELECT $1, %L, t.county_name, t.city_key, t.oid_text, t.content,
               NULL, NULL, NULL, NULL, t.lat, t.lon
        FROM (
          SELECT DISTINCT ON (
            trim("source_county"),
            CASE WHEN lower(trim(COALESCE("city", ''''))) IN ('''', ''not stated'', ''unknown'', ''n/a'')
              THEN trim("source_county") ELSE trim("city") END
          )
            trim("source_county") AS county_name,
            CASE WHEN lower(trim(COALESCE("city", ''''))) IN ('''', ''not stated'', ''unknown'', ''n/a'')
              THEN trim("source_county") ELSE trim("city") END AS city_key,
            "id"::text AS oid_text,
            concat(COALESCE("number"::text, ''''), '' '', COALESCE("street", ''''),
              '', '', COALESCE("city", ''''), '', '', %L,
              '' '', COALESCE("postcode"::text, '''')) AS content,
            "latitude"::double precision AS lat,
            "longitude"::double precision AS lon
          FROM public.%I
          WHERE trim("source_county") = $2
            AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
          ORDER BY trim("source_county"),
            CASE WHEN lower(trim(COALESCE("city", ''''))) IN ('''', ''not stated'', ''unknown'', ''n/a'')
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
          created_at = now()',
        v_state, v_state, v_state
      ) USING p_date, v_county;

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
-- 19. setup_state_step1_verify(p_state)  (NEW 10-8-26)
--     Verifies the state table exists and has required columns.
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
      ('1_verify_columns', 'FAILED', 'Table "' || v_state || '" is missing required column "id". Ensure the CSV has: id, source_county, hash, number, street, city, district, region, postcode, latitude, longitude.');
    RETURN;
  END IF;

  RETURN QUERY VALUES
    ('1_verify_columns', 'OK', 'Required columns present.');
END;
$func$;

GRANT EXECUTE ON FUNCTION setup_state_step1_verify(text) TO anon, authenticated;

-- ============================================================
-- 20. setup_state_step2_indexes(p_state)  (NEW 10-8-26)
--      Creates composite, trigram, and lat/lon indexes.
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
-- 22. setup_state_step4_register(p_state, p_state_full, p_listings, p_url)  (NEW 10-8-26)
--      Registers the state in state_listing_urls.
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
-- 23. setup_state_step5_daily_features(p_state)  (UPDATED 10-10-26)
--      Generates today's daily features for the state.
--      Uses the county-at-a-time approach to avoid disk exhaustion.
--      For very large states (2M+), call refresh_daily_state_features_batched
--      directly with a smaller group size.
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
  -- Process all counties using the county-at-a-time approach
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
      ('5_daily_features', 'PARTIAL', v_remaining::text || ' locations still missing. Run: SELECT * FROM refresh_daily_state_features_batched(CURRENT_DATE, ''' || v_state || ''', 5);'),
      ('5_summary', 'PARTIAL', 'State ' || v_state || ' partially ready. ' || v_remaining::text || ' locations need retry.');
  ELSE
    RETURN QUERY VALUES
      ('5_daily_features', 'OK', 'Daily features generated for ' || to_char(CURRENT_DATE, 'YYYY-MM-DD') || '.'),
      ('5_summary', 'DONE', 'State ' || v_state || ' is ready. Build with: SI=' || v_state || ' npm run build');
  END IF;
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

-- 10-10-26: cron now calls the county-at-a-time version which avoids
-- the window-function temp disk exhaustion that affected large states.
SELECT cron.schedule(
  'daily-state-features',
  '0 6 * * *',
  $job$ SELECT public.refresh_daily_state_features(CURRENT_DATE, NULL) $job$
);

-- ============================================================
-- 25. Reload schema cache
-- ============================================================
NOTIFY pgrst, 'reload schema';
-- ============================================================
-- 20a. setup_state_step2_index(p_state, p_index_kind)  (10-8-26)
--       Creates exactly one state-table index per call.
--       Use this molecular version for large state tables.
--       Allowed kinds: composite, street, city, county, latlon.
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
-- 20b. setup_state_spatial_column(p_state)  (10-8-26)
--      Adds the PostGIS geography point column without backfilling it.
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
-- 20c. setup_state_spatial_backfill(p_state, p_batch_size)  (10-8-26)
--      Fills one bounded geometry batch per call. Repeat until zero.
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
     SET geom = ST_SetSRID(ST_MakePoint(target."longitude", target."latitude"), 4326)::geography
     WHERE target.ctid IN (
       SELECT source.ctid FROM %I AS source
       WHERE source.geom IS NULL
         AND source."latitude" IS NOT NULL
         AND source."longitude" IS NOT NULL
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
-- 20d. setup_state_spatial_index(p_state)  (10-8-26)
--      Builds one GiST index after geometry backfill is complete.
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
-- 20e. find_closest_address(p_state, p_lat, p_lon, p_radius_meters)  (10-8-26)
--      Uses PostGIS KNN ordering and returns exact miles.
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
    SELECT "id"::text,
      concat_ws(', ', concat_ws(' ', "number"::text, "street"), "city", concat_ws(' ', %L, "postcode"::text)),
      "latitude"::double precision, "longitude"::double precision,
      ST_Distance(geom, $1)::double precision / 1609.344
    FROM public.%I
    WHERE geom IS NOT NULL
      AND ($2 IS NULL OR ST_DWithin(geom, $1, $2))
    ORDER BY geom <-> $1
    LIMIT 1
  $sql$, v_state, v_state) USING v_point, p_radius_meters;
END;
$func$;
GRANT EXECUTE ON FUNCTION find_closest_address(text, double precision, double precision, double precision) TO anon, authenticated;

-- ============================================================
-- NEXT STATE MOLECULAR SETUP (10-10-26)
-- Run each statement separately and resume from the failed statement.
-- ============================================================
-- SELECT * FROM setup_state_step1_verify('FL');
-- SELECT * FROM setup_state_spatial_column('FL');
-- SELECT * FROM setup_state_spatial_backfill('FL', 10000);
-- Repeat the backfill call until processed_rows = 0.
-- SELECT * FROM setup_state_spatial_index('FL');
-- SELECT * FROM setup_state_step2_index('FL', 'composite');
-- SELECT * FROM setup_state_step2_index('FL', 'street');
-- SELECT * FROM setup_state_step2_index('FL', 'city');
-- SELECT * FROM setup_state_step2_index('FL', 'county');
-- SELECT * FROM setup_state_step2_index('FL', 'latlon');
-- SELECT * FROM setup_state_step3_cache('FL');
-- SELECT * FROM setup_state_step4_register('FL', NULL, 'KNOWN_ROW_COUNT', NULL);
-- INSERT INTO zip_to_state (zip_code, state)
-- SELECT DISTINCT "postcode"::text, 'FL' FROM "FL"
-- WHERE "postcode" IS NOT NULL AND trim("postcode") <> ''
-- ON CONFLICT (zip_code) DO NOTHING;
-- SELECT * FROM setup_state_step5_daily_features('FL');
--
-- FOR LARGE STATES (500K+ rows) where step 5 times out:
-- SELECT * FROM refresh_daily_state_features_batched(CURRENT_DATE, 'FL', 8);
-- Repeat until it returns 0. Use group_size 5 for 2M+ row states.
NOTIFY pgrst, 'reload schema';
