/*
# Replace search_homes with indexed search

1. Purpose
- Adds a five-argument search_homes overload that supports optional latitude/longitude proximity ranking.
- Uses the existing pg_trgm indexes on city, county, and street-name columns instead of the previous random-offset location scan.
- Preserves the public search result shape and leaves the existing three-argument function available as a compatibility fallback.

2. Search behavior
- ZIP queries use the Zip_Code btree index.
- City and county prefix queries use their trigram indexes.
- Street queries use the StNam_Full trigram similarity operator and rank by similarity.
- Address geocoding results use a latitude/longitude bounding box and distance ordering.

3. Security
- The function is SECURITY DEFINER with a fixed public search_path.
- Execution is granted only to anon and authenticated roles, matching the public no-sign-in app.
- The function is read-only and does not change existing tables or rows.
*/

CREATE OR REPLACE FUNCTION public.search_homes(
  p_term text DEFAULT NULL,
  p_state text DEFAULT NULL,
  p_limit integer DEFAULT 12,
  p_lat double precision DEFAULT NULL,
  p_lon double precision DEFAULT NULL
)
RETURNS TABLE (
  id text,
  date text,
  content text,
  county text,
  state text,
  county_name text,
  image_url text,
  image_url2 text,
  image_url3 text,
  listing_url text,
  created_at text,
  source text,
  latitude double precision,
  longitude double precision
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_state text := upper(trim(COALESCE(p_state, '')));
  v_term text := lower(trim(COALESCE(p_term, '')));
  v_zip bigint;
  v_is_zip boolean := false;
  v_has_coordinates boolean := p_lat IS NOT NULL AND p_lon IS NOT NULL;
  v_table_exists boolean;
  v_rows integer;
  v_limit integer := greatest(1, least(COALESCE(p_limit, 12), 50));
BEGIN
  PERFORM set_config('statement_timeout', '45000', false);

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
  END IF;

  IF v_has_coordinates THEN
    RETURN QUERY EXECUTE format(
      'SELECT "OID_"::text,
              to_char(now() AT TIME ZONE ''America/New_York'', ''YYYY-MM-DD''),
              concat_ws('', '', concat_ws('' '', "AddNo_Full"::text, "StNam_Full"), "Post_City", concat_ws('' '', "State", "Zip_Code"::text)),
              COALESCE("Post_City", ''''), COALESCE("State", ''''), COALESCE("County", ''''),
              NULL::text, NULL::text, NULL::text, NULL::text,
              to_char(now(), ''YYYY-MM-DD"T"HH24:MI:SS''), ''homes1'',
              "Latitude", "Longitude"
       FROM public.%I
       WHERE "Latitude" IS NOT NULL
         AND "Longitude" IS NOT NULL
         AND "Latitude" BETWEEN $1 - 0.1 AND $1 + 0.1
         AND "Longitude" BETWEEN $2 - 0.1 AND $2 + 0.1
       ORDER BY (("Latitude" - $1) ^ 2 + ("Longitude" - $2) ^ 2)
       LIMIT $3',
      v_state
    ) USING p_lat, p_lon, v_limit;

    GET DIAGNOSTICS v_rows = ROW_COUNT;
    IF v_rows > 0 THEN
      RETURN;
    END IF;
  END IF;

  IF v_is_zip THEN
    RETURN QUERY EXECUTE format(
      'SELECT "OID_"::text,
              to_char(now() AT TIME ZONE ''America/New_York'', ''YYYY-MM-DD''),
              concat_ws('', '', concat_ws('' '', "AddNo_Full"::text, "StNam_Full"), "Post_City", concat_ws('' '', "State", "Zip_Code"::text)),
              COALESCE("Post_City", ''''), COALESCE("State", ''''), COALESCE("County", ''''),
              NULL::text, NULL::text, NULL::text, NULL::text,
              to_char(now(), ''YYYY-MM-DD"T"HH24:MI:SS''), ''homes1'',
              "Latitude", "Longitude"
       FROM public.%I
       WHERE "Zip_Code" = $1
         AND "Latitude" IS NOT NULL
         AND "Longitude" IS NOT NULL
       ORDER BY "OID_"
       LIMIT $2',
      v_state
    ) USING v_zip, v_limit;

    GET DIAGNOSTICS v_rows = ROW_COUNT;
    IF v_rows > 0 THEN
      RETURN;
    END IF;
  END IF;

  RETURN QUERY EXECUTE format(
    'SELECT "OID_"::text,
            to_char(now() AT TIME ZONE ''America/New_York'', ''YYYY-MM-DD''),
            concat_ws('', '', concat_ws('' '', "AddNo_Full"::text, "StNam_Full"), "Post_City", concat_ws('' '', "State", "Zip_Code"::text)),
            COALESCE("Post_City", ''''), COALESCE("State", ''''), COALESCE("County", ''''),
            NULL::text, NULL::text, NULL::text, NULL::text,
            to_char(now(), ''YYYY-MM-DD"T"HH24:MI:SS''), ''homes1'',
            "Latitude", "Longitude"
     FROM public.%I
     WHERE "Post_City" ILIKE $1 || ''%%''
       AND "Latitude" IS NOT NULL
       AND "Longitude" IS NOT NULL
     ORDER BY "OID_"
     LIMIT $2',
    v_state
  ) USING v_term, v_limit;

  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows > 0 THEN
    RETURN;
  END IF;

  RETURN QUERY EXECUTE format(
    'SELECT "OID_"::text,
            to_char(now() AT TIME ZONE ''America/New_York'', ''YYYY-MM-DD''),
            concat_ws('', '', concat_ws('' '', "AddNo_Full"::text, "StNam_Full"), "Post_City", concat_ws('' '', "State", "Zip_Code"::text)),
            COALESCE("Post_City", ''''), COALESCE("State", ''''), COALESCE("County", ''''),
            NULL::text, NULL::text, NULL::text, NULL::text,
            to_char(now(), ''YYYY-MM-DD"T"HH24:MI:SS''), ''homes1'',
            "Latitude", "Longitude"
     FROM public.%I
     WHERE "County" ILIKE $1 || ''%%''
       AND "Latitude" IS NOT NULL
       AND "Longitude" IS NOT NULL
     ORDER BY "OID_"
     LIMIT $2',
    v_state
  ) USING v_term, v_limit;

  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows > 0 THEN
    RETURN;
  END IF;

  RETURN QUERY EXECUTE format(
    'SELECT "OID_"::text,
            to_char(now() AT TIME ZONE ''America/New_York'', ''YYYY-MM-DD''),
            concat_ws('', '', concat_ws('' '', "AddNo_Full"::text, "StNam_Full"), "Post_City", concat_ws('' '', "State", "Zip_Code"::text)),
            COALESCE("Post_City", ''''), COALESCE("State", ''''), COALESCE("County", ''''),
            NULL::text, NULL::text, NULL::text, NULL::text,
            to_char(now(), ''YYYY-MM-DD"T"HH24:MI:SS''), ''homes1'',
            "Latitude", "Longitude"
     FROM public.%I
     WHERE "StNam_Full" %% $1
       AND "Latitude" IS NOT NULL
       AND "Longitude" IS NOT NULL
     ORDER BY similarity("StNam_Full", $1) DESC, "OID_"
     LIMIT $2',
    v_state
  ) USING v_term, v_limit;
END;
$function$;

GRANT EXECUTE ON FUNCTION public.search_homes(text, text, integer, double precision, double precision) TO anon, authenticated;
NOTIFY pgrst, 'reload schema';