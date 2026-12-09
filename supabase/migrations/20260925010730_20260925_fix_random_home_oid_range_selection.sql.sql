/*
# Fix get_random_home performance with random OID_ selection

## Problem
The previous OFFSET-based random selection still took 3+ seconds for large
cities (e.g., Little Rock with 117K rows) because PostgreSQL must scan and
skip potentially tens of thousands of index entries.

## Fix
Instead of OFFSET, get the min and max OID_ for the matching location, pick
a random value in that range, and select the first row with OID_ >= that value.
This uses the composite index efficiently — a single index seek instead of
scanning and skipping rows.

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
  v_min_oid bigint;
  v_max_oid bigint;
  v_target_oid bigint;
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

  -- Get the OID_ range for this specific location using the composite index
  SELECT MIN(a."OID_"), MAX(a."OID_")
  INTO v_min_oid, v_max_oid
  FROM "AR" a
  WHERE (p_state IS NULL OR a."State" = p_state)
    AND a."County" = v_county
    AND a."Post_City" = v_city;

  IF v_min_oid IS NULL OR v_max_oid IS NULL THEN
    RETURN;
  END IF;

  -- Pick a random OID_ within the range
  v_target_oid := v_min_oid + floor(random() * (v_max_oid - v_min_oid + 1))::bigint;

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
    AND a."OID_" >= v_target_oid
  ORDER BY a."OID_"
  LIMIT 1;
END;
$$;
