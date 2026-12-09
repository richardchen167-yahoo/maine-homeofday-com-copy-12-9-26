/*
# Turnkey state setup 11-25-26 — part 3 of 4: daily features, counts cache, setup steps, cron

1. Purpose
   Installs the daily "home of the day" rotation machinery, the home counts
   cache refresher, and the five molecular setup-state functions used to
   onboard a new state, plus the nightly cron schedule.
   Fix vs. the source script: the cron command uses a valid $job$ dollar-quote
   tag (the source's untagged $...$ quoting does not parse when applied through
   the migration runner).
2. Functions created (idempotent CREATE OR REPLACE)
   - get_daily_state_feature(date, text, text, text): read today's featured
     home per location; public.
   - refresh_daily_state_feature_for_location(date, text, text, text):
     single-location rotation; service_role only.
   - refresh_daily_state_features(date, text): county-at-a-time refresh using
     DISTINCT ON (avoids temp-disk exhaustion on large tables); service_role.
   - refresh_daily_state_features_batched(date, text, integer): bounded group
     retry version; service_role.
   - refresh_home_counts_cache(): refresh home_counts_cache per state;
     service_role.
   - setup_state_step1_verify(text), setup_state_step2_indexes(text),
     setup_state_step3_cache(text), setup_state_step4_register(text, text,
     text, text), setup_state_step5_daily_features(text): public setup RPCs.
3. Cron
   - Reschedules job 'daily-state-features' at 06:00 UTC calling
     refresh_daily_state_features(CURRENT_DATE, NULL).
4. Security
   - Public RPCs granted to anon + authenticated; refresh/count functions
     revoked from PUBLIC and granted to service_role only.
*/

CREATE OR REPLACE FUNCTION get_daily_state_feature(
  p_date date DEFAULT CURRENT_DATE,
  p_state text DEFAULT NULL,
  p_county_name text DEFAULT NULL,
  p_city text DEFAULT NULL
)
RETURNS TABLE (
  id text, date text, content text, county text, state text, county_name text,
  image_url text, image_url2 text, image_url3 text, listing_url text,
  created_at text, source text, latitude double precision, longitude double precision
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $function$
  SELECT f.home_id, f.feature_date::text, f.content, f.city, f.state, f.county_name,
    NULL::text, NULL::text, NULL::text, f.listing_url, f.created_at::text,
    'state_table'::text, f.latitude, f.longitude
  FROM public.daily_state_features f
  WHERE f.feature_date = COALESCE(p_date, CURRENT_DATE)
    AND (p_state IS NULL OR f.state = upper(trim(p_state)))
    AND (p_county_name IS NULL OR f.county_name = trim(p_county_name))
    AND (
      (NULLIF(lower(trim(p_city)), '') IS NOT NULL
       AND lower(trim(p_city)) NOT IN ('not stated', 'unknown', 'n/a')
       AND f.city = trim(p_city))
      OR
      ((NULLIF(lower(trim(p_city)), '') IS NULL OR lower(trim(p_city)) IN ('not stated', 'unknown', 'n/a'))
       AND (f.city = trim(p_county_name) OR lower(trim(f.city)) IN ('not stated', 'unknown', 'n/a')))
    )
    AND f.latitude IS NOT NULL AND f.longitude IS NOT NULL
  ORDER BY f.state, f.county_name, f.city
  LIMIT 1;
$function$;

GRANT EXECUTE ON FUNCTION get_daily_state_feature(date, text, text, text) TO anon, authenticated;

CREATE OR REPLACE FUNCTION refresh_daily_state_feature_for_location(
  p_date date,
  p_state text,
  p_county_name text,
  p_city text
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_state text := upper(trim(p_state));
  v_county text := NULLIF(trim(p_county_name), '');
  v_city text := NULLIF(trim(p_city), '');
  v_location_key text;
  v_previous_text text;
  v_previous_id bigint;
  v_id text;
  v_content text;
  v_latitude double precision;
  v_longitude double precision;
  v_has_city boolean := false;
BEGIN
  IF v_state !~ '^[A-Z]{2}$' OR v_county IS NULL THEN RETURN 0; END IF;

  IF v_city IS NOT NULL AND lower(v_city) NOT IN ('not stated', 'unknown', 'n/a') THEN
    EXECUTE format(
      'SELECT EXISTS (SELECT 1 FROM %I WHERE "source_county" LIKE $1 || ''%%'' AND "city" IS NOT NULL AND lower(trim("city")) NOT IN ('''', ''not stated'', ''unknown'', ''n/a''))',
      v_state
    ) INTO v_has_city USING v_county;
    IF NOT v_has_city THEN v_city := NULL; END IF;
  ELSE
    v_city := NULL;
  END IF;

  v_location_key := COALESCE(v_city, v_county);

  SELECT f.home_id INTO v_previous_text
  FROM public.daily_state_features f
  WHERE f.state = v_state
    AND f.county_name = v_county
    AND f.city = v_location_key
    AND f.feature_date < p_date
  ORDER BY f.feature_date DESC
  LIMIT 1;

  IF v_previous_text ~ '^[0-9]+$' THEN
    v_previous_id := v_previous_text::bigint;
  END IF;

  EXECUTE format(
    'SELECT x.oid_text, x.content, x.lat, x.lon FROM (
      SELECT "id"::text AS oid_text,
        concat(COALESCE("number"::text, ''''), '' '', COALESCE("street", ''''), '', '', COALESCE("city", ''''), '', '', $2::text, '' '', COALESCE("postcode"::text, '''')) AS content,
        "latitude"::double precision AS lat, "longitude"::double precision AS lon
      FROM %I WHERE "source_county" LIKE $1 || ''%%'' AND ($2::text IS NULL OR "city" LIKE $2 || ''%%'')
        AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
        AND ($3::bigint IS NULL OR "id" > $3) ORDER BY "id" LIMIT 1
    ) x', v_state
  ) INTO v_id, v_content, v_latitude, v_longitude USING v_county, v_city, v_previous_id;

  IF v_id IS NULL THEN
    EXECUTE format(
      'SELECT x.oid_text, x.content, x.lat, x.lon FROM (
        SELECT "id"::text AS oid_text,
          concat(COALESCE("number"::text, ''''), '' '', COALESCE("street", ''''), '', '', COALESCE("city", ''''), '', '', $2::text, '' '', COALESCE("postcode"::text, '''')) AS content,
          "latitude"::double precision AS lat, "longitude"::double precision AS lon
        FROM %I WHERE "source_county" LIKE $1 || ''%%'' AND ($2::text IS NULL OR "city" LIKE $2 || ''%%'')
          AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL ORDER BY "id" LIMIT 1
      ) x', v_state
    ) INTO v_id, v_content, v_latitude, v_longitude USING v_county, v_city;
  END IF;

  IF v_id IS NULL OR v_latitude IS NULL OR v_longitude IS NULL THEN RETURN 0; END IF;

  INSERT INTO public.daily_state_features (
    feature_date, state, county_name, city, home_id, content,
    image_url, image_url2, image_url3, listing_url, latitude, longitude
  ) VALUES (
    p_date, v_state, v_county, v_location_key, v_id, v_content,
    NULL, NULL, NULL, NULL, v_latitude, v_longitude
  )
  ON CONFLICT (feature_date, state, county_name, city) DO UPDATE SET
    home_id = EXCLUDED.home_id, content = EXCLUDED.content,
    image_url = NULL, image_url2 = NULL, image_url3 = NULL,
    listing_url = EXCLUDED.listing_url, latitude = EXCLUDED.latitude,
    longitude = EXCLUDED.longitude, created_at = now();

  RETURN 1;
END;
$function$;

GRANT EXECUTE ON FUNCTION refresh_daily_state_feature_for_location(date, text, text, text) TO service_role;

CREATE OR REPLACE FUNCTION refresh_daily_state_features(
  p_date date DEFAULT CURRENT_DATE,
  p_state text DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_state text;
  v_county text;
  v_table_exists boolean;
  v_written integer := 0;
  v_count integer;
BEGIN
  FOR v_state IN
    SELECT DISTINCT lc.state
    FROM public.locations_cache AS lc
    WHERE NULLIF(upper(trim(p_state)), '') IS NULL
       OR lc.state = upper(trim(p_state))
    ORDER BY lc.state
  LOOP
    SELECT EXISTS (
      SELECT 1
      FROM information_schema.tables
      WHERE table_schema = 'public'
        AND table_name = v_state
        AND table_type = 'BASE TABLE'
    ) INTO v_table_exists;

    IF NOT v_table_exists THEN
      CONTINUE;
    END IF;

    FOR v_county IN
      SELECT DISTINCT county_name
      FROM public.locations_cache
      WHERE state = v_state
      ORDER BY county_name
    LOOP
      BEGIN
        EXECUTE format(
          'INSERT INTO public.daily_state_features (
            feature_date, state, county_name, city, home_id, content,
            image_url, image_url2, image_url3, listing_url, latitude, longitude
          )
          SELECT $1, %L, t.county_name, t.city_key, t.oid_text, t.content,
                 NULL, NULL, NULL, NULL, t.lat, t.lon
          FROM (
            SELECT DISTINCT ON (
              trim("source_county"),
              CASE WHEN lower(trim(COALESCE("city", ''''))) IN ('''', ''not stated'', ''unknown'', ''n/a'')
                THEN trim("source_county") ELSE trim("city") END
            )
              trim("source_county") AS county_name,
              CASE WHEN lower(trim(COALESCE("city", ''''))) IN ('''', ''not stated'', ''unknown'', ''n/a'')
                THEN trim("source_county") ELSE trim("city") END AS city_key,
              "id"::text AS oid_text,
              concat(COALESCE("number"::text, ''''), '' '', COALESCE("street", ''''),
                '', '', COALESCE("city", ''''), '', '', %L,
                '' '', COALESCE("postcode"::text, '''')) AS content,
              "latitude"::double precision AS lat,
              "longitude"::double precision AS lon
            FROM public.%I
            WHERE trim("source_county") = $2
              AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
            ORDER BY trim("source_county"),
              CASE WHEN lower(trim(COALESCE("city", ''''))) IN ('''', ''not stated'', ''unknown'', ''n/a'')
                THEN trim("source_county") ELSE trim("city") END,
              "id"
          ) t
          ON CONFLICT (feature_date, state, county_name, city) DO UPDATE SET
            home_id = EXCLUDED.home_id,
            content = EXCLUDED.content,
            image_url = NULL,
            image_url2 = NULL,
            image_url3 = NULL,
            listing_url = NULL,
            latitude = EXCLUDED.latitude,
            longitude = EXCLUDED.longitude,
            created_at = now()',
          v_state, v_state, v_state
        ) USING p_date, v_county;

        GET DIAGNOSTICS v_count = ROW_COUNT;
        v_written := v_written + v_count;
      EXCEPTION WHEN OTHERS THEN
        RAISE NOTICE 'County % failed: %', v_county, SQLERRM;
      END;
    END LOOP;
  END LOOP;

  RETURN v_written;
END;
$function$;

REVOKE ALL ON FUNCTION refresh_daily_state_features(date, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION refresh_daily_state_features(date, text) TO service_role;

CREATE OR REPLACE FUNCTION refresh_daily_state_features_batched(
  p_date date DEFAULT CURRENT_DATE,
  p_state text DEFAULT NULL,
  p_county_group_size integer DEFAULT 8
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_state text := upper(trim(p_state));
  v_county text;
  v_group_size integer := greatest(1, least(p_county_group_size, 20));
  v_written integer := 0;
  v_count integer;
  v_processed integer := 0;
BEGIN
  IF v_state IS NULL OR v_state = '' THEN
    RETURN -1;
  END IF;

  FOR v_county IN
    SELECT lc.county_name
    FROM public.locations_cache lc
    WHERE lc.state = v_state
      AND NOT EXISTS (
        SELECT 1 FROM public.daily_state_features dsf
        WHERE dsf.feature_date = p_date
          AND dsf.state = v_state
          AND dsf.county_name = lc.county_name
          AND dsf.city = lc.city
      )
    ORDER BY lc.county_name
    LIMIT v_group_size
  LOOP
    BEGIN
      EXECUTE format(
        'INSERT INTO public.daily_state_features (
          feature_date, state, county_name, city, home_id, content,
          image_url, image_url2, image_url3, listing_url, latitude, longitude
        )
        SELECT $1, %L, t.county_name, t.city_key, t.oid_text, t.content,
               NULL, NULL, NULL, NULL, t.lat, t.lon
        FROM (
          SELECT DISTINCT ON (
            trim("source_county"),
            CASE WHEN lower(trim(COALESCE("city", ''''))) IN ('''', ''not stated'', ''unknown'', ''n/a'')
              THEN trim("source_county") ELSE trim("city") END
          )
            trim("source_county") AS county_name,
            CASE WHEN lower(trim(COALESCE("city", ''''))) IN ('''', ''not stated'', ''unknown'', ''n/a'')
              THEN trim("source_county") ELSE trim("city") END AS city_key,
            "id"::text AS oid_text,
            concat(COALESCE("number"::text, ''''), '' '', COALESCE("street", ''''),
              '', '', COALESCE("city", ''''), '', '', %L,
              '' '', COALESCE("postcode"::text, '''')) AS content,
            "latitude"::double precision AS lat,
            "longitude"::double precision AS lon
          FROM public.%I
          WHERE trim("source_county") = $2
            AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
          ORDER BY trim("source_county"),
            CASE WHEN lower(trim(COALESCE("city", ''''))) IN ('''', ''not stated'', ''unknown'', ''n/a'')
              THEN trim("source_county") ELSE trim("city") END,
            "id"
        ) t
        ON CONFLICT (feature_date, state, county_name, city) DO UPDATE SET
          home_id = EXCLUDED.home_id,
          content = EXCLUDED.content,
          image_url = NULL,
          image_url2 = NULL,
          image_url3 = NULL,
          listing_url = NULL,
          latitude = EXCLUDED.latitude,
          longitude = EXCLUDED.longitude,
          created_at = now()',
        v_state, v_state, v_state
      ) USING p_date, v_county;

      GET DIAGNOSTICS v_count = ROW_COUNT;
      v_written := v_written + v_count;
      v_processed := v_processed + 1;
    EXCEPTION WHEN OTHERS THEN
      RAISE NOTICE 'County % failed: %', v_county, SQLERRM;
    END;
  END LOOP;

  RETURN v_written;
END;
$function$;

REVOKE ALL ON FUNCTION refresh_daily_state_features_batched(date, text, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION refresh_daily_state_features_batched(date, text, integer) TO service_role;

CREATE OR REPLACE FUNCTION refresh_home_counts_cache()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
VOLATILE
SET search_path = public
AS $$
DECLARE
  v_state text;
  v_count bigint;
BEGIN
  FOR v_state IN SELECT DISTINCT state FROM locations_cache LOOP
    EXECUTE format('SELECT count(*) FROM %I', v_state) INTO v_count;
    INSERT INTO home_counts_cache (source, listing_count, refreshed_at)
    VALUES (v_state, v_count, now())
    ON CONFLICT (source) DO UPDATE SET
      listing_count = EXCLUDED.listing_count,
      refreshed_at = EXCLUDED.refreshed_at;
  END LOOP;
END;
$$;

REVOKE ALL ON FUNCTION refresh_home_counts_cache() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION refresh_home_counts_cache() TO service_role;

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

SELECT cron.unschedule('daily-state-features')
WHERE EXISTS (
  SELECT 1 FROM cron.job WHERE jobname = 'daily-state-features'
);

SELECT cron.schedule(
  'daily-state-features',
  '0 6 * * *',
  $job$ SELECT public.refresh_daily_state_features(CURRENT_DATE, NULL); $job$
);

NOTIFY pgrst, 'reload schema';
