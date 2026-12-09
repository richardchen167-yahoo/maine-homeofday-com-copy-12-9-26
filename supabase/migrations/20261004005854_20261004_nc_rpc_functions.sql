/*
# NC State Setup: State-Agnostic RPC Functions (re-apply)

All functions use dynamic SQL to query any state table by its 2-letter code.
*/

-- 1. refresh_locations_cache
CREATE OR REPLACE FUNCTION refresh_locations_cache(p_state text DEFAULT NULL)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $func$
DECLARE v_state text; v_table_exists boolean;
BEGIN
  IF p_state IS NOT NULL THEN
    v_state := upper(trim(p_state));
    SELECT EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema='public' AND table_name=v_state) INTO v_table_exists;
    IF NOT v_table_exists THEN RAISE NOTICE 'No table for %', v_state; RETURN; END IF;
    DELETE FROM locations_cache WHERE state = v_state;
    EXECUTE format('INSERT INTO locations_cache (state, county_name, city, listing_count) SELECT trim("State"), trim("County"), trim("Post_City"), COUNT(*)::bigint FROM %I WHERE "State" IS NOT NULL AND "County" IS NOT NULL AND "Post_City" IS NOT NULL GROUP BY trim("State"), trim("County"), trim("Post_City")', v_state);
  ELSE
    FOR v_state IN SELECT DISTINCT upper(trim(state)) AS st FROM state_listing_urls WHERE upper(trim(state)) IN (SELECT table_name FROM information_schema.tables WHERE table_schema='public' AND table_type='BASE TABLE') LOOP
      DELETE FROM locations_cache WHERE state = v_state;
      EXECUTE format('INSERT INTO locations_cache (state, county_name, city, listing_count) SELECT trim("State"), trim("County"), trim("Post_City"), COUNT(*)::bigint FROM %I WHERE "State" IS NOT NULL AND "County" IS NOT NULL AND "Post_City" IS NOT NULL GROUP BY trim("State"), trim("County"), trim("Post_City")', v_state);
    END LOOP;
  END IF;
END;
$func$;
GRANT EXECUTE ON FUNCTION refresh_locations_cache(text) TO service_role;

-- 2. get_all_locations
CREATE OR REPLACE FUNCTION get_all_locations(p_state text DEFAULT NULL)
RETURNS TABLE (state text, county_name text, city text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT lc.state, lc.county_name, lc.city FROM locations_cache lc
  WHERE (p_state IS NULL OR lc.state = upper(trim(p_state)))
  ORDER BY lc.state, lc.county_name, lc.city;
$$;
GRANT EXECUTE ON FUNCTION get_all_locations(text) TO anon, authenticated;

-- 3. get_ranked_locations
CREATE OR REPLACE FUNCTION get_ranked_locations(p_state text DEFAULT NULL)
RETURNS TABLE (state text, county_name text, city text, listing_count bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT lc.state, lc.county_name, lc.city, lc.listing_count FROM locations_cache lc
  WHERE (p_state IS NULL OR lc.state = upper(trim(p_state)))
  ORDER BY lc.listing_count DESC, lc.state, lc.county_name, lc.city;
$$;
GRANT EXECUTE ON FUNCTION get_ranked_locations(text) TO anon, authenticated;

-- 4. get_total_homes_count
CREATE OR REPLACE FUNCTION get_total_homes_count(p_state text DEFAULT NULL)
RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT COALESCE(SUM(listing_count), 0)::bigint FROM locations_cache
  WHERE (p_state IS NULL OR state = upper(trim(p_state)));
$$;
GRANT EXECUTE ON FUNCTION get_total_homes_count(text) TO anon, authenticated;

-- 5. count_homes_for_location
CREATE OR REPLACE FUNCTION count_homes_for_location(
  p_state text DEFAULT NULL, p_county_name text DEFAULT NULL, p_city text DEFAULT NULL
)
RETURNS TABLE (source text, total_count bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT 'homes1'::text AS source,
    COALESCE(SUM(lc.listing_count), 0)::bigint AS total_count
  FROM locations_cache lc
  WHERE (p_state IS NULL OR lc.state = upper(trim(p_state)))
    AND (p_county_name IS NULL OR lc.county_name = trim(p_county_name));
$$;
GRANT EXECUTE ON FUNCTION count_homes_for_location(text, text, text) TO anon, authenticated;

-- 6. get_random_home
CREATE OR REPLACE FUNCTION get_random_home(
  p_date text DEFAULT NULL, p_state text DEFAULT NULL,
  p_county_name text DEFAULT NULL, p_city text DEFAULT NULL
)
RETURNS TABLE (
  id text, date text, content text, county text, state text, county_name text,
  image_url text, image_url2 text, image_url3 text, listing_url text,
  created_at text, source text, latitude double precision, longitude double precision
)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $func$
DECLARE
  v_state text; v_county text; v_min_oid bigint; v_max_oid bigint; v_target_oid bigint;
  v_table_exists boolean; v_date text;
BEGIN
  v_date := COALESCE(p_date, to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD'));
  IF p_state IS NOT NULL THEN v_state := upper(trim(p_state));
  ELSE
    SELECT lc.state INTO v_state FROM locations_cache lc ORDER BY lc.listing_count * random() DESC LIMIT 1;
    IF v_state IS NULL THEN RETURN; END IF;
  END IF;
  SELECT EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema='public' AND table_name=v_state) INTO v_table_exists;
  IF NOT v_table_exists THEN RETURN; END IF;
  IF p_county_name IS NULL THEN
    SELECT lc.county_name INTO v_county FROM locations_cache lc WHERE lc.state=v_state ORDER BY lc.listing_count * random() DESC LIMIT 1;
    IF v_county IS NULL THEN RETURN; END IF;
  ELSE v_county := trim(p_county_name); END IF;
  EXECUTE format('SELECT MIN("OID_"), MAX("OID_") FROM %I WHERE "County" LIKE $1 || ''%%'' AND "Latitude" IS NOT NULL AND "Longitude" IS NOT NULL', v_state) INTO v_min_oid, v_max_oid USING v_county;
  IF v_min_oid IS NULL OR v_max_oid IS NULL THEN RETURN; END IF;
  v_target_oid := v_min_oid + floor(random() * (v_max_oid - v_min_oid + 1))::bigint;
  RETURN QUERY EXECUTE format(
    'SELECT "OID_"::text, $1::text,
      concat(COALESCE("AddNo_Full"::text, $4), $5, COALESCE("StNam_Full", $4), $6, COALESCE("Post_City", $4), $6, COALESCE("State", $4), $5, COALESCE("Zip_Code"::text, $4)),
      COALESCE("Post_City", $4), COALESCE("State", $4), COALESCE("County", $4),
      NULL::text, NULL::text, NULL::text, NULL::text,
      to_char(now(), $7::text), $8::text, "Latitude", "Longitude"
    FROM %I WHERE "County" LIKE $2 || ''%%'' AND "Latitude" IS NOT NULL AND "Longitude" IS NOT NULL AND "OID_" >= $3 ORDER BY "OID_" LIMIT 1',
    v_state
  ) USING v_date, v_county, v_target_oid, '', ' ', ', ', 'YYYY-MM-DD"T"HH24:MI:SS', 'homes1';
END;
$func$;
GRANT EXECUTE ON FUNCTION get_random_home(text, text, text, text) TO anon, authenticated;

-- 7. get_neighbor_home
CREATE OR REPLACE FUNCTION get_neighbor_home(
  p_state text DEFAULT NULL, p_county_name text DEFAULT NULL, p_city text DEFAULT NULL,
  p_current_oid text DEFAULT NULL, p_direction integer DEFAULT 1
)
RETURNS TABLE (
  id text, date text, content text, county text, state text, county_name text,
  image_url text, image_url2 text, image_url3 text, listing_url text,
  created_at text, source text, latitude double precision, longitude double precision
)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $func$
DECLARE
  v_state text; v_county text; v_table_exists boolean; v_date text; v_oid bigint;
BEGIN
  v_date := to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD');
  IF p_state IS NULL THEN RETURN; END IF;
  v_state := upper(trim(p_state));
  SELECT EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema='public' AND table_name=v_state) INTO v_table_exists;
  IF NOT v_table_exists THEN RETURN; END IF;
  v_county := p_county_name;
  IF p_current_oid IS NOT NULL AND p_current_oid ~ '^[0-9]+$' THEN v_oid := p_current_oid::bigint; ELSE v_oid := NULL; END IF;
  IF p_direction >= 0 THEN
    RETURN QUERY EXECUTE format(
      'SELECT "OID_"::text, $1::text,
        concat(COALESCE("AddNo_Full"::text, $4), $5, COALESCE("StNam_Full", $4), $6, COALESCE("Post_City", $4), $6, COALESCE("State", $4), $5, COALESCE("Zip_Code"::text, $4)),
        COALESCE("Post_City", $4), COALESCE("State", $4), COALESCE("County", $4),
        NULL::text, NULL::text, NULL::text, NULL::text, to_char(now(), $7::text), $8::text, "Latitude", "Longitude"
      FROM %I WHERE "County" LIKE $2 || ''%%'' AND "Latitude" IS NOT NULL AND "Longitude" IS NOT NULL AND ($3::bigint IS NULL OR "OID_" > $3::bigint) ORDER BY "OID_" LIMIT 1',
      v_state
    ) USING v_date, v_county, v_oid, '', ' ', ', ', 'YYYY-MM-DD"T"HH24:MI:SS', 'homes1';
  ELSE
    RETURN QUERY EXECUTE format(
      'SELECT "OID_"::text, $1::text,
        concat(COALESCE("AddNo_Full"::text, $4), $5, COALESCE("StNam_Full", $4), $6, COALESCE("Post_City", $4), $6, COALESCE("State", $4), $5, COALESCE("Zip_Code"::text, $4)),
        COALESCE("Post_City", $4), COALESCE("State", $4), COALESCE("County", $4),
        NULL::text, NULL::text, NULL::text, NULL::text, to_char(now(), $7::text), $8::text, "Latitude", "Longitude"
      FROM %I WHERE "County" LIKE $2 || ''%%'' AND "Latitude" IS NOT NULL AND "Longitude" IS NOT NULL AND ($3::bigint IS NULL OR "OID_" < $3::bigint) ORDER BY "OID_" DESC LIMIT 1',
      v_state
    ) USING v_date, v_county, v_oid, '', ' ', ', ', 'YYYY-MM-DD"T"HH24:MI:SS', 'homes1';
  END IF;
END;
$func$;
GRANT EXECUTE ON FUNCTION get_neighbor_home(text, text, text, text, integer) TO anon, authenticated;

-- 8. search_homes
CREATE OR REPLACE FUNCTION search_homes(
  p_term text, p_state text DEFAULT NULL, p_limit integer DEFAULT 12
)
RETURNS TABLE (
  id text, date text, content text, county text, state text, county_name text,
  image_url text, image_url2 text, image_url3 text, listing_url text,
  created_at text, source text
)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $func$
DECLARE v_state text; v_table_exists boolean; v_count bigint;
BEGIN
  IF p_state IS NOT NULL THEN v_state := upper(trim(p_state));
  ELSE
    SELECT lc.state INTO v_state FROM locations_cache lc GROUP BY lc.state ORDER BY SUM(lc.listing_count) DESC LIMIT 1;
    IF v_state IS NULL THEN RETURN; END IF;
  END IF;
  SELECT EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema='public' AND table_name=v_state) INTO v_table_exists;
  IF NOT v_table_exists THEN RETURN; END IF;
  RETURN QUERY EXECUTE format(
    'SELECT x."OID_"::text AS id, to_char(now() AT TIME ZONE ''America/New_York'', ''YYYY-MM-DD'') AS date,
      concat(COALESCE(x."AddNo_Full"::text, '''' ), '' '', COALESCE(x."StNam_Full", '''' ), '', '', COALESCE(x."Post_City", '''' ), '', '', COALESCE(x."State", '''' ), '' '', COALESCE(x."Zip_Code"::text, '''' )) AS content,
      COALESCE(x."Post_City", '''') AS county, COALESCE(x."State", '''') AS state, COALESCE(x."County", '''') AS county_name,
      NULL::text, NULL::text, NULL::text, NULL::text, to_char(now(), ''YYYY-MM-DD"T"HH24:MI:SS''), ''homes1''
    FROM locations_cache lc CROSS JOIN LATERAL (
      SELECT * FROM %I x WHERE trim(x."State") = lc.state AND trim(x."County") = lc.county_name AND trim(x."Post_City") = lc.city
      ORDER BY x."OID_" OFFSET floor(random() * lc.listing_count)::bigint LIMIT 1
    ) x
    WHERE lc.state = $1 AND (lc.city ILIKE $2 OR lc.county_name ILIKE $2)
    ORDER BY CASE WHEN lower(lc.city) = lower($3) THEN 0 WHEN lower(lc.county_name) = lower($3) THEN 1 WHEN lower(lc.city) LIKE lower($3) || ''%%'' THEN 2 WHEN lower(lc.county_name) LIKE lower($3) || ''%%'' THEN 3 ELSE 4 END
    LIMIT $4',
    v_state
  ) USING v_state, '%' || p_term || '%', p_term, p_limit;
  GET DIAGNOSTICS v_count = ROW_COUNT;
  IF v_count > 0 THEN RETURN; END IF;
  RETURN QUERY EXECUTE format(
    'SELECT "OID_"::text, to_char(now() AT TIME ZONE ''America/New_York'', ''YYYY-MM-DD''),
      concat(COALESCE("AddNo_Full"::text, '''' ), '' '', COALESCE("StNam_Full", '''' ), '', '', COALESCE("Post_City", '''' ), '', '', COALESCE("State", '''' ), '' '', COALESCE("Zip_Code"::text, '''' )),
      COALESCE("Post_City", ''''), COALESCE("State", ''''), COALESCE("County", ''''),
      NULL::text, NULL::text, NULL::text, NULL::text, to_char(now(), ''YYYY-MM-DD"T"HH24:MI:SS''), ''homes1''
    FROM %I WHERE "StNam_Full" ILIKE $1 LIMIT $2',
    v_state
  ) USING '%' || p_term || '%', p_limit;
END;
$func$;
GRANT EXECUTE ON FUNCTION search_homes(text, text, integer) TO anon, authenticated;

-- 9. get_daily_state_feature
CREATE OR REPLACE FUNCTION get_daily_state_feature(
  p_date date DEFAULT CURRENT_DATE, p_state text DEFAULT NULL,
  p_county_name text DEFAULT NULL, p_city text DEFAULT NULL
)
RETURNS TABLE (
  id text, date text, content text, county text, state text, county_name text,
  image_url text, image_url2 text, image_url3 text, listing_url text,
  created_at text, source text, latitude double precision, longitude double precision
)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT f.home_id, f.feature_date::text, f.content, f.city, f.state, f.county_name,
    NULL::text, NULL::text, NULL::text, f.listing_url, f.created_at::text,
    'state_table'::text, f.latitude, f.longitude
  FROM daily_state_features f
  WHERE f.feature_date = COALESCE(p_date, CURRENT_DATE)
    AND (p_state IS NULL OR f.state = upper(trim(p_state)))
    AND (p_county_name IS NULL OR f.county_name = trim(p_county_name))
    AND f.latitude IS NOT NULL AND f.longitude IS NOT NULL
  ORDER BY f.state, f.county_name, f.city LIMIT 1;
$$;
GRANT EXECUTE ON FUNCTION get_daily_state_feature(date, text, text, text) TO anon, authenticated;

-- 10. refresh_daily_state_feature_for_location
CREATE OR REPLACE FUNCTION refresh_daily_state_feature_for_location(
  p_date date, p_state text, p_county_name text, p_city text
)
RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $func$
DECLARE
  v_state text := upper(trim(p_state));
  v_county text := NULLIF(trim(p_county_name), '');
  v_city text := NULLIF(trim(p_city), '');
  v_location_key text; v_previous_text text; v_previous_id bigint;
  v_id text; v_content text; v_latitude double precision; v_longitude double precision;
  v_has_city boolean := false;
BEGIN
  IF v_state !~ '^[A-Z]{2}$' OR v_county IS NULL THEN RETURN 0; END IF;
  IF v_city IS NOT NULL AND lower(v_city) NOT IN ('not stated', 'unknown', 'n/a') THEN
    EXECUTE format('SELECT EXISTS (SELECT 1 FROM %I WHERE "County" LIKE $1 || ''%%'' AND "Post_City" IS NOT NULL AND lower(trim("Post_City")) NOT IN ('''', ''not stated'', ''unknown'', ''n/a''))', v_state) INTO v_has_city USING v_county;
    IF NOT v_has_city THEN v_city := NULL; END IF;
  ELSE v_city := NULL; END IF;
  v_location_key := COALESCE(v_city, v_county);
  SELECT f.home_id INTO v_previous_text FROM daily_state_features f
  WHERE f.state=v_state AND f.county_name=v_county AND f.city=v_location_key AND f.feature_date < p_date
  ORDER BY f.feature_date DESC LIMIT 1;
  IF v_previous_text ~ '^[0-9]+$' THEN v_previous_id := v_previous_text::bigint; END IF;
  EXECUTE format(
    'SELECT x.oid_text, x.content, x.lat, x.lon FROM (
      SELECT "OID_"::text AS oid_text,
        concat(COALESCE("AddNo_Full"::text, ''''), '' '', COALESCE("StNam_Full", ''''), '', '', COALESCE("Post_City", ''''), '', '', COALESCE("State", ''''), '' '', COALESCE("Zip_Code"::text, '''')) AS content,
        "Latitude"::double precision AS lat, "Longitude"::double precision AS lon
      FROM %I WHERE "County" LIKE $1 || ''%%'' AND ($2::text IS NULL OR "Post_City" LIKE $2 || ''%%'')
        AND "Latitude" IS NOT NULL AND "Longitude" IS NOT NULL
        AND ($3::bigint IS NULL OR "OID_" > $3) ORDER BY "OID_" LIMIT 1
    ) x', v_state
  ) INTO v_id, v_content, v_latitude, v_longitude USING v_county, v_city, v_previous_id;
  IF v_id IS NULL THEN
    EXECUTE format(
      'SELECT x.oid_text, x.content, x.lat, x.lon FROM (
        SELECT "OID_"::text AS oid_text,
          concat(COALESCE("AddNo_Full"::text, ''''), '' '', COALESCE("StNam_Full", ''''), '', '', COALESCE("Post_City", ''''), '', '', COALESCE("State", ''''), '' '', COALESCE("Zip_Code"::text, '''')) AS content,
          "Latitude"::double precision AS lat, "Longitude"::double precision AS lon
        FROM %I WHERE "County" LIKE $1 || ''%%'' AND ($2::text IS NULL OR "Post_City" LIKE $2 || ''%%'')
          AND "Latitude" IS NOT NULL AND "Longitude" IS NOT NULL ORDER BY "OID_" LIMIT 1
      ) x', v_state
    ) INTO v_id, v_content, v_latitude, v_longitude USING v_county, v_city;
  END IF;
  IF v_id IS NULL OR v_latitude IS NULL OR v_longitude IS NULL THEN RETURN 0; END IF;
  INSERT INTO daily_state_features (feature_date, state, county_name, city, home_id, content, image_url, image_url2, image_url3, listing_url, latitude, longitude)
  VALUES (p_date, v_state, v_county, v_location_key, v_id, v_content, NULL, NULL, NULL, NULL, v_latitude, v_longitude)
  ON CONFLICT (feature_date, state, county_name, city) DO UPDATE SET
    home_id = EXCLUDED.home_id, content = EXCLUDED.content, image_url = NULL, image_url2 = NULL, image_url3 = NULL,
    listing_url = EXCLUDED.listing_url, latitude = EXCLUDED.latitude, longitude = EXCLUDED.longitude, created_at = now();
  RETURN 1;
END;
$func$;
GRANT EXECUTE ON FUNCTION refresh_daily_state_feature_for_location(date, text, text, text) TO service_role;

-- 11. refresh_home_counts_cache
CREATE OR REPLACE FUNCTION refresh_home_counts_cache()
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path = public AS $$
DECLARE v_state text; v_count bigint;
BEGIN
  FOR v_state IN SELECT DISTINCT state FROM locations_cache LOOP
    EXECUTE format('SELECT count(*) FROM %I', v_state) INTO v_count;
    INSERT INTO home_counts_cache (source, listing_count, refreshed_at) VALUES (v_state, v_count, now())
    ON CONFLICT (source) DO UPDATE SET listing_count = EXCLUDED.listing_count, refreshed_at = EXCLUDED.refreshed_at;
  END LOOP;
END;
$$;
REVOKE ALL ON FUNCTION refresh_home_counts_cache() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION refresh_home_counts_cache() TO service_role;

-- 12. ensure_state_index
CREATE OR REPLACE FUNCTION ensure_state_index(p_state text)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_state text; v_table_exists boolean; v_index_name text;
BEGIN
  v_state := upper(trim(p_state));
  SELECT EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema='public' AND table_name=v_state) INTO v_table_exists;
  IF NOT v_table_exists THEN RETURN; END IF;
  v_index_name := 'idx_' || lower(v_state) || '_location_oid';
  EXECUTE format('CREATE INDEX IF NOT EXISTS %I ON %I ("State", "County", "Post_City", "OID_")', v_index_name, v_state);
END;
$$;
GRANT EXECUTE ON FUNCTION ensure_state_index(text) TO service_role;

-- 13. setup_state
CREATE OR REPLACE FUNCTION setup_state(
  p_state text, p_state_full text DEFAULT NULL, p_listings text DEFAULT NULL, p_url text DEFAULT NULL
)
RETURNS TABLE (step text, status text, detail text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $func$
DECLARE
  v_state text := upper(trim(p_state));
  v_table_exists boolean; v_col_exists boolean;
  v_count bigint; v_row_count bigint; v_state_full text; v_url text;
BEGIN
  SELECT EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema='public' AND table_name=v_state) INTO v_table_exists;
  IF NOT v_table_exists THEN
    step := '1_verify_table'; status := 'FAILED';
    detail := 'No table named "' || v_state || '" found.';
    RETURN NEXT; RETURN;
  END IF;
  step := '1_verify_table'; status := 'OK'; detail := 'Table "' || v_state || '" exists.'; RETURN NEXT;
  SELECT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name=v_state AND column_name='OID_') INTO v_col_exists;
  IF NOT v_col_exists THEN
    step := '2_verify_columns'; status := 'FAILED';
    detail := 'Missing column "OID_".';
    RETURN NEXT; RETURN;
  END IF;
  step := '2_verify_columns'; status := 'OK'; detail := 'Required columns present.'; RETURN NEXT;
  BEGIN
    PERFORM ensure_state_index(v_state);
    step := '3_create_index'; status := 'OK';
    detail := 'Composite index created.'; RETURN NEXT;
  EXCEPTION WHEN OTHERS THEN
    step := '3_create_index'; status := 'WARNING';
    detail := 'Index creation skipped: ' || SQLERRM; RETURN NEXT;
  END;
  PERFORM refresh_locations_cache(v_state);
  SELECT COALESCE(SUM(listing_count), 0) INTO v_count FROM locations_cache WHERE state = v_state;
  step := '4_refresh_cache'; status := 'OK';
  detail := v_count::text || ' listings cached for ' || v_state || '.'; RETURN NEXT;
  IF p_listings IS NULL THEN EXECUTE format('SELECT count(*) FROM %I', v_state) INTO v_row_count;
  ELSE v_row_count := p_listings::bigint; END IF;
  v_state_full := COALESCE(p_state_full, CASE v_state
    WHEN 'NC' THEN 'North Carolina' WHEN 'AL' THEN 'Alabama' WHEN 'AK' THEN 'Alaska' WHEN 'AZ' THEN 'Arizona'
    WHEN 'AR' THEN 'Arkansas' WHEN 'CA' THEN 'California' WHEN 'CO' THEN 'Colorado' WHEN 'CT' THEN 'Connecticut'
    WHEN 'DE' THEN 'Delaware' WHEN 'FL' THEN 'Florida' WHEN 'GA' THEN 'Georgia' WHEN 'HI' THEN 'Hawaii'
    WHEN 'ID' THEN 'Idaho' WHEN 'IL' THEN 'Illinois' WHEN 'IN' THEN 'Indiana' WHEN 'IA' THEN 'Iowa'
    WHEN 'KS' THEN 'Kansas' WHEN 'KY' THEN 'Kentucky' WHEN 'LA' THEN 'Louisiana' WHEN 'ME' THEN 'Maine'
    WHEN 'MD' THEN 'Maryland' WHEN 'MA' THEN 'Massachusetts' WHEN 'MI' THEN 'Michigan' WHEN 'MN' THEN 'Minnesota'
    WHEN 'MS' THEN 'Mississippi' WHEN 'MO' THEN 'Missouri' WHEN 'MT' THEN 'Montana' WHEN 'NE' THEN 'Nebraska'
    WHEN 'NV' THEN 'Nevada' WHEN 'NH' THEN 'New Hampshire' WHEN 'NJ' THEN 'New Jersey' WHEN 'NM' THEN 'New Mexico'
    WHEN 'NY' THEN 'New York' WHEN 'ND' THEN 'North Dakota' WHEN 'OH' THEN 'Ohio' WHEN 'OK' THEN 'Oklahoma'
    WHEN 'OR' THEN 'Oregon' WHEN 'PA' THEN 'Pennsylvania' WHEN 'RI' THEN 'Rhode Island' WHEN 'SC' THEN 'South Carolina'
    WHEN 'SD' THEN 'South Dakota' WHEN 'TN' THEN 'Tennessee' WHEN 'TX' THEN 'Texas' WHEN 'UT' THEN 'Utah'
    WHEN 'VT' THEN 'Vermont' WHEN 'VA' THEN 'Virginia' WHEN 'WA' THEN 'Washington' WHEN 'WV' THEN 'West Virginia'
    WHEN 'WI' THEN 'Wisconsin' WHEN 'WY' THEN 'Wyoming' ELSE v_state END);
  v_url := COALESCE(p_url, lower(v_state) || '.homeofday.com');
  INSERT INTO state_listing_urls (state, state_full, listings, url)
  VALUES (v_state, v_state_full, v_row_count::text, v_url)
  ON CONFLICT (state) DO UPDATE SET state_full = EXCLUDED.state_full, listings = EXCLUDED.listings, url = EXCLUDED.url;
  step := '5_state_listing_url'; status := 'OK';
  detail := 'state_listing_urls updated: ' || v_state || ' | ' || v_state_full || ' | ' || v_row_count::text || ' listings | ' || v_url; RETURN NEXT;
  step := '6_summary'; status := 'DONE';
  detail := 'State ' || v_state || ' is ready.'; RETURN NEXT;
END;
$func$;
GRANT EXECUTE ON FUNCTION setup_state(text, text, text, text) TO anon, authenticated;

NOTIFY pgrst, 'reload schema';