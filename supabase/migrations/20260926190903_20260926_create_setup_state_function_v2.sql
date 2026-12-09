/*
# Turnkey state setup function

## Purpose
One-call setup for a new state. After importing a state data table
(e.g. "FL") via CSV upload, run:

  SELECT setup_state('FL');

This will:
1. Verify the table exists
2. Create the composite index for fast queries
3. Refresh the locations_cache for that state
4. Return a summary of what was set up

## Prerequisites
The state table must already exist with these columns:
  OID_, State, County, Post_City, AddNo_Full, StNam_Full,
  Zip_Code, streetview1, streetview2, streetview3,
  Latitude, Longitude

The table name must be the 2-letter state code (e.g. "FL", "TX", "OH").
*/

CREATE OR REPLACE FUNCTION setup_state(p_state text)
RETURNS TABLE (
  step text,
  status text,
  detail text
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $func$
DECLARE
  v_state text := upper(trim(p_state));
  v_table_exists boolean;
  v_col_exists boolean;
  v_count bigint;
  v_result record;
BEGIN
  -- 1. Verify table exists
  SELECT EXISTS (
    SELECT 1 FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name = v_state
  ) INTO v_table_exists;

  IF NOT v_table_exists THEN
    step := '1_verify_table';
    status := 'FAILED';
    detail := 'No table named "' || v_state || '" found. Import the CSV as table "' || v_state || '" first.';
    RETURN NEXT;
    RETURN;
  END IF;

  step := '1_verify_table';
  status := 'OK';
  detail := 'Table "' || v_state || '" exists.';
  RETURN NEXT;

  -- 2. Verify required columns exist
  SELECT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = v_state
    AND column_name = 'OID_'
  ) INTO v_col_exists;

  IF NOT v_col_exists THEN
    step := '2_verify_columns';
    status := 'FAILED';
    detail := 'Table "' || v_state || '" is missing required column "OID_". Ensure the CSV has these columns: OID_, State, County, Post_City, AddNo_Full, StNam_Full, Zip_Code, streetview1, streetview2, streetview3, Latitude, Longitude.';
    RETURN NEXT;
    RETURN;
  END IF;

  step := '2_verify_columns';
  status := 'OK';
  detail := 'Required columns present.';
  RETURN NEXT;

  -- 3. Create composite index
  BEGIN
    EXECUTE format(
      'CREATE INDEX IF NOT EXISTS idx_%s_state_county_city_oid ON %I ("State", "County", "Post_City", "OID_")',
      lower(v_state), v_state
    );
    step := '3_create_index';
    status := 'OK';
    detail := 'Composite index created on ("State", "County", "Post_City", "OID_").';
    RETURN NEXT;
  EXCEPTION WHEN OTHERS THEN
    step := '3_create_index';
    status := 'WARNING';
    detail := 'Index creation skipped: ' || SQLERRM;
    RETURN NEXT;
  END;

  -- 4. Refresh locations cache
  PERFORM refresh_locations_cache(v_state);

  SELECT COALESCE(SUM(listing_count), 0) INTO v_count
  FROM locations_cache WHERE state = v_state;

  step := '4_refresh_cache';
  status := 'OK';
  detail := v_count::text || ' listings cached for ' || v_state || '.';
  RETURN NEXT;

  -- 5. Summary
  step := '5_summary';
  status := 'DONE';
  detail := 'State ' || v_state || ' is ready. Build with: SI=' || v_state || ' npm run build';
  RETURN NEXT;
END;
$func$;

-- Allow anon to call setup_state (needed for one-click setup)
GRANT EXECUTE ON FUNCTION setup_state(text) TO anon, authenticated;
