/*
# Add nearest-home and random homes1-by-city functions

## Summary
1. `get_nearest_home(lat, lon)` — finds the geographically nearest home 
   from homes2 or homes3 to the user's coordinates. Used when the user's 
   state has no home data (e.g., Florida) so we show the closest property 
   instead of a random one from Alaska.
2. `get_random_home1_for_city(state, county_name, city)` — fetches a 
   random home from the homes table for a given city regardless of date. 
   Used when no home exists for the selected date but homes exist in that 
   city on other dates.

## Security
- Both functions are SECURITY DEFINER, read-only.
- EXECUTE granted to anon + authenticated.
- No tables or rows modified.
*/

-- =========================================================
-- get_nearest_home: find nearest home to user's coordinates
-- =========================================================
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
  v_row RECORD;
BEGIN
  IF p_lat IS NULL OR p_lon IS NULL THEN RETURN; END IF;

  -- Find nearest from homes2 (has Latitude/Longitude)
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
    'homes2'::text,
    POWER(h2."Latitude" - p_lat, 2) + POWER(h2."Longitude" - p_lon, 2) AS dist2
  INTO v_row
  FROM homes2 h2
  WHERE h2."streetviewurl1" IS NOT NULL
  ORDER BY dist2 ASC
  LIMIT 1;

  -- Check if homes3 has a closer match
  IF v_row IS NOT NULL THEN
    DECLARE
      v_row3 RECORD;
      v_dist3 double precision;
    BEGIN
      SELECT POWER(h3."Latitude" - p_lat, 2) + POWER(h3."Longitude" - p_lon, 2)
      INTO v_dist3
      FROM homes3 h3
      WHERE h3."streetviewurl1" IS NOT NULL
      ORDER BY v_dist3 ASC
      LIMIT 1;

      IF v_dist3 IS NOT NULL AND v_dist3 < v_row.dist2 THEN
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
        INTO v_row
        FROM homes3 h3
        WHERE h3."streetviewurl1" IS NOT NULL
          AND POWER(h3."Latitude" - p_lat, 2) + POWER(h3."Longitude" - p_lon, 2) = v_dist3
        LIMIT 1;
      END IF;
    END;
  ELSE
    -- v_row is null, try homes3 only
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
    INTO v_row
    FROM homes3 h3
    WHERE h3."streetviewurl1" IS NOT NULL
    ORDER BY POWER(h3."Latitude" - p_lat, 2) + POWER(h3."Longitude" - p_lon, 2) ASC
    LIMIT 1;
  END IF;

  IF v_row IS NULL THEN RETURN; END IF;

  RETURN QUERY SELECT
    (v_row).id, (v_row).date, (v_row).content, (v_row).county,
    (v_row).state, (v_row).county_name, (v_row).image_url,
    (v_row).image_url2, (v_row).image_url3, (v_row).listing_url,
    (v_row).created_at, (v_row).source;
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
  v_row RECORD;
  v_filter text;
BEGIN
  v_filter := ' WHERE 1=1';
  IF p_state IS NOT NULL THEN
    v_filter := v_filter || format(' AND dc.state = %L', p_state);
  END IF;
  IF p_county_name IS NOT NULL THEN
    v_filter := v_filter || format(' AND dc.county = %L', p_county_name);
  END IF;
  IF p_city IS NOT NULL THEN
    v_filter := v_filter || format(' AND h.county ILIKE %L', p_city);
  END IF;

  EXECUTE 'SELECT count(*) FROM homes h INNER JOIN discovered_cities dc ON dc.name = h.county AND dc.active = true' || v_filter
    INTO v_count;

  IF v_count = 0 THEN RETURN; END IF;

  v_offset := floor(random() * v_count);

  EXECUTE format(
    'SELECT h.id::text, h.date, h.content, h.county, ' ||
    'COALESCE(dc.state, %L) AS state, COALESCE(dc.county, %L) AS county_name, ' ||
    'h.image_url, h.image_url2, h.image_url3, h.listing_url, h.created_at, ' ||
    '%L AS source ' ||
    'FROM homes h INNER JOIN discovered_cities dc ON dc.name = h.county AND dc.active = true' ||
    v_filter || ' ORDER BY h.date DESC OFFSET %s LIMIT 1',
    '', '', 'homes1', v_offset
  ) INTO v_row;

  IF v_row IS NULL THEN RETURN; END IF;

  RETURN QUERY SELECT
    (v_row).id, (v_row).date, (v_row).content, (v_row).county,
    (v_row).state, (v_row).county_name, (v_row).image_url,
    (v_row).image_url2, (v_row).image_url3, (v_row).listing_url,
    (v_row).created_at, (v_row).source;
END;
$$;

GRANT EXECUTE ON FUNCTION get_random_home1_for_city(text, text, text) TO anon, authenticated;

NOTIFY pgrst, 'reload schema';
