/*
# Add state_listing_urls upsert to setup_state

## Purpose
Also add/update the state_listing_urls row as part of setup_state(),
so the entire setup is one SQL call after CSV import.
*/

CREATE OR REPLACE FUNCTION setup_state(
  p_state text,
  p_state_full text DEFAULT NULL,
  p_listings text DEFAULT NULL,
  p_url text DEFAULT NULL
)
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
  v_row_count bigint;
  v_state_full text;
  v_url text;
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

  -- 5. Upsert state_listing_urls row
  -- Get actual row count from the table if not provided
  IF p_listings IS NULL THEN
    EXECUTE format('SELECT count(*) FROM %I', v_state) INTO v_row_count;
  ELSE
    v_row_count := p_listings::bigint;
  END IF;

  v_state_full := COALESCE(p_state_full,
    CASE v_state
      WHEN 'AL' THEN 'Alabama' WHEN 'AK' THEN 'Alaska' WHEN 'AZ' THEN 'Arizona'
      WHEN 'AR' THEN 'Arkansas' WHEN 'CA' THEN 'California' WHEN 'CO' THEN 'Colorado'
      WHEN 'CT' THEN 'Connecticut' WHEN 'DE' THEN 'Delaware' WHEN 'FL' THEN 'Florida'
      WHEN 'GA' THEN 'Georgia' WHEN 'HI' THEN 'Hawaii' WHEN 'ID' THEN 'Idaho'
      WHEN 'IL' THEN 'Illinois' WHEN 'IN' THEN 'Indiana' WHEN 'IA' THEN 'Iowa'
      WHEN 'KS' THEN 'Kansas' WHEN 'KY' THEN 'Kentucky' WHEN 'LA' THEN 'Louisiana'
      WHEN 'ME' THEN 'Maine' WHEN 'MD' THEN 'Maryland' WHEN 'MA' THEN 'Massachusetts'
      WHEN 'MI' THEN 'Michigan' WHEN 'MN' THEN 'Minnesota' WHEN 'MS' THEN 'Mississippi'
      WHEN 'MO' THEN 'Missouri' WHEN 'MT' THEN 'Montana' WHEN 'NE' THEN 'Nebraska'
      WHEN 'NV' THEN 'Nevada' WHEN 'NH' THEN 'New Hampshire' WHEN 'NJ' THEN 'New Jersey'
      WHEN 'NM' THEN 'New Mexico' WHEN 'NY' THEN 'New York' WHEN 'NC' THEN 'North Carolina'
      WHEN 'ND' THEN 'North Dakota' WHEN 'OH' THEN 'Ohio' WHEN 'OK' THEN 'Oklahoma'
      WHEN 'OR' THEN 'Oregon' WHEN 'PA' THEN 'Pennsylvania' WHEN 'RI' THEN 'Rhode Island'
      WHEN 'SC' THEN 'South Carolina' WHEN 'SD' THEN 'South Dakota' WHEN 'TN' THEN 'Tennessee'
      WHEN 'TX' THEN 'Texas' WHEN 'UT' THEN 'Utah' WHEN 'VT' THEN 'Vermont'
      WHEN 'VA' THEN 'Virginia' WHEN 'WA' THEN 'Washington' WHEN 'WV' THEN 'West Virginia'
      WHEN 'WI' THEN 'Wisconsin' WHEN 'WY' THEN 'Wyoming'
      ELSE v_state
    END
  );

  v_url := COALESCE(p_url, lower(v_state) || '.homeofday.com');

  INSERT INTO state_listing_urls (state, state_full, listings, url)
  VALUES (v_state || ' ', ' ' || v_state_full, v_row_count::text, v_url)
  ON CONFLICT (state) DO UPDATE SET
    state_full = EXCLUDED.state_full,
    listings = EXCLUDED.listings,
    url = EXCLUDED.url;

  step := '5_state_listing_url';
  status := 'OK';
  detail := 'state_listing_urls updated: ' || v_state || ' | ' || v_state_full || ' | ' || v_row_count::text || ' listings | ' || v_url;
  RETURN NEXT;

  -- 6. Summary
  step := '6_summary';
  status := 'DONE';
  detail := 'State ' || v_state || ' is ready. Build with: SI=' || v_state || ' npm run build';
  RETURN NEXT;
END;
$func$;

GRANT EXECUTE ON FUNCTION setup_state(text, text, text, text) TO anon, authenticated;
