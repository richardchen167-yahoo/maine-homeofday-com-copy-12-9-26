/*
# Rewrite search_homes with clean dollar-quoted dynamic SQL

1. Purpose
   The search_homes function from the turnkey script mixes single-quote
   escaping with format() specifiers inside its dynamic SQL, which shifts
   the quote alignment at runtime and fails with 'type "s" does not exist'.
   This rewrite keeps identical search behavior (proximity, numbered
   address, ZIP, city, county, trigram street) but writes every dynamic
   statement as a dollar-quoted $q$ string so no quote escaping is needed.
2. Modified functions
   - search_homes(text, text, integer, double precision, double precision):
     same signature, same search order and fallbacks, same 45s timeout,
     same coordinate casts as the 2026-12-01 fix.
3. Security
   - Unchanged: SECURITY DEFINER, EXECUTE to anon + authenticated.
*/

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

  -- 1. Coordinates provided: proximity search first
  IF v_has_coordinates THEN
    RETURN QUERY EXECUTE format(
      $q$SELECT "id"::text,
              to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD'),
              concat_ws(', ', "number"::text, "street"), "city",
              concat('RI ', "postcode"::text),
              COALESCE("city", ''), $2::text, COALESCE("source_county", ''),
              NULL::text, NULL::text, NULL::text, NULL::text,
              to_char(now(), 'YYYY-MM-DD"T"HH24:MI:SS'), 'homes1',
              "latitude"::double precision, "longitude"::double precision
       FROM public.%I
       WHERE "latitude" IS NOT NULL AND "longitude" IS NOT NULL
         AND "latitude" BETWEEN $1 - 0.1 AND $1 + 0.1
         AND "longitude" BETWEEN $2 - 0.1 AND $2 + 0.1
       ORDER BY (("latitude" - $1) ^ 2 + ("longitude" - $2) ^ 2)
       LIMIT $3$q$, v_state
    ) USING p_lat, p_lon, v_limit;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    IF v_rows > 0 THEN RETURN; END IF;
  END IF;

  -- 2. Numbered address: number + street ONLY, no fallback
  IF v_is_address THEN
    RETURN QUERY EXECUTE format(
      $q$SELECT "id"::text,
              to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD'),
              concat_ws(', ', "number"::text, "street"), "city",
              concat('RI ', "postcode"::text),
              COALESCE("city", ''), $2::text, COALESCE("source_county", ''),
              NULL::text, NULL::text, NULL::text, NULL::text,
              to_char(now(), 'YYYY-MM-DD"T"HH24:MI:SS'), 'homes1',
              "latitude"::double precision, "longitude"::double precision
       FROM public.%I
       WHERE "number" = $1
         AND "street" ILIKE '%' || $2 || '%'
         AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
       ORDER BY similarity("street", $2) DESC, "id"
       LIMIT $3$q$, v_state
    ) USING v_address_number, v_street_term, v_limit;
    RETURN;
  END IF;

  -- 3. ZIP code search
  IF v_is_zip THEN
    RETURN QUERY EXECUTE format(
      $q$SELECT "id"::text,
              to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD'),
              concat_ws(', ', "number"::text, "street"), "city",
              concat('RI ', "postcode"::text),
              COALESCE("city", ''), $2::text, COALESCE("source_county", ''),
              NULL::text, NULL::text, NULL::text, NULL::text,
              to_char(now(), 'YYYY-MM-DD"T"HH24:MI:SS'), 'homes1',
              "latitude"::double precision, "longitude"::double precision
       FROM public.%I
       WHERE "postcode" = $1 AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
       ORDER BY "id" LIMIT $2$q$, v_state
    ) USING v_zip, v_limit;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    IF v_rows > 0 THEN RETURN; END IF;
  END IF;

  -- 4. City name search
  RETURN QUERY EXECUTE format(
    $q$SELECT "id"::text,
            to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD'),
            concat_ws(', ', "number"::text, "street"), "city",
            concat('RI ', "postcode"::text),
            COALESCE("city", ''), $2::text, COALESCE("source_county", ''),
            NULL::text, NULL::text, NULL::text, NULL::text,
            to_char(now(), 'YYYY-MM-DD"T"HH24:MI:SS'), 'homes1',
            "latitude"::double precision, "longitude"::double precision
     FROM public.%I
     WHERE "city" ILIKE $1 || '%'
       AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
     ORDER BY "id" LIMIT $2$q$, v_state
  ) USING v_term, v_limit;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows > 0 THEN RETURN; END IF;

  -- 5. County name search
  RETURN QUERY EXECUTE format(
    $q$SELECT "id"::text,
            to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD'),
            concat_ws(', ', "number"::text, "street"), "city",
            concat('RI ', "postcode"::text),
            COALESCE("city", ''), $2::text, COALESCE("source_county", ''),
            NULL::text, NULL::text, NULL::text, NULL::text,
            to_char(now(), 'YYYY-MM-DD"T"HH24:MI:SS'), 'homes1',
            "latitude"::double precision, "longitude"::double precision
     FROM public.%I
     WHERE "source_county" ILIKE $1 || '%'
       AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
     ORDER BY "id" LIMIT $2$q$, v_state
  ) USING v_term, v_limit;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows > 0 THEN RETURN; END IF;

  -- 6. Street name (trigram) search
  RETURN QUERY EXECUTE format(
    $q$SELECT "id"::text,
            to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD'),
            concat_ws(', ', "number"::text, "street"), "city",
            concat('RI ', "postcode"::text),
            COALESCE("city", ''), $2::text, COALESCE("source_county", ''),
            NULL::text, NULL::text, NULL::text, NULL::text,
            to_char(now(), 'YYYY-MM-DD"T"HH24:MI:SS'), 'homes1',
            "latitude"::double precision, "longitude"::double precision
     FROM public.%I
     WHERE "street" % $1
       AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
     ORDER BY similarity("street", $1) DESC, "id"
     LIMIT $2$q$, v_state
  ) USING v_term, v_limit;
END;
$function$;

GRANT EXECUTE ON FUNCTION search_homes(text, text, integer, double precision, double precision) TO anon, authenticated;
