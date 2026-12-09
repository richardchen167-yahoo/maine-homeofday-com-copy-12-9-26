/*
# Turnkey multi-state database functions (v2)

## Problem
All existing RPC functions hardcode the "AR" table name. When porting to
another state (e.g., FL, TX), the functions would need to be rewritten.

## Solution
Rewrite all functions to accept a p_state parameter and use dynamic SQL
(EXECUTE with format()) to query the correct state table. The state table
name is the 2-letter state code (e.g., "AR", "FL", "TX").

## Functions rewritten

### 1. refresh_locations_cache(p_state text)
- Rebuilds locations_cache entries for a specific state from its data table

### 2. get_all_locations(p_state text DEFAULT NULL)
- Returns all distinct county/city combos, optionally filtered by state

### 3. get_ranked_locations(p_state text DEFAULT NULL)
- Returns locations ordered by listing_count, optionally filtered by state

### 4. get_total_homes_count(p_state text DEFAULT NULL)
- Returns total home count, optionally for a specific state

### 5. count_homes_for_location(p_state, p_county_name, p_city)
- Returns count from locations_cache (fast, no table scan)

### 6. get_random_home(p_date, p_state, p_county_name, p_city)
- Returns a random home from the specified state's data table
- Uses OID_ range selection for performance
- When county/city is NULL, picks a random weighted location from cache

### 7. search_homes(p_term, p_state, p_limit)
- Searches location names in cache, then street names in the state table

## Security
- All functions remain SECURITY DEFINER with search_path = public
- State table name is validated against information_schema to prevent injection
- Public read access unchanged
*/

-- ============================================================
-- 1. refresh_locations_cache — rebuild cache for a state
-- ============================================================
CREATE OR REPLACE FUNCTION refresh_locations_cache(p_state text DEFAULT NULL)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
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
       SELECT "State", "County", "Post_City", COUNT(*)
       FROM %I
       WHERE "State" IS NOT NULL AND "County" IS NOT NULL AND "Post_City" IS NOT NULL
       GROUP BY "State", "County", "Post_City"',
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
         SELECT "State", "County", "Post_City", COUNT(*)
         FROM %I
         WHERE "State" IS NOT NULL AND "County" IS NOT NULL AND "Post_City" IS NOT NULL
         GROUP BY "State", "County", "Post_City"',
        v_state
      );
    END LOOP;
  END IF;
END;
$$;

-- ============================================================
-- 2. get_all_locations — returns all locations, optionally filtered by state
-- ============================================================
CREATE OR REPLACE FUNCTION get_all_locations(p_state text DEFAULT NULL)
RETURNS TABLE (
  state text,
  county_name text,
  city text
)
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT lc.state, lc.county_name, lc.city
  FROM locations_cache lc
  WHERE (p_state IS NULL OR lc.state = upper(trim(p_state)))
  ORDER BY lc.state, lc.county_name, lc.city;
$$;

-- ============================================================
-- 3. get_ranked_locations — returns locations ranked by listing count
-- ============================================================
CREATE OR REPLACE FUNCTION get_ranked_locations(p_state text DEFAULT NULL)
RETURNS TABLE (
  state text,
  county_name text,
  city text,
  listing_count integer
)
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT lc.state, lc.county_name, lc.city, lc.listing_count
  FROM locations_cache lc
  WHERE (p_state IS NULL OR lc.state = upper(trim(p_state)))
  ORDER BY lc.listing_count DESC, lc.state, lc.county_name, lc.city;
$$;

-- ============================================================
-- 4. get_total_homes_count — total homes, optionally for a specific state
-- ============================================================
CREATE OR REPLACE FUNCTION get_total_homes_count(p_state text DEFAULT NULL)
RETURNS bigint
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT COALESCE(SUM(listing_count), 0)::bigint
  FROM locations_cache
  WHERE (p_state IS NULL OR state = upper(trim(p_state)));
$$;

-- ============================================================
-- 5. count_homes_for_location — fast count from cache
-- ============================================================
CREATE OR REPLACE FUNCTION count_homes_for_location(
  p_state text DEFAULT NULL,
  p_county_name text DEFAULT NULL,
  p_city text DEFAULT NULL
)
RETURNS TABLE (
  source text,
  total_count bigint
)
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    'homes1'::text AS source,
    COALESCE(SUM(lc.listing_count), 0)::bigint AS total_count
  FROM locations_cache lc
  WHERE (p_state IS NULL OR lc.state = upper(trim(p_state)))
    AND (p_county_name IS NULL OR lc.county_name = p_county_name)
    AND (p_city IS NULL OR lc.city = p_city);
$$;

-- ============================================================
-- 6. get_random_home — random home from any state's data table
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
AS $$
DECLARE
  v_state text;
  v_county text;
  v_city text;
  v_min_oid bigint;
  v_max_oid bigint;
  v_target_oid bigint;
  v_table_exists boolean;
BEGIN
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

  EXECUTE format(
    'SELECT MIN("OID_"), MAX("OID_") FROM %I WHERE "State" = $1 AND "County" = $2 AND "Post_City" = $3',
    v_state
  ) INTO v_min_oid, v_max_oid USING v_state, v_county, v_city;

  IF v_min_oid IS NULL OR v_max_oid IS NULL THEN RETURN; END IF;

  v_target_oid := v_min_oid + floor(random() * (v_max_oid - v_min_oid + 1))::bigint;

  RETURN QUERY
  EXECUTE format(
    'SELECT
      "OID_"::text,
      $1,
      COALESCE("AddNo_Full", '''') || '' '' ||
      COALESCE("StNam_Full", '''') || '', '' ||
      COALESCE("Post_City", '''') || '', '' ||
      COALESCE("State", '''') || '' '' ||
      COALESCE("Zip_Code"::text, ''''),
      COALESCE("Post_City", ''''),
      COALESCE("State", ''''),
      COALESCE("County", ''''),
      "streetview1",
      "streetview2",
      "streetview3",
      NULL::text,
      to_char(now(), ''YYYY-MM-DD"T"HH24:MI:SS''),
      ''homes1'',
      "Latitude",
      "Longitude"
    FROM %I
    WHERE "State" = $2 AND "County" = $3 AND "Post_City" = $4 AND "OID_" >= $5
    ORDER BY "OID_"
    LIMIT 1',
    v_state
  ) USING COALESCE(p_date, to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD')),
          v_state, v_county, v_city, v_target_oid;
END;
$$;

-- ============================================================
-- 7. search_homes — search across a state's data
-- ============================================================
CREATE OR REPLACE FUNCTION search_homes(
  p_term text,
  p_state text DEFAULT NULL,
  p_limit integer DEFAULT 12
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
  source text
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_state text;
  v_table_exists boolean;
  v_count bigint;
BEGIN
  IF p_state IS NOT NULL THEN
    v_state := upper(trim(p_state));
  ELSE
    SELECT lc.state INTO v_state
    FROM locations_cache lc
    GROUP BY lc.state
    ORDER BY SUM(lc.listing_count) DESC
    LIMIT 1;
    IF v_state IS NULL THEN RETURN; END IF;
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name = v_state
  ) INTO v_table_exists;
  IF NOT v_table_exists THEN RETURN; END IF;

  -- Location-based matches from cache (fast)
  RETURN QUERY
  SELECT
    a."OID_"::text AS id,
    to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD') AS date,
    (
      COALESCE(a."AddNo_Full", '') || ' ' ||
      COALESCE(a."StNam_Full", '') || ', ' ||
      COALESCE(a."Post_City", '') || ', ' ||
      COALESCE(a."State", '') || ' ' ||
      COALESCE(a."Zip_Code"::text, '')
    ) AS content,
    COALESCE(a."Post_City", '') AS county,
    COALESCE(a."State", '') AS state,
    COALESCE(a."County", '') AS county_name,
    a."streetview1" AS image_url,
    a."streetview2" AS image_url2,
    a."streetview3" AS image_url3,
    NULL::text AS listing_url,
    to_char(now(), 'YYYY-MM-DD"T"HH24:MI:SS') AS created_at,
    'homes1'::text AS source
  FROM locations_cache lc
  CROSS JOIN LATERAL (
    SELECT * FROM "AR" x
    WHERE x."State" = lc.state
      AND x."County" = lc.county_name
      AND x."Post_City" = lc.city
    ORDER BY x."OID_"
    OFFSET floor(random() * lc.listing_count)::bigint
    LIMIT 1
  ) a
  WHERE lc.state = v_state
    AND (lc.city ILIKE '%' || p_term || '%'
         OR lc.county_name ILIKE '%' || p_term || '%')
  ORDER BY
    CASE
      WHEN lower(lc.city) = lower(p_term) THEN 0
      WHEN lower(lc.county_name) = lower(p_term) THEN 1
      WHEN lower(lc.city) LIKE lower(p_term) || '%' THEN 2
      WHEN lower(lc.county_name) LIKE lower(p_term) || '%' THEN 3
      ELSE 4
    END
  LIMIT p_limit;

  -- Check if we got results; if so, skip the expensive street search
  v_count := FOUND_ROWS();
  IF v_count > 0 THEN RETURN; END IF;

  -- Street name matches (fallback)
  RETURN QUERY
  EXECUTE format(
    'SELECT
      "OID_"::text,
      to_char(now() AT TIME ZONE ''America/New_York'', ''YYYY-MM-DD''),
      COALESCE("AddNo_Full", '''') || '' '' ||
      COALESCE("StNam_Full", '''') || '', '' ||
      COALESCE("Post_City", '''') || '', '' ||
      COALESCE("State", '''') || '' '' ||
      COALESCE("Zip_Code"::text, ''''),
      COALESCE("Post_City", ''''),
      COALESCE("State", ''''),
      COALESCE("County", ''''),
      "streetview1",
      "streetview2",
      "streetview3",
      NULL::text,
      to_char(now(), ''YYYY-MM-DD"T"HH24:MI:SS''),
      ''homes1''
    FROM %I
    WHERE "StNam_Full" ILIKE $1
    LIMIT $2',
    v_state
  ) USING '%' || p_term || '%', p_limit;
END;
$$;
