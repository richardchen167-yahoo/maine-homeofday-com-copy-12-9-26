/*
# Optimize OH table: indexes + locations cache + fast RPC functions

## Problem
The OH table has 1.35M rows and zero indexes. ORDER BY random() LIMIT 1
causes full table scans and timeouts. The previous state-agnostic codebase
solved this with:
1. A composite index on (State, County, Post_City, OID_) for fast location filtering
2. A locations_cache table storing pre-computed county/city/listing_count
3. OID_ range-based random selection (index seek instead of full scan)

## Fix
1. Create composite index on OH (State, County, Post_City, OID_)
2. Create locations_cache table from OH aggregated data
3. Rewrite get_random_home to use OID_ range selection
4. Rewrite search_homes to use locations_cache first, then limited OH scan
5. Rewrite get_ranked_locations to read from locations_cache
*/

-- 1. Composite index for fast location-based queries
CREATE INDEX IF NOT EXISTS idx_oh_state_county_city_oid
  ON "OH" ("State", "County", "Post_City", "OID_");

-- 2. Locations cache table
CREATE TABLE IF NOT EXISTS locations_cache (
  state text,
  county_name text,
  city text,
  listing_count bigint,
  PRIMARY KEY (state, county_name, city)
);

-- Populate locations_cache from OH
INSERT INTO locations_cache (state, county_name, city, listing_count)
SELECT
  trim("State") AS state,
  trim("County") AS county_name,
  trim("Post_City") AS city,
  count(*)::bigint AS listing_count
FROM "OH"
GROUP BY trim("State"), trim("County"), trim("Post_City")
ON CONFLICT (state, county_name, city) DO UPDATE SET
  listing_count = EXCLUDED.listing_count;

-- Enable RLS on locations_cache
ALTER TABLE locations_cache ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Enable read access for all users" ON locations_cache
  FOR SELECT TO public USING (true);

-- 3. Rewrite get_random_home with OID_ range optimization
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
  v_county text;
  v_city text;
  v_min_oid bigint;
  v_max_oid bigint;
  v_target_oid bigint;
BEGIN
  IF p_county_name IS NULL OR p_city IS NULL THEN
    SELECT lc.county_name, lc.city
    INTO v_county, v_city
    FROM locations_cache lc
    WHERE (p_state IS NULL OR lc.state = p_state)
    ORDER BY lc.listing_count * random() DESC
    LIMIT 1;
  ELSE
    v_county := p_county_name;
    v_city := p_city;
  END IF;

  SELECT MIN(a."OID_"), MAX(a."OID_")
  INTO v_min_oid, v_max_oid
  FROM "OH" a
  WHERE (p_state IS NULL OR trim(a."State") = p_state)
    AND trim(a."County") = v_county
    AND trim(a."Post_City") = v_city;

  IF v_min_oid IS NULL OR v_max_oid IS NULL THEN
    RETURN;
  END IF;

  v_target_oid := v_min_oid + floor(random() * (v_max_oid - v_min_oid + 1))::bigint;

  RETURN QUERY
  SELECT
    a."OID_"::text AS id,
    COALESCE(p_date, to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD')) AS date,
    (
      COALESCE(a."AddNo_Full"::text, '') || ' ' ||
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
    'homes1'::text AS source,
    a."Latitude" AS latitude,
    a."Longitude" AS longitude
  FROM "OH" a
  WHERE (p_state IS NULL OR trim(a."State") = p_state)
    AND trim(a."County") = v_county
    AND trim(a."Post_City") = v_city
    AND a."OID_" >= v_target_oid
  ORDER BY a."OID_"
  LIMIT 1;
END;
$$;

-- 4. Rewrite search_homes to use locations_cache first
CREATE OR REPLACE FUNCTION search_homes(
  p_term text,
  p_state text DEFAULT NULL,
  p_limit int DEFAULT 12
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
BEGIN
  RETURN QUERY
  WITH location_matches AS (
    SELECT
      lc.state, lc.county_name, lc.city,
      CASE
        WHEN lower(lc.city) = lower(p_term) THEN 0
        WHEN lower(lc.county_name) = lower(p_term) THEN 1
        WHEN lower(lc.city) LIKE lower(p_term) || '%' THEN 2
        WHEN lower(lc.county_name) LIKE lower(p_term) || '%' THEN 3
        ELSE 4
      END AS rank
    FROM locations_cache lc
    WHERE (p_state IS NULL OR lc.state = p_state)
      AND (lc.city ILIKE '%' || p_term || '%'
       OR lc.county_name ILIKE '%' || p_term || '%'
       OR lc.state ILIKE '%' || p_term || '%')
    ORDER BY rank
    LIMIT p_limit
  ),
  street_matches AS (
    SELECT
      a."OID_"::text AS id,
      to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD') AS date,
      (
        COALESCE(a."AddNo_Full"::text, '') || ' ' ||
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
      'homes1'::text AS source,
      5 AS rank
    FROM "OH" a
    WHERE (p_state IS NULL OR trim(a."State") = p_state)
      AND a."StNam_Full" ILIKE '%' || p_term || '%'
    LIMIT p_limit
  )
  SELECT
    sm.id, sm.date, sm.content, sm.county, sm.state, sm.county_name,
    sm.image_url, sm.image_url2, sm.image_url3, sm.listing_url,
    sm.created_at, sm.source
  FROM street_matches sm
  UNION ALL
  SELECT
    a."OID_"::text AS id,
    to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD') AS date,
    (
      COALESCE(a."AddNo_Full"::text, '') || ' ' ||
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
  FROM location_matches lm
  CROSS JOIN LATERAL (
    SELECT *
    FROM "OH" x
    WHERE trim(x."State") = lm.state
      AND trim(x."County") = lm.county_name
      AND trim(x."Post_City") = lm.city
    ORDER BY x."OID_"
    OFFSET floor(random() * (
      SELECT COALESCE(SUM(listing_count), 1)
      FROM locations_cache
      WHERE state = lm.state AND county_name = lm.county_name AND city = lm.city
    ))::bigint
    LIMIT 1
  ) a
  ORDER BY (
    CASE
      WHEN lower(a."Post_City") = lower(p_term) THEN 0
      WHEN lower(a."County") = lower(p_term) THEN 1
      WHEN lower(a."Post_City") LIKE lower(p_term) || '%' THEN 2
      WHEN lower(a."County") LIKE lower(p_term) || '%' THEN 3
      ELSE 4
    END
  )
  LIMIT p_limit;
END;
$$;

-- 5. Rewrite get_ranked_locations to read from locations_cache
CREATE OR REPLACE FUNCTION get_ranked_locations(p_state text DEFAULT NULL)
RETURNS TABLE (
  state text,
  county_name text,
  city text,
  listing_count bigint
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    lc.state,
    lc.county_name,
    lc.city,
    lc.listing_count
  FROM locations_cache lc
  WHERE p_state IS NULL OR lc.state = p_state
  ORDER BY lc.listing_count DESC;
$$;

-- 6. Rewrite get_all_locations to read from locations_cache
CREATE OR REPLACE FUNCTION get_all_locations(p_state text DEFAULT NULL)
RETURNS TABLE (
  state text,
  county_name text,
  city text
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    lc.state,
    lc.county_name,
    lc.city
  FROM locations_cache lc
  WHERE p_state IS NULL OR lc.state = p_state
  ORDER BY lc.county_name, lc.city;
$$;

-- 7. Rewrite count_homes_for_location to read from locations_cache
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
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    'homes1'::text AS source,
    COALESCE(SUM(lc.listing_count), 0)::bigint AS total_count
  FROM locations_cache lc
  WHERE (p_state IS NULL OR lc.state = p_state)
    AND (p_county_name IS NULL OR lc.county_name = p_county_name)
    AND (p_city IS NULL OR lc.city = p_city);
$$;
