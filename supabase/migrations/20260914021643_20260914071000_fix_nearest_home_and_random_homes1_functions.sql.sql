/*
# Fix nearest-home and random homes1-by-city functions

## Summary
Rewrites get_nearest_home and get_random_home1_for_city to use 
RETURN QUERY with direct SELECTs instead of RECORD variables, which 
caused "could not identify column" errors.

## Security
- Both functions are SECURITY DEFINER, read-only.
- EXECUTE granted to anon + authenticated.
*/

CREATE OR REPLACE FUNCTION get_nearest_home(
  p_lat double precision,
  p_lon double precision
)
RETURNS TABLE (
  id text,
  date date,
  content text,
  county text,
  state text,
  county_name text,
  image_url text,
  image_url2 text,
  image_url3 text,
  listing_url text,
  created_at timestamptz,
  source text
)
LANGUAGE plpgsql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
DECLARE
  v_dist2_h2 double precision;
  v_dist2_h3 double precision;
BEGIN
  IF p_lat IS NULL OR p_lon IS NULL THEN RETURN; END IF;

  -- Get min distance from homes2
  SELECT POWER(h2."Latitude" - p_lat, 2) + POWER(h2."Longitude" - p_lon, 2)
  INTO v_dist2_h2
  FROM homes2 h2
  WHERE h2."streetviewurl1" IS NOT NULL
  ORDER BY 1 ASC
  LIMIT 1;

  -- Get min distance from homes3
  SELECT POWER(h3."Latitude" - p_lat, 2) + POWER(h3."Longitude" - p_lon, 2)
  INTO v_dist2_h3
  FROM homes3 h3
  WHERE h3."streetviewurl1" IS NOT NULL
  ORDER BY 1 ASC
  LIMIT 1;

  -- Return whichever is closer
  IF v_dist2_h3 IS NOT NULL AND (v_dist2_h2 IS NULL OR v_dist2_h3 < v_dist2_h2) THEN
    RETURN QUERY
    SELECT
      h3.id::text,
      NULL::date,
      'Property at ' || COALESCE(h3."Full_Address", 'Unknown address') ||
        CASE WHEN h3."Lot_Size" IS NOT NULL AND h3."Lot_Size" != ''
        THEN ' on a ' || h3."Lot_Size" || ' sq ft lot' ELSE '' END ||
        CASE WHEN h3."Appraised_Total_Value" IS NOT NULL AND h3."Appraised_Total_Value" != ''
        THEN '. Appraised at $' || h3."Appraised_Total_Value" ELSE '' END ||
        '. Property type: ' || COALESCE(h3."Property_Type", 'Unknown') ||
        '. Located in ' || COALESCE(h3.city, 'Unknown') || ', ' || COALESCE(h3."State", 'Unknown') ||
        ' (' || COALESCE(h3.county, 'Unknown') || ' County).',
      COALESCE(h3.city, 'Unknown'),
      COALESCE(h3."State", 'Unknown'),
      COALESCE(h3.county, 'Unknown'),
      h3."streetviewurl1",
      h3."streetviewurl2",
      h3."streetviewurl3",
      NULL::text,
      h3."DateUpdate",
      'homes3'::text
    FROM homes3 h3
    WHERE h3."streetviewurl1" IS NOT NULL
      AND POWER(h3."Latitude" - p_lat, 2) + POWER(h3."Longitude" - p_lon, 2) = v_dist2_h3
    LIMIT 1;
  ELSIF v_dist2_h2 IS NOT NULL THEN
    RETURN QUERY
    SELECT
      h2.id::text,
      NULL::date,
      COALESCE(h2."Property_Type", 'Residential') || ' property at ' ||
        COALESCE(h2."Full_Address", 'Unknown address') ||
        CASE WHEN h2."Lot_Size" IS NOT NULL AND h2."Lot_Size" != ''
        THEN ' on a ' || h2."Lot_Size" || ' sq ft lot' ELSE '' END ||
        '. Appraised at $' || TO_CHAR(COALESCE(h2."Appraised_Total_Value", 0), 'FM999,999,999') ||
        '. Property class: ' || COALESCE(h2."Land_Use", 'Unknown') ||
        '. Located in ' || COALESCE(h2.city, 'Unknown') || ', ' || COALESCE(h2.state, 'Unknown') ||
        ' (' || COALESCE(h2.county, 'Unknown') || ').',
      COALESCE(h2.city, 'Unknown'),
      COALESCE(h2.state, 'Unknown'),
      COALESCE(h2.county, 'Unknown'),
      h2."streetviewurl1",
      h2."streetviewurl2",
      h2."streetviewurl3",
      NULL::text,
      h2."DateUpdate",
      'homes2'::text
    FROM homes2 h2
    WHERE h2."streetviewurl1" IS NOT NULL
      AND POWER(h2."Latitude" - p_lat, 2) + POWER(h2."Longitude" - p_lon, 2) = v_dist2_h2
    LIMIT 1;
  END IF;
END;
$$;

GRANT EXECUTE ON FUNCTION get_nearest_home(double precision, double precision) TO anon, authenticated;

-- =========================================================
-- get_random_home1_for_city: random home from homes1 for a city (any date)
-- =========================================================
CREATE OR REPLACE FUNCTION get_random_home1_for_city(
  p_state text DEFAULT NULL,
  p_county_name text DEFAULT NULL,
  p_city text DEFAULT NULL
)
RETURNS TABLE (
  id text,
  date date,
  content text,
  county text,
  state text,
  county_name text,
  image_url text,
  image_url2 text,
  image_url3 text,
  listing_url text,
  created_at timestamptz,
  source text
)
LANGUAGE plpgsql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
DECLARE
  v_count bigint;
  v_offset bigint;
BEGIN
  SELECT count(*)
  INTO v_count
  FROM homes h
  INNER JOIN discovered_cities dc ON dc.name = h.county AND dc.active = true
  WHERE (p_state IS NULL OR dc.state = p_state)
    AND (p_county_name IS NULL OR dc.county = p_county_name)
    AND (p_city IS NULL OR h.county ILIKE p_city);

  IF v_count = 0 THEN RETURN; END IF;

  v_offset := floor(random() * v_count);

  RETURN QUERY
  SELECT
    h.id::text,
    h.date,
    h.content,
    h.county,
    COALESCE(dc.state, '') AS state,
    COALESCE(dc.county, '') AS county_name,
    h.image_url,
    h.image_url2,
    h.image_url3,
    h.listing_url,
    h.created_at,
    'homes1'::text AS source
  FROM homes h
  INNER JOIN discovered_cities dc ON dc.name = h.county AND dc.active = true
  WHERE (p_state IS NULL OR dc.state = p_state)
    AND (p_county_name IS NULL OR dc.county = p_county_name)
    AND (p_city IS NULL OR h.county ILIKE p_city)
  ORDER BY h.date DESC
  OFFSET v_offset
  LIMIT 1;
END;
$$;

GRANT EXECUTE ON FUNCTION get_random_home1_for_city(text, text, text) TO anon, authenticated;

NOTIFY pgrst, 'reload schema';
