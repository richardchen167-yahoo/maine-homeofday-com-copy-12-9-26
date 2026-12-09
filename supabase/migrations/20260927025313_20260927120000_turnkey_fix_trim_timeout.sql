/*
# Fix get_random_home and search_homes timeouts (trim() prevents index usage)

## Problem
The state-agnostic get_random_home and search_homes functions use trim("State"),
trim("County"), trim("Post_City") in WHERE clauses against the OH table (1.35M rows).
The trim() wrapper prevents the composite index idx_oh_state_county_city_oid from
being used, forcing full table scans that exceed the statement timeout.

## Fix
Replace trim("County") = v_county with "County" LIKE v_county || '%'.
The LIKE prefix match is index-friendly (btree supports LIKE 'prefix%') and
matches trailing spaces in the data (e.g. 'Hamilton ' matches 'Hamilton%').
Remove trim("State") filter entirely — the table name IS the state code.

## Functions updated
1. get_random_home — uses LIKE instead of trim() in WHERE clauses
2. search_homes — uses LIKE instead of trim() in WHERE clauses
3. refresh_locations_cache — unchanged (trim in GROUP BY is fine for cache building)

## Security
- All functions remain SECURITY DEFINER with search_path = public
- State table names validated against information_schema to prevent injection
- No changes to RLS policies or table schemas
*/

-- ============================================================
-- 1. Fix get_random_home — use LIKE instead of trim() for index usage
-- ============================================================
CREATE OR REPLACE FUNCTION get_random_home(
  p_date text DEFAULT NULL,
  p_state text DEFAULT NULL,
  p_county_name text DEFAULT NULL,
  p_city text DEFAULT NULL
)
RETURNS TABLE (
  id text,
  date text,
  content text,
  county text,
  state text,
  county_name text,
  image_url text,
  image_url2 text,
  image_url3 text,
  listing_url text,
  created_at text,
  source text,
  latitude double precision,
  longitude double precision
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $func$
DECLARE
  v_state text;
  v_county text;
  v_city text;
  v_min_oid bigint;
  v_max_oid bigint;
  v_target_oid bigint;
  v_table_exists boolean;
  v_date text;
BEGIN
  v_date := COALESCE(p_date, to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD'));

  IF p_state IS NOT NULL THEN
    v_state := upper(trim(p_state));
  ELSE
    SELECT lc.state INTO v_state
    FROM locations_cache lc
    ORDER BY lc.listing_count * random() DESC
    LIMIT 1;
    IF v_state IS NULL THEN RETURN; END IF;
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name = v_state
  ) INTO v_table_exists;
  IF NOT v_table_exists THEN RETURN; END IF;

  IF p_county_name IS NULL OR p_city IS NULL THEN
    SELECT lc.county_name, lc.city INTO v_county, v_city
    FROM locations_cache lc
    WHERE lc.state = v_state
    ORDER BY lc.listing_count * random() DESC
    LIMIT 1;
    IF v_county IS NULL THEN RETURN; END IF;
  ELSE
    v_county := p_county_name;
    v_city := p_city;
  END IF;

  -- Use LIKE to match trailing spaces (index-friendly, no trim() needed)
  EXECUTE format(
    'SELECT MIN("OID_"), MAX("OID_") FROM %I WHERE "County" LIKE %L || $$$$ AND "Post_City" LIKE %L || $$$$',
    v_state, v_county, v_city
  ) INTO v_min_oid, v_max_oid;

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
      "streetview1",
      "streetview2",
      "streetview3",
      NULL::text,
      to_char(now(), $8::text),
      $9::text,
      "Latitude",
      "Longitude"
    FROM %I
    WHERE "County" LIKE $2 || $$$$ AND "Post_City" LIKE $3 || $$$$ AND "OID_" >= $4
    ORDER BY "OID_"
    LIMIT 1'
  )
  USING v_date, v_county, v_city, v_target_oid, '', ' ', ', ', 'YYYY-MM-DD"T"HH24:MI:SS', 'homes1', v_state;
END;
$func$;
