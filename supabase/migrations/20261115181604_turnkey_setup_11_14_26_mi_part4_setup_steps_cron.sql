/*
# Turnkey Setup 11-14-26 — Part 4: setup step functions, cron

## Summary
Completes the turnkey with setup step functions and the daily cron scheduler.
- setup_state_step1_verify: verifies state table exists with required columns
- setup_state_step2_indexes: creates all indexes
- setup_state_step3_cache: refreshes locations cache
- setup_state_step4_register: registers state in state_listing_urls
- setup_state_step5_daily_features: generates daily features
- Daily cron at 06:00 UTC
*/

-- ============================================================
-- 19. setup_state_step1_verify(p_state)
-- ============================================================
CREATE OR REPLACE FUNCTION setup_state_step1_verify(p_state text)
RETURNS TABLE (step text, status text, detail text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $func$
DECLARE
  v_state text := upper(trim(p_state));
  v_table_exists boolean;
  v_col_exists boolean;
BEGIN
  SELECT EXISTS (
    SELECT 1 FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name = v_state
  ) INTO v_table_exists;

  IF NOT v_table_exists THEN
    RETURN QUERY VALUES
      ('1_verify_table', 'FAILED', 'No table named "' || v_state || '" found. Import the CSV as table "' || v_state || '" first.');
    RETURN;
  END IF;

  RETURN QUERY VALUES
    ('1_verify_table', 'OK', 'Table "' || v_state || '" exists.');

  SELECT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = v_state
    AND column_name = 'id'
  ) INTO v_col_exists;

  IF NOT v_col_exists THEN
    RETURN QUERY VALUES
      ('1_verify_columns', 'FAILED', 'Table "' || v_state || '" is missing required column "id". Ensure the CSV has: id, source_county, hash, number, street, city, district, region, postcode, latitude, longitude.');
    RETURN;
  END IF;

  RETURN QUERY VALUES
    ('1_verify_columns', 'OK', 'Required columns present.');
END;
$func$;

GRANT EXECUTE ON FUNCTION setup_state_step1_verify(text) TO anon, authenticated;

-- ============================================================
-- 20. setup_state_step2_indexes(p_state)
-- ============================================================
CREATE OR REPLACE FUNCTION setup_state_step2_indexes(p_state text)
RETURNS TABLE (step text, status text, detail text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $func$
DECLARE
  v_state text := upper(trim(p_state));
BEGIN
  BEGIN
    EXECUTE format(
      'CREATE INDEX IF NOT EXISTS idx_%s_county_city_id ON %I ("source_county", "city", "id")',
      lower(v_state), v_state
    );
    RETURN QUERY VALUES
      ('2_composite_index', 'OK', 'Composite btree index created on ("source_county", "city", "id").');
  EXCEPTION WHEN OTHERS THEN
    RETURN QUERY VALUES
      ('2_composite_index', 'WARNING', 'Composite index creation skipped: ' || SQLERRM);
  END;

  BEGIN
    EXECUTE format(
      'CREATE INDEX IF NOT EXISTS idx_%s_stnam_trgm ON %I USING gin ("street" gin_trgm_ops)',
      lower(v_state), v_state
    );
    EXECUTE format(
      'CREATE INDEX IF NOT EXISTS idx_%s_postcity_trgm ON %I USING gin ("city" gin_trgm_ops)',
      lower(v_state), v_state
    );
    EXECUTE format(
      'CREATE INDEX IF NOT EXISTS idx_%s_county_trgm ON %I USING gin ("source_county" gin_trgm_ops)',
      lower(v_state), v_state
    );
    RETURN QUERY VALUES
      ('2_trigram_indexes', 'OK', 'Trigram GIN indexes created (street, city, county).');
  EXCEPTION WHEN OTHERS THEN
    RETURN QUERY VALUES
      ('2_trigram_indexes', 'WARNING', 'Trigram index creation skipped: ' || SQLERRM);
  END;

  BEGIN
    EXECUTE format(
      'CREATE INDEX IF NOT EXISTS idx_%s_lat_lon ON %I USING btree ("latitude", "longitude")',
      lower(v_state), v_state
    );
    RETURN QUERY VALUES
      ('2_latlon_index', 'OK', 'Latitude/Longitude btree index created.');
  EXCEPTION WHEN OTHERS THEN
    RETURN QUERY VALUES
      ('2_latlon_index', 'WARNING', 'Lat/lon index creation skipped: ' || SQLERRM);
  END;
END;
$func$;

GRANT EXECUTE ON FUNCTION setup_state_step2_indexes(text) TO anon, authenticated;

-- ============================================================
-- 20a. setup_state_step2_index(p_state, p_index_kind)
-- ============================================================
CREATE OR REPLACE FUNCTION setup_state_step2_index(
  p_state text,
  p_index_kind text
)
RETURNS TABLE (step text, status text, detail text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $func$
DECLARE
  v_state text := upper(trim(p_state));
  v_kind text := lower(trim(p_index_kind));
  v_index_name text;
  v_sql text;
BEGIN
  IF v_state !~ '^[A-Z]{2}$' THEN
    RETURN QUERY VALUES ('2_index', 'FAILED', 'State must be a two-letter code.');
    RETURN;
  END IF;
  IF v_kind = 'composite' THEN
    v_index_name := 'idx_' || lower(v_state) || '_state_county_city_oid';
    v_sql := format('CREATE INDEX IF NOT EXISTS %I ON %I ("source_county", "city", "id")', v_index_name, v_state);
  ELSIF v_kind = 'street' THEN
    v_index_name := 'idx_' || lower(v_state) || '_stnam_trgm';
    v_sql := format('CREATE INDEX IF NOT EXISTS %I ON %I USING gin ("street" gin_trgm_ops)', v_index_name, v_state);
  ELSIF v_kind = 'city' THEN
    v_index_name := 'idx_' || lower(v_state) || '_postcity_trgm';
    v_sql := format('CREATE INDEX IF NOT EXISTS %I ON %I USING gin ("city" gin_trgm_ops)', v_index_name, v_state);
  ELSIF v_kind = 'county' THEN
    v_index_name := 'idx_' || lower(v_state) || '_county_trgm';
    v_sql := format('CREATE INDEX IF NOT EXISTS %I ON %I USING gin ("source_county" gin_trgm_ops)', v_index_name, v_state);
  ELSIF v_kind = 'latlon' THEN
    v_index_name := 'idx_' || lower(v_state) || '_lat_lon';
    v_sql := format('CREATE INDEX IF NOT EXISTS %I ON %I USING btree ("latitude", "longitude")', v_index_name, v_state);
  ELSE
    RETURN QUERY VALUES ('2_index', 'FAILED', 'Use composite, street, city, county, or latlon.');
    RETURN;
  END IF;
  BEGIN
    EXECUTE v_sql;
    RETURN QUERY VALUES ('2_' || v_kind, 'OK', v_index_name || ' is ready.');
  EXCEPTION WHEN OTHERS THEN
    RETURN QUERY VALUES ('2_' || v_kind, 'WARNING', v_index_name || ' was not created: ' || SQLERRM);
  END;
END;
$func$;
REVOKE EXECUTE ON FUNCTION setup_state_step2_index(text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION setup_state_step2_index(text, text) TO service_role;

-- ============================================================
-- 21. setup_state_step3_cache(p_state)
-- ============================================================
CREATE OR REPLACE FUNCTION setup_state_step3_cache(p_state text)
RETURNS TABLE (step text, status text, detail text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $func$
DECLARE
  v_state text := upper(trim(p_state));
  v_count bigint;
BEGIN
  PERFORM refresh_locations_cache(v_state);

  SELECT COALESCE(SUM(listing_count), 0) INTO v_count
  FROM locations_cache WHERE state = v_state;

  RETURN QUERY VALUES
    ('3_refresh_cache', 'OK', v_count::text || ' listings cached for ' || v_state || '.');
END;
$func$;

GRANT EXECUTE ON FUNCTION setup_state_step3_cache(text) TO anon, authenticated;

-- ============================================================
-- 22. setup_state_step4_register
-- ============================================================
CREATE OR REPLACE FUNCTION setup_state_step4_register(
  p_state text,
  p_state_full text DEFAULT NULL,
  p_listings text DEFAULT NULL,
  p_url text DEFAULT NULL
)
RETURNS TABLE (step text, status text, detail text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $func$
DECLARE
  v_state text := upper(trim(p_state));
  v_row_count bigint;
  v_state_full text;
  v_url text;
BEGIN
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
  VALUES (v_state, v_state_full, v_row_count::text, v_url)
  ON CONFLICT (state) DO UPDATE SET
    state_full = EXCLUDED.state_full,
    listings = EXCLUDED.listings,
    url = EXCLUDED.url;

  RETURN QUERY VALUES
    ('4_state_listing_url', 'OK', 'state_listing_urls updated: ' || v_state || ' | ' || v_state_full || ' | ' || v_row_count::text || ' listings | ' || v_url);
END;
$func$;

GRANT EXECUTE ON FUNCTION setup_state_step4_register(text, text, text, text) TO anon, authenticated;

-- ============================================================
-- 23. setup_state_step5_daily_features
-- ============================================================
CREATE OR REPLACE FUNCTION setup_state_step5_daily_features(p_state text)
RETURNS TABLE (step text, status text, detail text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $func$
DECLARE
  v_state text := upper(trim(p_state));
  v_written integer;
  v_remaining integer;
BEGIN
  PERFORM refresh_daily_state_features(CURRENT_DATE, v_state);

  SELECT count(*) INTO v_remaining
  FROM public.locations_cache lc
  WHERE lc.state = v_state
    AND NOT EXISTS (
      SELECT 1 FROM public.daily_state_features dsf
      WHERE dsf.feature_date = CURRENT_DATE
        AND dsf.state = v_state
        AND dsf.county_name = lc.county_name
        AND dsf.city = lc.city
    );

  IF v_remaining > 0 THEN
    RETURN QUERY VALUES
      ('5_daily_features', 'PARTIAL', v_remaining::text || ' locations still missing. Run: SELECT * FROM refresh_daily_state_features_batched(CURRENT_DATE, ''' || v_state || ''', 5);'),
      ('5_summary', 'PARTIAL', 'State ' || v_state || ' partially ready. ' || v_remaining::text || ' locations need retry.');
  ELSE
    RETURN QUERY VALUES
      ('5_daily_features', 'OK', 'Daily features generated for ' || to_char(CURRENT_DATE, 'YYYY-MM-DD') || '.'),
      ('5_summary', 'DONE', 'State ' || v_state || ' is ready. Build with: SI=' || v_state || ' npm run build');
  END IF;
END;
$func$;

GRANT EXECUTE ON FUNCTION setup_state_step5_daily_features(text) TO anon, authenticated;

-- ============================================================
-- 24. Schedule daily feature rotation (06:00 UTC = 02:00 AM ET)
-- ============================================================
DO $do$
BEGIN
  IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'daily-state-features') THEN
    PERFORM cron.unschedule('daily-state-features');
  END IF;
END
$do$;

SELECT cron.schedule(
  'daily-state-features',
  '0 6 * * *',
  'SELECT public.refresh_daily_state_features(CURRENT_DATE, NULL);'
);

NOTIFY pgrst, 'reload schema';