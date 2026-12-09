/*
# Restore state-agnostic listing search

1. Search behavior
- Restores the RPC used by the browser for address, ZIP, city, county, street, and coordinate searches.
- Uses the selected two-letter state table dynamically.
- Numbered addresses match the house number and street fields before any coordinate fallback.
2. Output contract
- Preserves the 15-column shape expected by the existing search and result display.
- Image and listing fields remain null because NY stores coordinates rather than street-view columns.
3. Safety
- Uses a fixed public search path and validates the selected state table before dynamic SQL.
- Limits all result sets to 50 rows.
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
  v_street text;
  v_number bigint;
  v_zip bigint;
  v_limit integer := greatest(1, least(COALESCE(p_limit, 12), 50));
  v_rows integer;
  v_exists boolean;
BEGIN
  IF v_state = '' THEN
    SELECT lc.state INTO v_state
    FROM public.locations_cache lc
    GROUP BY lc.state
    ORDER BY SUM(lc.listing_count) DESC
    LIMIT 1;
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name = v_state
  ) INTO v_exists;
  IF NOT v_exists OR v_state IS NULL THEN RETURN; END IF;

  IF p_lat IS NOT NULL AND p_lon IS NOT NULL THEN
    RETURN QUERY EXECUTE format($sql$
      SELECT "OID_"::text,
        to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD'),
        concat_ws(', ', concat_ws(' ', "AddNo_Full"::text, "StNam_Full"), "Post_City", concat_ws(' ', "State", "Zip_Code"::text)),
        COALESCE("Post_City", ''), COALESCE("State", ''), COALESCE("County", ''),
        NULL::text, NULL::text, NULL::text, NULL::text,
        to_char(now(), 'YYYY-MM-DD"T"HH24:MI:SS'), 'homes1'::text,
        "Latitude", "Longitude"
      FROM public.%I
      WHERE "Latitude" IS NOT NULL AND "Longitude" IS NOT NULL
        AND "Latitude" BETWEEN $1 - 0.2 AND $1 + 0.2
        AND "Longitude" BETWEEN $2 - 0.2 AND $2 + 0.2
      ORDER BY ("Latitude" - $1)^2 + ("Longitude" - $2)^2
      LIMIT $3
    $sql$, v_state) USING p_lat, p_lon, v_limit;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    IF v_rows > 0 THEN RETURN; END IF;
  END IF;

  IF v_term ~ '^[0-9]+[[:space:]]+.+' THEN
    v_number := substring(v_term FROM '^([0-9]+)')::bigint;
    v_street := trim(regexp_replace(v_term, '^[0-9]+[[:space:]]+', ''));
    v_street := trim(regexp_replace(v_street, '[[:space:]]+(street|st|avenue|ave|boulevard|blvd|road|rd|drive|dr|lane|ln|court|ct|place|pl|way)[[:space:]]*$', '', 1, 1, 'i'));
    RETURN QUERY EXECUTE format($sql$
      SELECT "OID_"::text,
        to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD'),
        concat_ws(', ', concat_ws(' ', "AddNo_Full"::text, "StNam_Full"), "Post_City", concat_ws(' ', "State", "Zip_Code"::text)),
        COALESCE("Post_City", ''), COALESCE("State", ''), COALESCE("County", ''),
        NULL::text, NULL::text, NULL::text, NULL::text,
        to_char(now(), 'YYYY-MM-DD"T"HH24:MI:SS'), 'homes1'::text,
        "Latitude", "Longitude"
      FROM public.%I
      WHERE "AddNo_Full" = $1 AND "StNam_Full" ILIKE '%%' || $2 || '%%'
      ORDER BY "OID_"
      LIMIT $3
    $sql$, v_state) USING v_number, v_street, v_limit;
    RETURN;
  END IF;

  IF v_term ~ '^[0-9]{5}$' THEN
    v_zip := v_term::bigint;
    RETURN QUERY EXECUTE format($sql$
      SELECT "OID_"::text,
        to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD'),
        concat_ws(', ', concat_ws(' ', "AddNo_Full"::text, "StNam_Full"), "Post_City", concat_ws(' ', "State", "Zip_Code"::text)),
        COALESCE("Post_City", ''), COALESCE("State", ''), COALESCE("County", ''),
        NULL::text, NULL::text, NULL::text, NULL::text,
        to_char(now(), 'YYYY-MM-DD"T"HH24:MI:SS'), 'homes1'::text,
        "Latitude", "Longitude"
      FROM public.%I WHERE "Zip_Code" = $1 ORDER BY "OID_" LIMIT $2
    $sql$, v_state) USING v_zip, v_limit;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    IF v_rows > 0 THEN RETURN; END IF;
  END IF;

  RETURN QUERY EXECUTE format($sql$
    SELECT "OID_"::text,
      to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD'),
      concat_ws(', ', concat_ws(' ', "AddNo_Full"::text, "StNam_Full"), "Post_City", concat_ws(' ', "State", "Zip_Code"::text)),
      COALESCE("Post_City", ''), COALESCE("State", ''), COALESCE("County", ''),
      NULL::text, NULL::text, NULL::text, NULL::text,
      to_char(now(), 'YYYY-MM-DD"T"HH24:MI:SS'), 'homes1'::text,
      "Latitude", "Longitude"
    FROM public.%I
    WHERE "Post_City" ILIKE '%%' || $1 || '%%'
       OR "County" ILIKE '%%' || $1 || '%%'
       OR "StNam_Full" ILIKE '%%' || $1 || '%%'
    ORDER BY "OID_"
    LIMIT $2
  $sql$, v_state) USING v_term, v_limit;
END;
$function$;

GRANT EXECUTE ON FUNCTION public.search_homes(text, text, integer, double precision, double precision) TO anon, authenticated;
NOTIFY pgrst, 'reload schema';