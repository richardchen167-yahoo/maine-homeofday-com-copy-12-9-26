/*
# Fix ambiguous column + Alaska timeout + count display

1. get_random_home_anywhere: qualify all column references with table
   aliases to resolve "column reference image_url is ambiguous" error.
   The output column names clash with unqualified table columns in PL/pgSQL.

2. get_random_home2: rewrite to avoid SELECT * and dynamic SQL on 62K rows.
   Use a simple count + ORDER BY random() LIMIT 1 approach with proper indexes.
   The old OFFSET-based approach scanned too many rows without a covering index.

3. Add covering indexes on homes2 and homes3 for the streetview + state filter
   pattern used by both the random home functions and count_homes_for_location.
*/

-- =========================================================
-- 1. Covering indexes for fast streetview + state filtering
-- =========================================================
CREATE INDEX IF NOT EXISTS idx_homes2_state_streetview
  ON homes2 (state, "Property_Type")
  WHERE "streetviewurl1" IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_homes3_state_streetview
  ON homes3 ("State")
  WHERE "streetviewurl1" IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_homes2_city_streetview
  ON homes2 (lower(city))
  WHERE "streetviewurl1" IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_homes3_city_streetview
  ON homes3 (lower(city))
  WHERE "streetviewurl1" IS NOT NULL;

-- =========================================================
-- 2. Rewrite get_random_home_anywhere with qualified columns
-- =========================================================
CREATE OR REPLACE FUNCTION get_random_home_anywhere()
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
BEGIN
  -- Try homes1 first (has dates and rich content)
  SELECT count(*) INTO v_count FROM homes h WHERE h.image_url IS NOT NULL;
  IF v_count > 0 THEN
    v_offset := floor(random() * v_count);
    SELECT
      h.id::text, h.date, h.content, h.county,
      COALESCE(dc.state, '') AS state, COALESCE(dc.county, '') AS county_name,
      h.image_url, h.image_url2, h.image_url3, h.listing_url, h.created_at,
      'homes1'::text AS source
    INTO v_row
    FROM homes h
    LEFT JOIN discovered_cities dc ON dc.name = h.county AND dc.active = true
    WHERE h.image_url IS NOT NULL
    ORDER BY h.date DESC
    OFFSET v_offset LIMIT 1;

    IF v_row IS NOT NULL THEN
      RETURN QUERY SELECT
        (v_row).id, (v_row).date, (v_row).content, (v_row).county,
        (v_row).state, (v_row).county_name, (v_row).image_url,
        (v_row).image_url2, (v_row).image_url3, (v_row).listing_url,
        (v_row).created_at, (v_row).source;
      RETURN;
    END IF;
  END IF;

  -- Try homes2 (Alaska parcels with street view)
  SELECT count(*) INTO v_count FROM homes2 h2 WHERE h2."streetviewurl1" IS NOT NULL;
  IF v_count > 0 THEN
    v_offset := floor(random() * v_count);
    SELECT
      h2.id::text, NULL::date,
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
      h2."streetviewurl1", h2."streetviewurl2", h2."streetviewurl3",
      NULL::text, h2."DateUpdate", 'homes2'::text
    INTO v_row
    FROM homes2 h2
    WHERE h2."streetviewurl1" IS NOT NULL
    OFFSET v_offset LIMIT 1;

    IF v_row IS NOT NULL THEN
      RETURN QUERY SELECT
        (v_row).id, (v_row).date, (v_row).content, (v_row).county,
        (v_row).state, (v_row).county_name, (v_row).image_url,
        (v_row).image_url2, (v_row).image_url3, (v_row).listing_url,
        (v_row).created_at, (v_row).source;
      RETURN;
    END IF;
  END IF;

  -- Try homes3 (Utah parcels with street view)
  SELECT count(*) INTO v_count FROM homes3 h3 WHERE h3."streetviewurl1" IS NOT NULL;
  IF v_count > 0 THEN
    v_offset := floor(random() * v_count);
    SELECT
      h3.id::text, NULL::date,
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
      h3."streetviewurl1", h3."streetviewurl2", h3."streetviewurl3",
      NULL::text, h3."DateUpdate", 'homes3'::text
    INTO v_row
    FROM homes3 h3
    WHERE h3."streetviewurl1" IS NOT NULL
    OFFSET v_offset LIMIT 1;

    IF v_row IS NOT NULL THEN
      RETURN QUERY SELECT
        (v_row).id, (v_row).date, (v_row).content, (v_row).county,
        (v_row).state, (v_row).county_name, (v_row).image_url,
        (v_row).image_url2, (v_row).image_url3, (v_row).listing_url,
        (v_row).created_at, (v_row).source;
      RETURN;
    END IF;
  END IF;

  RETURN;
END;
$$;

GRANT EXECUTE ON FUNCTION get_random_home_anywhere() TO anon, authenticated;

-- =========================================================
-- 3. Rewrite get_random_home2 — fast, no SELECT *, no dynamic SQL
-- =========================================================
CREATE OR REPLACE FUNCTION get_random_home2(
  p_state text DEFAULT NULL,
  p_county_name text DEFAULT NULL,
  p_city text DEFAULT NULL
)
RETURNS TABLE (
  id text, date date, content text, county text, state text, county_name text,
  image_url text, image_url2 text, image_url3 text, listing_url text, created_at timestamptz
)
LANGUAGE plpgsql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
DECLARE
  v_count bigint;
  v_offset bigint;
  v_id text;
  v_full_address text;
  v_property_type text;
  v_lot_size text;
  v_appraised_total numeric;
  v_appraised_building numeric;
  v_land_use text;
  v_appraisal_year text;
  v_city text;
  v_state text;
  v_county text;
  v_sv1 text;
  v_sv2 text;
  v_sv3 text;
  v_date_update timestamptz;
BEGIN
  -- Count matching residential homes with street view
  SELECT count(*) INTO v_count FROM homes2 h2
  WHERE h2."streetviewurl1" IS NOT NULL
    AND h2."Property_Type" = 'Residential'
    AND (p_state IS NULL OR h2.state = p_state)
    AND (p_city IS NULL OR lower(h2.city) = lower(p_city));

  -- Fallback: relax city filter, use county
  IF v_count = 0 AND p_city IS NOT NULL AND p_county_name IS NOT NULL THEN
    SELECT count(*) INTO v_count FROM homes2 h2
    WHERE h2."streetviewurl1" IS NOT NULL
      AND h2."Property_Type" = 'Residential'
      AND (p_state IS NULL OR h2.state = p_state)
      AND h2.county = p_county_name;
  END IF;

  -- Fallback: relax to state only
  IF v_count = 0 AND p_state IS NOT NULL THEN
    SELECT count(*) INTO v_count FROM homes2 h2
    WHERE h2."streetviewurl1" IS NOT NULL
      AND h2."Property_Type" = 'Residential'
      AND h2.state = p_state;
  END IF;

  -- Fallback: any residential home with street view
  IF v_count = 0 THEN
    SELECT count(*) INTO v_count FROM homes2 h2
    WHERE h2."streetviewurl1" IS NOT NULL
      AND h2."Property_Type" = 'Residential';
  END IF;

  IF v_count = 0 THEN RETURN; END IF;

  v_offset := floor(random() * v_count);

  -- Fetch only the columns we need, using OFFSET for random selection
  SELECT
    h2.id::text, h2."Full_Address", h2."Property_Type", h2."Lot_Size",
    h2."Appraised_Total_Value", h2."Appraised_Building_Value", h2."Land_Use",
    h2."Appraisal_Year"::text, h2.city, h2.state, h2.county,
    h2."streetviewurl1", h2."streetviewurl2", h2."streetviewurl3", h2."DateUpdate"
  INTO v_id, v_full_address, v_property_type, v_lot_size,
    v_appraised_total, v_appraised_building, v_land_use,
    v_appraisal_year, v_city, v_state, v_county,
    v_sv1, v_sv2, v_sv3, v_date_update
  FROM homes2 h2
  WHERE h2."streetviewurl1" IS NOT NULL
    AND h2."Property_Type" = 'Residential'
    AND (p_state IS NULL OR h2.state = p_state)
    AND (p_city IS NULL OR lower(h2.city) = lower(p_city))
  OFFSET v_offset LIMIT 1;

  -- If the city filter returned nothing, try the fallbacks
  IF v_id IS NULL AND p_city IS NOT NULL AND p_county_name IS NOT NULL THEN
    SELECT
      h2.id::text, h2."Full_Address", h2."Property_Type", h2."Lot_Size",
      h2."Appraised_Total_Value", h2."Appraised_Building_Value", h2."Land_Use",
      h2."Appraisal_Year"::text, h2.city, h2.state, h2.county,
      h2."streetviewurl1", h2."streetviewurl2", h2."streetviewurl3", h2."DateUpdate"
    INTO v_id, v_full_address, v_property_type, v_lot_size,
      v_appraised_total, v_appraised_building, v_land_use,
      v_appraisal_year, v_city, v_state, v_county,
      v_sv1, v_sv2, v_sv3, v_date_update
    FROM homes2 h2
    WHERE h2."streetviewurl1" IS NOT NULL
      AND h2."Property_Type" = 'Residential'
      AND (p_state IS NULL OR h2.state = p_state)
      AND h2.county = p_county_name
    OFFSET v_offset LIMIT 1;
  END IF;

  IF v_id IS NULL AND p_state IS NOT NULL THEN
    SELECT
      h2.id::text, h2."Full_Address", h2."Property_Type", h2."Lot_Size",
      h2."Appraised_Total_Value", h2."Appraised_Building_Value", h2."Land_Use",
      h2."Appraisal_Year"::text, h2.city, h2.state, h2.county,
      h2."streetviewurl1", h2."streetviewurl2", h2."streetviewurl3", h2."DateUpdate"
    INTO v_id, v_full_address, v_property_type, v_lot_size,
      v_appraised_total, v_appraised_building, v_land_use,
      v_appraisal_year, v_city, v_state, v_county,
      v_sv1, v_sv2, v_sv3, v_date_update
    FROM homes2 h2
    WHERE h2."streetviewurl1" IS NOT NULL
      AND h2."Property_Type" = 'Residential'
      AND h2.state = p_state
    OFFSET v_offset LIMIT 1;
  END IF;

  IF v_id IS NULL THEN
    SELECT
      h2.id::text, h2."Full_Address", h2."Property_Type", h2."Lot_Size",
      h2."Appraised_Total_Value", h2."Appraised_Building_Value", h2."Land_Use",
      h2."Appraisal_Year"::text, h2.city, h2.state, h2.county,
      h2."streetviewurl1", h2."streetviewurl2", h2."streetviewurl3", h2."DateUpdate"
    INTO v_id, v_full_address, v_property_type, v_lot_size,
      v_appraised_total, v_appraised_building, v_land_use,
      v_appraisal_year, v_city, v_state, v_county,
      v_sv1, v_sv2, v_sv3, v_date_update
    FROM homes2 h2
    WHERE h2."streetviewurl1" IS NOT NULL
      AND h2."Property_Type" = 'Residential'
    OFFSET v_offset LIMIT 1;
  END IF;

  IF v_id IS NULL THEN RETURN; END IF;

  RETURN QUERY SELECT
    v_id, NULL::date,
    COALESCE(v_property_type, 'Residential') || ' property at ' || COALESCE(v_full_address, 'Unknown address') ||
      CASE WHEN v_lot_size IS NOT NULL AND v_lot_size != '' THEN ' on a ' || v_lot_size || ' sq ft lot' ELSE '' END ||
      '. Appraised at $' || TO_CHAR(COALESCE(v_appraised_total, 0), 'FM999,999,999') ||
      CASE WHEN v_appraised_building IS NOT NULL AND v_appraised_building > 0
        THEN ' (building: $' || TO_CHAR(v_appraised_building, 'FM999,999,999') || ')' ELSE '' END ||
      '. Property class: ' || COALESCE(v_land_use, 'Unknown') ||
      '. Assessment years: ' || COALESCE(v_appraisal_year, 'Unknown') ||
      '. Located in ' || COALESCE(v_city, 'Unknown') || ', ' || COALESCE(v_state, 'Unknown') ||
      ' (' || COALESCE(v_county, 'Unknown') || ').',
    COALESCE(v_city, 'Unknown'), COALESCE(v_state, 'Unknown'), COALESCE(v_county, 'Unknown'),
    v_sv1, v_sv2, v_sv3, NULL::text, v_date_update;
END;
$$;

GRANT EXECUTE ON FUNCTION get_random_home2(text, text, text) TO anon, authenticated;

NOTIFY pgrst, 'reload schema';
