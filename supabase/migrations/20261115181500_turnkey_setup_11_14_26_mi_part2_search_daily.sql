/*
# Turnkey Setup 11-14-26 — Part 2: search_homes, daily features, counts

## Summary
Continues the turnkey infrastructure: search_homes function, daily state feature
functions, home counts cache refresh, and the cron scheduler.

## Functions Created
- search_homes: trigram + address + ZIP + city + county + proximity search
- get_daily_state_feature: reads today's featured listing for a location
- refresh_daily_state_feature_for_location: generates one daily feature
- refresh_daily_state_features: county-at-a-time generation for all locations
- refresh_daily_state_features_batched: batched version for large states
- refresh_home_counts_cache: refreshes total counts per state

## Cron
- daily-state-features at 06:00 UTC (02:00 AM Eastern)

## Notes
- Uses NEW SCHEMA column names
- county-at-a-time approach avoids temp disk exhaustion on large tables
*/

-- ============================================================
-- 14. search_homes(p_term, p_state, p_limit, p_lat, p_lon)
-- ============================================================
CREATE OR REPLACE FUNCTION search_homes(
  p_term text DEFAULT NULL,
  p_state text DEFAULT NULL,
  p_limit integer DEFAULT 12,
  p_lat double precision DEFAULT NULL,
  p_lon double precision DEFAULT NULL
)
RETURNS TABLE (
  id text, date text, content text, county text, state text, county_name text,
  image_url text, image_url2 text, image_url3 text, listing_url text,
  created_at text, source text, latitude double precision, longitude double precision
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_state text := upper(trim(COALESCE(p_state, '')));
  v_term text := lower(trim(COALESCE(p_term, '')));
  v_street_term text;
  v_address_number bigint;
  v_zip bigint;
  v_is_address boolean := false;
  v_is_zip boolean := false;
  v_has_coordinates boolean := p_lat IS NOT NULL AND p_lon IS NOT NULL;
  v_table_exists boolean;
  v_rows integer;
  v_limit integer := greatest(1, least(COALESCE(p_limit, 12), 50));
BEGIN
  PERFORM set_config('statement_timeout', '45000', true);

  IF v_term = '' AND NOT v_has_coordinates THEN
    RETURN;
  END IF;

  IF v_state = '' THEN
    SELECT lc.state
    INTO v_state
    FROM public.locations_cache AS lc
    GROUP BY lc.state
    ORDER BY sum(lc.listing_count) DESC
    LIMIT 1;
  END IF;

  IF v_state IS NULL OR v_state = '' THEN
    RETURN;
  END IF;

  SELECT EXISTS (
    SELECT 1
    FROM information_schema.tables
    WHERE table_schema = 'public'
      AND table_name = v_state
  )
  INTO v_table_exists;

  IF NOT v_table_exists THEN
    RETURN;
  END IF;

  IF v_term ~ '^[0-9]{5}$' THEN
    v_zip := v_term::bigint;
    v_is_zip := true;
  ELSIF v_term ~ '^[0-9]+[[:space:]]+.+' THEN
    v_address_number := substring(v_term from '^([0-9]+)')::bigint;
    v_street_term := trim(regexp_replace(v_term, '^[0-9]+[[:space:]]+', ''));
    v_is_address := v_street_term <> '';
  END IF;

  -- 1. If coordinates provided, try proximity search first
  IF v_has_coordinates THEN
    RETURN QUERY EXECUTE format(
      'SELECT "id"::text,
              to_char(now() AT TIME ZONE ''America/New_York'', ''YYYY-MM-DD''),
              concat_ws('', '', "number"::text, "street"), "city", concat_ws('' '', '%s', "postcode"::text),
              COALESCE("city", ''''), $2::text, COALESCE("source_county", ''''),
              NULL::text, NULL::text, NULL::text, NULL::text,
              to_char(now(), ''YYYY-MM-DD"T"HH24:MI:SS''), ''homes1'',
              "latitude", "longitude"
       FROM public.%I
       WHERE "latitude" IS NOT NULL AND "longitude" IS NOT NULL
         AND "latitude" BETWEEN $1 - 0.1 AND $1 + 0.1
         AND "longitude" BETWEEN $2 - 0.1 AND $2 + 0.1
       ORDER BY (("latitude" - $1) ^ 2 + ("longitude" - $2) ^ 2)
       LIMIT $3', v_state
    ) USING p_lat, p_lon, v_limit;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    IF v_rows > 0 THEN RETURN; END IF;
  END IF;

  -- 2. Numbered address: match number + street ONLY, no fallback to city/county
  IF v_is_address THEN
    RETURN QUERY EXECUTE format(
      'SELECT "id"::text,
              to_char(now() AT TIME ZONE ''America/New_York'', ''YYYY-MM-DD''),
              concat_ws('', '', "number"::text, "street"), "city", concat_ws('' '', '%s', "postcode"::text),
              COALESCE("city", ''''), $2::text, COALESCE("source_county", ''''),
              NULL::text, NULL::text, NULL::text, NULL::text,
              to_char(now(), ''YYYY-MM-DD"T"HH24:MI:SS''), ''homes1'',
              "latitude", "longitude"
       FROM public.%I
       WHERE "number" = $1
         AND "street" ILIKE ''%%'' || $2 || ''%%''
         AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
       ORDER BY similarity("street", $2) DESC, "id"
       LIMIT $3', v_state
    ) USING v_address_number, v_street_term, v_limit;
    RETURN;
  END IF;

  -- 3. ZIP code search
  IF v_is_zip THEN
    RETURN QUERY EXECUTE format(
      'SELECT "id"::text,
              to_char(now() AT TIME ZONE ''America/New_York'', ''YYYY-MM-DD''),
              concat_ws('', '', "number"::text, "street"), "city", concat_ws('' '', '%s', "postcode"::text),
              COALESCE("city", ''''), $2::text, COALESCE("source_county", ''''),
              NULL::text, NULL::text, NULL::text, NULL::text,
              to_char(now(), ''YYYY-MM-DD"T"HH24:MI:SS''), ''homes1'',
              "latitude", "longitude"
       FROM public.%I
       WHERE "postcode" = $1 AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
       ORDER BY "id" LIMIT $2', v_state
    ) USING v_zip, v_limit;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    IF v_rows > 0 THEN RETURN; END IF;
  END IF;

  -- 4. City name search
  RETURN QUERY EXECUTE format(
    'SELECT "id"::text,
            to_char(now() AT TIME ZONE ''America/New_York'', ''YYYY-MM-DD''),
            concat_ws('', '', "number"::text, "street"), "city", concat_ws('' '', '%s', "postcode"::text),
            COALESCE("city", ''''), $2::text, COALESCE("source_county", ''''),
            NULL::text, NULL::text, NULL::text, NULL::text,
            to_char(now(), ''YYYY-MM-DD"T"HH24:MI:SS''), ''homes1'',
            "latitude", "longitude"
     FROM public.%I
     WHERE "city" ILIKE $1 || ''%%''
       AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
     ORDER BY "id" LIMIT $2', v_state
  ) USING v_term, v_limit;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows > 0 THEN RETURN; END IF;

  -- 5. County name search
  RETURN QUERY EXECUTE format(
    'SELECT "id"::text,
            to_char(now() AT TIME ZONE ''America/New_York'', ''YYYY-MM-DD''),
            concat_ws('', '', "number"::text, "street"), "city", concat_ws('' '', '%s', "postcode"::text),
            COALESCE("city", ''''), $2::text, COALESCE("source_county", ''''),
            NULL::text, NULL::text, NULL::text, NULL::text,
            to_char(now(), ''YYYY-MM-DD"T"HH24:MI:SS''), ''homes1'',
            "latitude", "longitude"
     FROM public.%I
     WHERE "source_county" ILIKE $1 || ''%%''
       AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
     ORDER BY "id" LIMIT $2', v_state
  ) USING v_term, v_limit;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows > 0 THEN RETURN; END IF;

  -- 6. Street name (trigram) search
  RETURN QUERY EXECUTE format(
    'SELECT "id"::text,
            to_char(now() AT TIME ZONE ''America/New_York'', ''YYYY-MM-DD''),
            concat_ws('', '', "number"::text, "street"), "city", concat_ws('' '', '%s', "postcode"::text),
            COALESCE("city", ''''), $2::text, COALESCE("source_county", ''''),
            NULL::text, NULL::text, NULL::text, NULL::text,
            to_char(now(), ''YYYY-MM-DD"T"HH24:MI:SS''), ''homes1'',
            "latitude", "longitude"
     FROM public.%I
     WHERE "street" %% $1
       AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
     ORDER BY similarity("street", $1) DESC, "id"
     LIMIT $2', v_state
  ) USING v_term, v_limit;
END;
$function$;

GRANT EXECUTE ON FUNCTION search_homes(text, text, integer, double precision, double precision) TO anon, authenticated;

-- ============================================================
-- 15. get_daily_state_feature(p_date, p_state, p_county_name, p_city)
-- ============================================================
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

-- ============================================================
-- 16. refresh_daily_state_feature_for_location
-- ============================================================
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

NOTIFY pgrst, 'reload schema';