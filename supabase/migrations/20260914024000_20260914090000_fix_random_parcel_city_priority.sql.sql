/*
# Prioritize exact city matches for random parcel homes

## Summary
Updates the random-home functions used by the Alaska and Utah parcel sources so a selected city is matched independently from the county label.

## Problem fixed
Some parcel records use county labels such as `Anchorage Municipality`, while the location selector presents `Anchorage`. Requiring both values to match caused the function to miss Anchorage homes and return a different city during fallback.

## Modified functions
1. `get_random_home2`
   - When a city is supplied, match the city and state first.
   - Only use the county fallback when no city match exists.
2. `get_random_home3`
   - Applies the same city-first behavior for Utah parcel data.

## Security
- Functions remain SECURITY DEFINER and read-only.
- Existing EXECUTE grants for anon and authenticated remain in place.
- No tables, columns, or source rows are modified.
*/

CREATE OR REPLACE FUNCTION get_random_home2(
  p_state text DEFAULT NULL,
  p_county_name text DEFAULT NULL,
  p_city text DEFAULT NULL
)
RETURNS TABLE (
  id text, date date, content text, county text, state text, county_name text,
  image_url text, image_url2 text, image_url3 text, listing_url text, created_at timestamptz
)
LANGUAGE plpgsql SECURITY DEFINER STABLE SET search_path = public
AS $$
DECLARE
  v_count bigint;
  v_offset bigint;
  v_row RECORD;
  v_filter text := ' WHERE "streetviewurl1" IS NOT NULL';
BEGIN
  IF p_state IS NOT NULL THEN v_filter := v_filter || format(' AND state = %L', p_state); END IF;
  IF p_city IS NOT NULL THEN v_filter := v_filter || format(' AND lower(city) = lower(%L)', p_city); END IF;
  EXECUTE 'SELECT count(*) FROM homes2' || v_filter INTO v_count;

  IF v_count = 0 AND p_city IS NULL AND p_county_name IS NOT NULL THEN
    v_filter := ' WHERE "streetviewurl1" IS NOT NULL' || format(' AND state = %L AND county = %L', p_state, p_county_name);
    EXECUTE 'SELECT count(*) FROM homes2' || v_filter INTO v_count;
  END IF;

  IF v_count = 0 AND p_state IS NOT NULL THEN
    v_filter := format(' WHERE "streetviewurl1" IS NOT NULL AND state = %L', p_state);
    EXECUTE 'SELECT count(*) FROM homes2' || v_filter INTO v_count;
  END IF;

  IF v_count = 0 THEN RETURN; END IF;
  v_offset := floor(random() * v_count);
  EXECUTE 'SELECT * FROM homes2' || v_filter || format(' OFFSET %s LIMIT 1', v_offset) INTO v_row;
  IF v_row IS NULL THEN RETURN; END IF;

  RETURN QUERY SELECT
    v_row.id::text, NULL::date,
    COALESCE(v_row."Property_Type", 'Residential') || ' property at ' || COALESCE(v_row."Full_Address", 'Unknown address') ||
      CASE WHEN v_row."Lot_Size" IS NOT NULL AND v_row."Lot_Size" != '' THEN ' on a ' || v_row."Lot_Size" || ' sq ft lot' ELSE '' END ||
      '. Appraised at $' || TO_CHAR(COALESCE(v_row."Appraised_Total_Value", 0), 'FM999,999,999') ||
      CASE WHEN v_row."Appraised_Building_Value" IS NOT NULL AND v_row."Appraised_Building_Value" > 0 THEN ' (building: $' || TO_CHAR(v_row."Appraised_Building_Value", 'FM999,999,999') || ')' ELSE '' END ||
      '. Property class: ' || COALESCE(v_row."Land_Use", 'Unknown') || '. Assessment year: ' || COALESCE(v_row."Appraisal_Year"::text, 'Unknown') ||
      '. Located in ' || COALESCE(v_row.city, 'Unknown') || ', ' || COALESCE(v_row.state, 'Unknown') || ' (' || COALESCE(v_row.county, 'Unknown') || ').',
    COALESCE(v_row.city, 'Unknown'), COALESCE(v_row.state, 'Unknown'), COALESCE(v_row.county, 'Unknown'),
    v_row."streetviewurl1", v_row."streetviewurl2", v_row."streetviewurl3", NULL::text, v_row."DateUpdate";
END;
$$;

CREATE OR REPLACE FUNCTION get_random_home3(
  p_state text DEFAULT NULL,
  p_county_name text DEFAULT NULL,
  p_city text DEFAULT NULL
)
RETURNS TABLE (
  id text, date date, content text, county text, state text, county_name text,
  image_url text, image_url2 text, image_url3 text, listing_url text, created_at timestamptz
)
LANGUAGE plpgsql SECURITY DEFINER STABLE SET search_path = public
AS $$
DECLARE
  v_count bigint;
  v_offset bigint;
  v_row RECORD;
  v_filter text := ' WHERE "streetviewurl1" IS NOT NULL';
BEGIN
  IF p_state IS NOT NULL THEN v_filter := v_filter || format(' AND "State" = %L', p_state); END IF;
  IF p_city IS NOT NULL THEN v_filter := v_filter || format(' AND lower(city) = lower(%L)', p_city); END IF;
  EXECUTE 'SELECT count(*) FROM homes3' || v_filter INTO v_count;

  IF v_count = 0 AND p_city IS NULL AND p_county_name IS NOT NULL THEN
    v_filter := ' WHERE "streetviewurl1" IS NOT NULL' || format(' AND "State" = %L AND county = %L', p_state, p_county_name);
    EXECUTE 'SELECT count(*) FROM homes3' || v_filter INTO v_count;
  END IF;

  IF v_count = 0 AND p_state IS NOT NULL THEN
    v_filter := format(' WHERE "streetviewurl1" IS NOT NULL AND "State" = %L', p_state);
    EXECUTE 'SELECT count(*) FROM homes3' || v_filter INTO v_count;
  END IF;

  IF v_count = 0 THEN RETURN; END IF;
  v_offset := floor(random() * v_count);
  EXECUTE 'SELECT * FROM homes3' || v_filter || format(' OFFSET %s LIMIT 1', v_offset) INTO v_row;
  IF v_row IS NULL THEN RETURN; END IF;

  RETURN QUERY SELECT
    v_row.id::text, NULL::date,
    'Property at ' || COALESCE(v_row."Full_Address", 'Unknown address') ||
      CASE WHEN v_row."Lot_Size" IS NOT NULL AND v_row."Lot_Size" != '' THEN ' on a ' || v_row."Lot_Size" || ' sq ft lot' ELSE '' END ||
      CASE WHEN v_row."Appraised_Total_Value" IS NOT NULL AND v_row."Appraised_Total_Value" != '' THEN '. Appraised at $' || v_row."Appraised_Total_Value" ELSE '' END ||
      CASE WHEN v_row."Property_Type" IS NOT NULL THEN '. Property type: ' || v_row."Property_Type" ELSE '' END ||
      CASE WHEN v_row."Land_Use" IS NOT NULL THEN '. Land use: ' || v_row."Land_Use" ELSE '' END ||
      CASE WHEN v_row."OWN_TYPE" IS NOT NULL THEN '. Ownership: ' || v_row."OWN_TYPE" ELSE '' END ||
      '. Parcel year: ' || COALESCE(v_row."ParcelYear"::text, 'Unknown') ||
      '. Located in ' || COALESCE(v_row.city, 'Unknown') || ', ' || COALESCE(v_row."State", 'Unknown') || ' (' || COALESCE(v_row.county, 'Unknown') || ' County).',
    COALESCE(v_row.city, 'Unknown'), COALESCE(v_row."State", 'Unknown'), COALESCE(v_row.county, 'Unknown'),
    v_row."streetviewurl1", v_row."streetviewurl2", v_row."streetviewurl3", NULL::text, v_row."DateUpdate";
END;
$$;

GRANT EXECUTE ON FUNCTION get_random_home2(text, text, text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION get_random_home3(text, text, text) TO anon, authenticated;
NOTIFY pgrst, 'reload schema';
