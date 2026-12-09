/*
# Create locations cache and all RPC functions for Arkansas

## Problem
The frontend calls several RPC functions (get_all_locations, get_ranked_locations,
get_random_home, search_homes, count_homes_for_location, get_total_homes_count)
that did not exist in the database. The AR table has 1.7M address records with
75 counties and 607 cities, but none of this data was exposed through functions
the frontend could call. Additionally, state_listing_urls had trailing spaces
in the state column (e.g., 'AR ' instead of 'AR').

## Changes

### 1. locations_cache table
- New table to cache distinct state/county/city combinations with listing counts
- Populated from the AR table's distinct County/Post_City combinations
- Columns: state, county_name, city, listing_count

### 2. RPC Functions
- get_all_locations(): returns all distinct state/county/city rows
- get_ranked_locations(): returns locations ordered by listing_count desc
- get_random_home(p_date, p_state, p_county_name, p_city): returns a random
  home entry from the AR table matching the location filters
- search_homes(p_term, p_limit): searches AR table for matching addresses
- count_homes_for_location(p_state, p_county_name, p_city): counts homes
  matching the location filters
- get_total_homes_count(): returns total count of records in AR table

### 3. Data fix
- Trim trailing spaces from state_listing_urls.state column

### 4. Security
- RLS enabled on locations_cache with public read (anon + authenticated)
- All functions are SECURITY DEFINER so they can read the AR table
  (which has RLS enabled) regardless of caller role
*/

-- ============================================================
-- 1. Fix trailing spaces in state_listing_urls
-- ============================================================
UPDATE state_listing_urls
SET state = trim(state),
    state_full = trim(state_full),
    url = trim(url)
WHERE state != trim(state)
   OR state_full != trim(state_full)
   OR url != trim(url);

-- ============================================================
-- 2. Create locations_cache table
-- ============================================================
CREATE TABLE IF NOT EXISTS locations_cache (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  state text NOT NULL,
  county_name text NOT NULL,
  city text NOT NULL,
  listing_count integer NOT NULL DEFAULT 0,
  created_at timestamptz DEFAULT now()
);

-- Unique constraint to prevent duplicates
CREATE UNIQUE INDEX IF NOT EXISTS idx_locations_cache_unique
  ON locations_cache (state, county_name, city);

-- Indexes for fast lookups
CREATE INDEX IF NOT EXISTS idx_locations_cache_state
  ON locations_cache (state);
CREATE INDEX IF NOT EXISTS idx_locations_cache_state_county
  ON locations_cache (state, county_name);

ALTER TABLE locations_cache ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "anon_read_locations_cache" ON locations_cache;
CREATE POLICY "anon_read_locations_cache" ON locations_cache
  FOR SELECT TO anon, authenticated USING (true);

-- ============================================================
-- 3. Populate locations_cache from AR table
-- ============================================================
INSERT INTO locations_cache (state, county_name, city, listing_count)
SELECT
  "State" AS state,
  "County" AS county_name,
  "Post_City" AS city,
  COUNT(*) AS listing_count
FROM "AR"
WHERE "State" IS NOT NULL
  AND "County" IS NOT NULL
  AND "Post_City" IS NOT NULL
GROUP BY "State", "County", "Post_City"
ON CONFLICT (state, county_name, city)
  DO UPDATE SET listing_count = EXCLUDED.listing_count;

-- ============================================================
-- 4. Create get_all_locations() function
-- ============================================================
CREATE OR REPLACE FUNCTION get_all_locations()
RETURNS TABLE (
  state text,
  county_name text,
  city text
)
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    lc.state,
    lc.county_name,
    lc.city
  FROM locations_cache lc
  ORDER BY lc.state, lc.county_name, lc.city;
$$;

-- ============================================================
-- 5. Create get_ranked_locations() function
-- ============================================================
CREATE OR REPLACE FUNCTION get_ranked_locations()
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
  SELECT
    lc.state,
    lc.county_name,
    lc.city,
    lc.listing_count
  FROM locations_cache lc
  ORDER BY lc.listing_count DESC, lc.state, lc.county_name, lc.city;
$$;

-- ============================================================
-- 6. Create get_total_homes_count() function
-- ============================================================
CREATE OR REPLACE FUNCTION get_total_homes_count()
RETURNS bigint
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT COUNT(*) FROM "AR";
$$;

-- ============================================================
-- 7. Create count_homes_for_location() function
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
  SELECT 'homes1' AS source, COUNT(*) AS total_count
  FROM "AR"
  WHERE (p_state IS NULL OR "State" = p_state)
    AND (p_county_name IS NULL OR "County" = p_county_name)
    AND (p_city IS NULL OR "Post_City" = p_city);
$$;

-- ============================================================
-- 8. Create get_random_home() function
-- Returns a random home entry from the AR table matching filters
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
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    "OID_"::text AS id,
    COALESCE(p_date, to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD')) AS date,
    (
      COALESCE("AddNo_Full", '') || ' ' ||
      COALESCE("StNam_Full", '') || ', ' ||
      COALESCE("Post_City", '') || ', ' ||
      COALESCE("State", '') || ' ' ||
      COALESCE("Zip_Code"::text, '')
    ) AS content,
    COALESCE("Post_City", '') AS county,
    COALESCE("State", '') AS state,
    COALESCE("County", '') AS county_name,
    "streetview1" AS image_url,
    "streetview2" AS image_url2,
    "streetview3" AS image_url3,
    NULL::text AS listing_url,
    to_char(now(), 'YYYY-MM-DD"T"HH24:MI:SS') AS created_at,
    'homes1' AS source,
    "Latitude" AS latitude,
    "Longitude" AS longitude
  FROM "AR"
  WHERE (p_state IS NULL OR "State" = p_state)
    AND (p_county_name IS NULL OR "County" = p_county_name)
    AND (p_city IS NULL OR "Post_City" = p_city)
  ORDER BY random()
  LIMIT 1;
$$;

-- ============================================================
-- 9. Create search_homes() function
-- Searches across AR table for matching addresses, cities, counties
-- ============================================================
CREATE OR REPLACE FUNCTION search_homes(
  p_term text,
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
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    "OID_"::text AS id,
    to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD') AS date,
    (
      COALESCE("AddNo_Full", '') || ' ' ||
      COALESCE("StNam_Full", '') || ', ' ||
      COALESCE("Post_City", '') || ', ' ||
      COALESCE("State", '') || ' ' ||
      COALESCE("Zip_Code"::text, '')
    ) AS content,
    COALESCE("Post_City", '') AS county,
    COALESCE("State", '') AS state,
    COALESCE("County", '') AS county_name,
    "streetview1" AS image_url,
    "streetview2" AS image_url2,
    "streetview3" AS image_url3,
    NULL::text AS listing_url,
    to_char(now(), 'YYYY-MM-DD"T"HH24:MI:SS') AS created_at,
    'homes1' AS source
  FROM "AR"
  WHERE
    "StNam_Full" ILIKE '%' || p_term || '%'
    OR "Post_City" ILIKE '%' || p_term || '%'
    OR "County" ILIKE '%' || p_term || '%'
    OR "State" ILIKE '%' || p_term || '%'
    OR (
      COALESCE("AddNo_Full", '') || ' ' ||
      COALESCE("StNam_Full", '')
    ) ILIKE '%' || p_term || '%'
  ORDER BY
    CASE
      WHEN "Post_City" ILIKE p_term THEN 0
      WHEN "County" ILIKE p_term THEN 1
      WHEN "Post_City" ILIKE p_term || '%' THEN 2
      WHEN "County" ILIKE p_term || '%' THEN 3
      ELSE 4
    END
  LIMIT p_limit;
$$;
