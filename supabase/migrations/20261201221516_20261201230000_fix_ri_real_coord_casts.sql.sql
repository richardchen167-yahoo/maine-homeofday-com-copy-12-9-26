/*
# Fix coordinate casts in get_random_home, get_neighbor_home, search_homes for RI

1. Purpose
   The RI table stores latitude/longitude as real (float4). The functions'
   RETURN QUERY projections emitted the raw column, whose type (real) does
   not match the declared double precision return columns, so every call
   failed with 42804 "structure of query does not match function result
   type". This adds explicit ::double precision casts in the dynamic SQL.
2. Modified functions
   - get_random_home, get_neighbor_home, search_homes: only change is
     "latitude" -> "latitude"::double precision and
     "longitude" -> "longitude"::double precision in the RETURN QUERY
     EXECUTE projections. Logic unchanged.
3. Notes
   - Idempotent CREATE OR REPLACE; grants unchanged.
*/

CREATE OR REPLACE FUNCTION get_random_home(
  p_date text DEFAULT NULL,
  p_state text DEFAULT NULL,
  p_county_name text DEFAULT NULL,
  p_city text DEFAULT NULL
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
  v_state text;
  v_county text;
  v_city text;
  v_min_oid bigint;
  v_max_oid bigint;
  v_target_oid bigint;
  v_table_exists boolean;
  v_has_city boolean := false;
  v_date text;
BEGIN
  v_date := COALESCE(p_date, to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD'));
  v_state := upper(trim(p_state));
  v_county := NULLIF(trim(p_county_name), '');
  v_city := NULLIF(trim(p_city), '');

  IF v_state IS NULL THEN
    SELECT lc.state INTO v_state
    FROM public.locations_cache lc
    ORDER BY lc.listing_count * random() DESC
    LIMIT 1;
  END IF;
  IF v_state IS NULL THEN RETURN; END IF;

  SELECT EXISTS (
    SELECT 1 FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name = v_state
  ) INTO v_table_exists;
  IF NOT v_table_exists THEN RETURN; END IF;

  IF v_county IS NULL THEN
    SELECT lc.county_name INTO v_county
    FROM public.locations_cache lc
    WHERE lc.state = v_state
    ORDER BY lc.listing_count * random() DESC
    LIMIT 1;
  END IF;
  IF v_county IS NULL THEN RETURN; END IF;

  IF v_city IS NOT NULL AND lower(v_city) NOT IN ('not stated', 'unknown', 'n/a') THEN
    EXECUTE format(
      'SELECT EXISTS (SELECT 1 FROM %I WHERE "source_county" LIKE $1 || ''%%'' AND "city" IS NOT NULL AND lower(trim("city")) NOT IN ('''', ''not stated'', ''unknown'', ''n/a''))',
      v_state
    ) INTO v_has_city USING v_county;
    IF NOT v_has_city THEN v_city := NULL; END IF;
  ELSE
    v_city := NULL;
  END IF;

  EXECUTE format(
    'SELECT MIN("id"), MAX("id") FROM %I WHERE "source_county" LIKE $1 || ''%%'' AND ($2::text IS NULL OR "city" LIKE $2 || ''%%'') AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL',
    v_state
  ) INTO v_min_oid, v_max_oid USING v_county, v_city;

  IF v_min_oid IS NULL OR v_max_oid IS NULL THEN RETURN; END IF;
  v_target_oid := v_min_oid + floor(random() * (v_max_oid - v_min_oid + 1))::bigint;

  RETURN QUERY EXECUTE format(
    'SELECT
      "id"::text,
      $1::text,
      concat(COALESCE("number"::text, $5), $6, COALESCE("street", $5), $7, COALESCE("city", $5), $7, $2::text, $6, COALESCE("postcode"::text, $5)),
      COALESCE("city", $5),
      $2::text,
      COALESCE("source_county", $5),
      NULL::text,
      NULL::text,
      NULL::text,
      NULL::text,
      to_char(now(), $8::text),
      $9::text,
      "latitude"::double precision,
      "longitude"::double precision
    FROM %I
    WHERE "source_county" LIKE $2 || ''%%''
      AND ($3::text IS NULL OR "city" LIKE $3 || ''%%'')
      AND "latitude" IS NOT NULL
      AND "longitude" IS NOT NULL
      AND "id" >= $4
    ORDER BY "id"
    LIMIT 1',
    v_state
  ) USING v_date, v_county, v_city, v_target_oid, '', ' ', ', ', 'YYYY-MM-DD"T"HH24:MI:SS', 'homes1';
END;
$function$;

GRANT EXECUTE ON FUNCTION get_random_home(text, text, text, text) TO anon, authenticated;

CREATE OR REPLACE FUNCTION get_neighbor_home(
  p_state text DEFAULT NULL,
  p_county_name text DEFAULT NULL,
  p_city text DEFAULT NULL,
  p_current_oid text DEFAULT NULL,
  p_direction integer DEFAULT 1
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
  v_state text := upper(trim(p_state));
  v_county text := NULLIF(trim(p_county_name), '');
  v_city text := NULLIF(trim(p_city), '');
  v_oid bigint;
  v_date text;
  v_table_exists boolean;
  v_has_city boolean := false;
BEGIN
  v_date := to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD');
  IF v_state IS NULL THEN RETURN; END IF;

  SELECT EXISTS (
    SELECT 1 FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name = v_state
  ) INTO v_table_exists;
  IF NOT v_table_exists THEN RETURN; END IF;

  IF v_city IS NOT NULL AND lower(v_city) NOT IN ('not stated', 'unknown', 'n/a') THEN
    EXECUTE format(
      'SELECT EXISTS (SELECT 1 FROM %I WHERE "source_county" LIKE $1 || ''%%'' AND "city" IS NOT NULL AND lower(trim("city")) NOT IN ('''', ''not stated'', ''unknown'', ''n/a''))',
      v_state
    ) INTO v_has_city USING v_county;
    IF NOT v_has_city THEN v_city := NULL; END IF;
  ELSE
    v_city := NULL;
  END IF;

  IF p_current_oid IS NOT NULL AND p_current_oid ~ '^[0-9]+$' THEN
    v_oid := p_current_oid::bigint;
  END IF;

  IF p_direction >= 0 THEN
    RETURN QUERY EXECUTE format(
      'SELECT "id"::text, $1::text,
       concat(COALESCE("number"::text, $5), $6, COALESCE("street", $5), $7, COALESCE("city", $5), $7, $2::text, $6, COALESCE("postcode"::text, $5)),
       COALESCE("city", $5), $2::text, COALESCE("source_county", $5),
       NULL::text, NULL::text, NULL::text, NULL::text,
       to_char(now(), $8::text), $9::text,
       "latitude"::double precision, "longitude"::double precision
       FROM %I
       WHERE "source_county" LIKE $2 || ''%%''
         AND ($3::text IS NULL OR "city" LIKE $3 || ''%%'')
         AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
         AND ($4::bigint IS NULL OR "id" > $4::bigint)
       ORDER BY "id" LIMIT 1', v_state
    ) USING v_date, v_county, v_city, v_oid, '', ' ', ', ', 'YYYY-MM-DD"T"HH24:MI:SS', 'homes1';
  ELSE
    RETURN QUERY EXECUTE format(
      'SELECT "id"::text, $1::text,
       concat(COALESCE("number"::text, $5), $6, COALESCE("street", $5), $7, COALESCE("city", $5), $7, $2::text, $6, COALESCE("postcode"::text, $5)),
       COALESCE("city", $5), $2::text, COALESCE("source_county", $5),
       NULL::text, NULL::text, NULL::text, NULL::text,
       to_char(now(), $8::text), $9::text,
       "latitude"::double precision, "longitude"::double precision
       FROM %I
       WHERE "source_county" LIKE $2 || ''%%''
         AND ($3::text IS NULL OR "city" LIKE $3 || ''%%'')
         AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
         AND ($4::bigint IS NULL OR "id" < $4::bigint)
       ORDER BY "id" DESC LIMIT 1', v_state
    ) USING v_date, v_county, v_city, v_oid, '', ' ', ', ', 'YYYY-MM-DD"T"HH24:MI:SS', 'homes1';
  END IF;
END;
$function$;

GRANT EXECUTE ON FUNCTION get_neighbor_home(text, text, text, text, integer) TO anon, authenticated;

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
              "latitude"::double precision, "longitude"::double precision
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
              "latitude"::double precision, "longitude"::double precision
       FROM public.%I
       WHERE "number" = $1
         AND "street" ILIKE ''%%'' || $2 || ''%%''
         AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
       ORDER BY similarity("street", $2) DESC, "id"
       LIMIT $3', v_state
    ) USING v_address_number, v_street_term, v_limit;
    -- For numbered addresses, do NOT fall through to city/county/street text search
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
              "latitude"::double precision, "longitude"::double precision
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
            "latitude"::double precision, "longitude"::double precision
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
            "latitude"::double precision, "longitude"::double precision
     FROM public.%I
     WHERE "source_county" ILIKE $1 || ''%%''
       AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
     ORDER BY "id" LIMIT $2', v_state
  ) USING v_term, v_limit;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows > 0 THEN RETURN; END IF;

  -- 6. Street name (trigram) search — only for non-numbered terms
  RETURN QUERY EXECUTE format(
    'SELECT "id"::text,
            to_char(now() AT TIME ZONE ''America/New_York'', ''YYYY-MM-DD''),
            concat_ws('', '', "number"::text, "street"), "city", concat_ws('' '', '%s', "postcode"::text),
            COALESCE("city", ''''), $2::text, COALESCE("source_county", ''''),
            NULL::text, NULL::text, NULL::text, NULL::text,
            to_char(now(), ''YYYY-MM-DD"T"HH24:MI:SS''), ''homes1'',
            "latitude"::double precision, "longitude"::double precision
     FROM public.%I
     WHERE "street" %% $1
       AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
     ORDER BY similarity("street", $1) DESC, "id"
     LIMIT $2', v_state
  ) USING v_term, v_limit;
END;
$function$;

GRANT EXECUTE ON FUNCTION search_homes(text, text, integer, double precision, double precision) TO anon, authenticated;
