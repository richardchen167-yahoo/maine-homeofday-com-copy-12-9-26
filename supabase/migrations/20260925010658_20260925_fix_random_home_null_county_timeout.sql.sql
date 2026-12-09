/*
# Fix get_random_home timeout for null county/city

## Problem
When get_random_home is called with p_county_name=NULL and p_city=NULL
(which happens at startup before rankedLocations load), it matches all 1.7M
Arkansas rows and uses ORDER BY OID_ OFFSET <random up to 1.7M> LIMIT 1.
PostgreSQL must scan and skip potentially 1.7M rows, causing a statement timeout.

## Fix
When county or city is NULL, first pick a random location from locations_cache
weighted by listing_count, then use that specific county/city to query the AR
table. This ensures the AR table query always uses specific location filters
and the composite index, returning in milliseconds.

## Security
- SECURITY DEFINER with fixed search_path = public (unchanged)
- Public read access (unchanged)
*/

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
  v_count bigint;
  v_offset bigint;
BEGIN
  -- If county or city is not specified, pick a random weighted location
  -- from locations_cache so the AR table query always uses specific filters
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

  -- Get the count for this specific location
  SELECT COALESCE(SUM(lc.listing_count), 0)::bigint
  INTO v_count
  FROM locations_cache lc
  WHERE lc.state = COALESCE(p_state, lc.state)
    AND lc.county_name = v_county
    AND lc.city = v_city;

  IF v_count = 0 THEN
    RETURN;
  END IF;

  v_offset := floor(random() * v_count)::bigint;

  RETURN QUERY
  SELECT
    a."OID_"::text AS id,
    COALESCE(p_date, to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD')) AS date,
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
    'homes1'::text AS source,
    a."Latitude" AS latitude,
    a."Longitude" AS longitude
  FROM "AR" a
  WHERE (p_state IS NULL OR a."State" = p_state)
    AND a."County" = v_county
    AND a."Post_City" = v_city
  ORDER BY a."OID_"
  OFFSET v_offset
  LIMIT 1;
END;
$$;
