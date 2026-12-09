/*
# Optimize nearest-home lookup with a geographic prefilter

1. Purpose
- Improve nearest-address searches on the large New York listing table.
- Avoid calculating great-circle distance for every row when nearby candidates exist.
- Filter to a 0.25-degree latitude/longitude window before exact distance sorting.

2. Function changes
- Update `public.find_nearest_home(p_state, p_lat, p_lon, p_limit)`.
- Use the geographic window first and calculate exact miles only for rows inside it.
- Preserve input validation, state-table validation, output shape, and result limits.
- Fall back to the full state search only when the geographic window has no rows, preserving correctness for sparse or remote areas.

3. Data safety
- No rows or columns are changed.
- No existing index, table, or function is removed.
- The planned coordinate index was not created because the database reported insufficient storage; this migration does not retry that operation.

4. Security
- Preserve `SECURITY DEFINER` and the fixed `public` search path.
- Preserve execution for the existing public search roles.
*/

CREATE OR REPLACE FUNCTION public.find_nearest_home(
  p_state text,
  p_lat double precision,
  p_lon double precision,
  p_limit integer DEFAULT 1
)
RETURNS TABLE(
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
  longitude double precision,
  distance double precision
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_state text := upper(trim(coalesce(p_state, '')));
  v_limit integer := greatest(1, least(coalesce(p_limit, 1), 12));
  v_exists boolean;
  v_window double precision := 0.25;
BEGIN
  IF v_state !~ '^[A-Z]{2}$'
    OR p_lat IS NULL
    OR p_lon IS NULL
    OR p_lat < -90
    OR p_lat > 90
    OR p_lon < -180
    OR p_lon > 180
  THEN
    RETURN;
  END IF;

  SELECT EXISTS (
    SELECT 1
    FROM information_schema.tables
    WHERE table_schema = 'public'
      AND table_name = v_state
  ) INTO v_exists;

  IF NOT v_exists THEN
    RETURN;
  END IF;

  RETURN QUERY EXECUTE format($sql$
    SELECT
      "OID_"::text,
      to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD'),
      concat_ws(', ',
        concat_ws(' ', "AddNo_Full"::text, "StNam_Full"),
        "Post_City",
        concat_ws(' ', "State", "Zip_Code"::text)
      ),
      coalesce("Post_City", ''),
      coalesce("State", ''),
      coalesce("County", ''),
      NULL::text,
      NULL::text,
      NULL::text,
      NULL::text,
      to_char(now(), 'YYYY-MM-DD"T"HH24:MI:SS'),
      'homes1'::text,
      "Latitude",
      "Longitude",
      3958.8 * 2 * asin(sqrt(
        sin(radians("Latitude" - $1) / 2)^2
        + cos(radians($1)) * cos(radians("Latitude"))
          * sin(radians("Longitude" - $2) / 2)^2
      )) AS distance
    FROM public.%I
    WHERE "Latitude" IS NOT NULL
      AND "Longitude" IS NOT NULL
      AND "Latitude" BETWEEN $1 - $3 AND $1 + $3
      AND "Longitude" BETWEEN $2 - $3 AND $2 + $3
    ORDER BY distance
    LIMIT $4
  $sql$, v_state)
  USING p_lat, p_lon, v_window, v_limit;

  IF NOT FOUND THEN
    RETURN QUERY EXECUTE format($sql$
      SELECT
        "OID_"::text,
        to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD'),
        concat_ws(', ',
          concat_ws(' ', "AddNo_Full"::text, "StNam_Full"),
          "Post_City",
          concat_ws(' ', "State", "Zip_Code"::text)
        ),
        coalesce("Post_City", ''),
        coalesce("State", ''),
        coalesce("County", ''),
        NULL::text,
        NULL::text,
        NULL::text,
        NULL::text,
        to_char(now(), 'YYYY-MM-DD"T"HH24:MI:SS'),
        'homes1'::text,
        "Latitude",
        "Longitude",
        3958.8 * 2 * asin(sqrt(
          sin(radians("Latitude" - $1) / 2)^2
          + cos(radians($1)) * cos(radians("Latitude"))
            * sin(radians("Longitude" - $2) / 2)^2
        )) AS distance
      FROM public.%I
      WHERE "Latitude" IS NOT NULL
        AND "Longitude" IS NOT NULL
      ORDER BY distance
      LIMIT $3
    $sql$, v_state)
    USING p_lat, p_lon, v_limit;
  END IF;
END;
$function$;
