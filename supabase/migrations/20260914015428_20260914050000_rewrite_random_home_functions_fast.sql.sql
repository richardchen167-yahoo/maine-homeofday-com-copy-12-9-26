/*
# Rewrite random home selection functions for fast base-table queries

## Problem
`get_random_home2` and `get_random_home3` query the normalized views, which 
compute a string-concatenated content column for every row before filtering.
With 188K rows in homes3, ORDER BY random() through the view times out.
The browser sees a 500 error and no home appears for Utah selections.

## Solution
Rewrite both functions to:
1. Query the base tables (homes2, homes3) directly — no view, no string 
   concatenation until after the random row is selected.
2. Use a two-step random pick: count matching rows, then OFFSET by a 
   random number within that count. This uses indexes and avoids sorting.
3. Construct the normalized output (content string, mapped columns) only 
   for the single selected row.
4. Use ILIKE for city matching to handle case differences between 
   locations_cache (title case) and base tables (uppercase).

## Security
- Functions remain SECURITY DEFINER and read-only.
- EXECUTE remains granted to anon + authenticated.
- No tables or rows modified.
*/

-- =========================================================
-- get_random_home2 — fast random from homes2 base table
-- =========================================================
CREATE OR REPLACE FUNCTION get_random_home2(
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
  created_at timestamptz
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
  v_filter := ' WHERE "streetviewurl1" IS NOT NULL';
  IF p_state IS NOT NULL THEN
    v_filter := v_filter || format(' AND state = %L', p_state);
  END IF;
  IF p_county_name IS NOT NULL THEN
    v_filter := v_filter || format(' AND county = %L', p_county_name);
  END IF;
  IF p_city IS NOT NULL THEN
    v_filter := v_filter || format(' AND city ILIKE %L', p_city);
  END IF;

  EXECUTE 'SELECT count(*) FROM homes2' || v_filter INTO v_count;

  -- Progressive fallback: drop city, then county, then state
  IF v_count = 0 AND p_city IS NOT NULL THEN
    v_filter := ' WHERE "streetviewurl1" IS NOT NULL';
    IF p_state IS NOT NULL THEN
      v_filter := v_filter || format(' AND state = %L', p_state);
    END IF;
    IF p_county_name IS NOT NULL THEN
      v_filter := v_filter || format(' AND county = %L', p_county_name);
    END IF;
    EXECUTE 'SELECT count(*) FROM homes2' || v_filter INTO v_count;
  END IF;

  IF v_count = 0 AND p_county_name IS NOT NULL THEN
    v_filter := ' WHERE "streetviewurl1" IS NOT NULL';
    IF p_state IS NOT NULL THEN
      v_filter := v_filter || format(' AND state = %L', p_state);
    END IF;
    EXECUTE 'SELECT count(*) FROM homes2' || v_filter INTO v_count;
  END IF;

  IF v_count = 0 THEN
    v_filter := ' WHERE "streetviewurl1" IS NOT NULL';
    EXECUTE 'SELECT count(*) FROM homes2' || v_filter INTO v_count;
  END IF;

  IF v_count = 0 THEN RETURN; END IF;

  v_offset := floor(random() * v_count);
  EXECUTE 'SELECT * FROM homes2' || v_filter || format(' OFFSET %s LIMIT 1', v_offset) INTO v_row;

  IF v_row IS NULL THEN RETURN; END IF;

  RETURN QUERY SELECT
    v_row.id::text,
    NULL::date,
    COALESCE(v_row."Property_Type", 'Residential') || ' property at ' ||
      COALESCE(v_row."Full_Address", 'Unknown address') ||
      CASE WHEN v_row."Lot_Size" IS NOT NULL AND v_row."Lot_Size" != ''
        THEN ' on a ' || v_row."Lot_Size" || ' sq ft lot' ELSE ''
      END ||
      '. Appraised at $' || TO_CHAR(COALESCE(v_row."Appraised_Total_Value", 0), 'FM999,999,999') ||
      CASE WHEN v_row."Appraised_Building_Value" IS NOT NULL AND v_row."Appraised_Building_Value" > 0
        THEN ' (building: $' || TO_CHAR(v_row."Appraised_Building_Value", 'FM999,999,999') || ')'
        ELSE ''
      END ||
      '. Property class: ' || COALESCE(v_row."Land_Use", 'Unknown') ||
      '. Assessment year: ' || COALESCE(v_row."Appraisal_Year"::text, 'Unknown') ||
      '. Located in ' || COALESCE(v_row.city, 'Unknown') || ', ' || COALESCE(v_row.state, 'Unknown') ||
      ' (' || COALESCE(v_row.county, 'Unknown') || ').',
    COALESCE(v_row.city, 'Unknown'),
    COALESCE(v_row.state, 'Unknown'),
    COALESCE(v_row.county, 'Unknown'),
    v_row."streetviewurl1",
    v_row."streetviewurl2",
    v_row."streetviewurl3",
    NULL::text,
    v_row."DateUpdate";
END;
$$;

GRANT EXECUTE ON FUNCTION get_random_home2(text, text, text) TO anon, authenticated;

-- =========================================================
-- get_random_home3 — fast random from homes3 base table
-- =========================================================
CREATE OR REPLACE FUNCTION get_random_home3(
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
  created_at timestamptz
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
  v_filter := ' WHERE "streetviewurl1" IS NOT NULL';
  IF p_state IS NOT NULL THEN
    v_filter := v_filter || format(' AND "State" = %L', p_state);
  END IF;
  IF p_county_name IS NOT NULL THEN
    v_filter := v_filter || format(' AND county = %L', p_county_name);
  END IF;
  IF p_city IS NOT NULL THEN
    v_filter := v_filter || format(' AND city ILIKE %L', p_city);
  END IF;

  EXECUTE 'SELECT count(*) FROM homes3' || v_filter INTO v_count;

  -- Progressive fallback: drop city, then county, then state
  IF v_count = 0 AND p_city IS NOT NULL THEN
    v_filter := ' WHERE "streetviewurl1" IS NOT NULL';
    IF p_state IS NOT NULL THEN
      v_filter := v_filter || format(' AND "State" = %L', p_state);
    END IF;
    IF p_county_name IS NOT NULL THEN
      v_filter := v_filter || format(' AND county = %L', p_county_name);
    END IF;
    EXECUTE 'SELECT count(*) FROM homes3' || v_filter INTO v_count;
  END IF;

  IF v_count = 0 AND p_county_name IS NOT NULL THEN
    v_filter := ' WHERE "streetviewurl1" IS NOT NULL';
    IF p_state IS NOT NULL THEN
      v_filter := v_filter || format(' AND "State" = %L', p_state);
    END IF;
    EXECUTE 'SELECT count(*) FROM homes3' || v_filter INTO v_count;
  END IF;

  IF v_count = 0 THEN
    v_filter := ' WHERE "streetviewurl1" IS NOT NULL';
    EXECUTE 'SELECT count(*) FROM homes3' || v_filter INTO v_count;
  END IF;

  IF v_count = 0 THEN RETURN; END IF;

  v_offset := floor(random() * v_count);
  EXECUTE 'SELECT * FROM homes3' || v_filter || format(' OFFSET %s LIMIT 1', v_offset) INTO v_row;

  IF v_row IS NULL THEN RETURN; END IF;

  RETURN QUERY SELECT
    v_row.id::text,
    NULL::date,
    'Property at ' || COALESCE(v_row."Full_Address", 'Unknown address') ||
      CASE WHEN v_row."Lot_Size" IS NOT NULL AND v_row."Lot_Size" != ''
        THEN ' on a ' || v_row."Lot_Size" || ' sq ft lot' ELSE ''
      END ||
      CASE WHEN v_row."Appraised_Total_Value" IS NOT NULL AND v_row."Appraised_Total_Value" != ''
        THEN '. Appraised at $' || v_row."Appraised_Total_Value" ELSE ''
      END ||
      CASE WHEN v_row."Property_Type" IS NOT NULL
        THEN '. Property type: ' || v_row."Property_Type" ELSE ''
      END ||
      CASE WHEN v_row."Land_Use" IS NOT NULL
        THEN '. Land use: ' || v_row."Land_Use" ELSE ''
      END ||
      CASE WHEN v_row."OWN_TYPE" IS NOT NULL
        THEN '. Ownership: ' || v_row."OWN_TYPE" ELSE ''
      END ||
      '. Parcel year: ' || COALESCE(v_row."ParcelYear"::text, 'Unknown') ||
      '. Located in ' || COALESCE(v_row.city, 'Unknown') || ', ' || COALESCE(v_row."State", 'Unknown') ||
      ' (' || COALESCE(v_row.county, 'Unknown') || ' County).',
    COALESCE(v_row.city, 'Unknown'),
    COALESCE(v_row."State", 'Unknown'),
    COALESCE(v_row.county, 'Unknown'),
    v_row."streetviewurl1",
    v_row."streetviewurl2",
    v_row."streetviewurl3",
    NULL::text,
    v_row."DateUpdate";
END;
$$;

GRANT EXECUTE ON FUNCTION get_random_home3(text, text, text) TO anon, authenticated;

NOTIFY pgrst, 'reload schema';
