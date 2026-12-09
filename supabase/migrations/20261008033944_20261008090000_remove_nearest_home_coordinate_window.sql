/*
# Remove the nearest-home coordinate cutoff

1. Purpose
- Replace the fixed geographic search window in `find_nearest_home`.
- Always search all records in the selected state that have valid coordinates.
- Return the closest available home instead of returning no result merely because the requested point is outside a fixed window.

2. Modified database function
- `public.find_nearest_home(p_state, p_lat, p_lon, p_limit)`
- Keeps state validation, coordinate validation, dynamic state-table validation, output columns, and result limit protection.
- Removes the latitude/longitude `BETWEEN` filter that previously limited searches to approximately 0.1 degrees.
- Orders all coordinate-bearing records in the selected state by calculated great-circle distance.

3. Data safety
- No tables, columns, or rows are created, removed, or modified.
- No RLS or permissions are changed.

4. Important notes
- The lookup remains state-scoped, so a New York search scans New York records rather than unrelated states.
- The returned distance is in miles and is calculated from the requested coordinates.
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
    ORDER BY distance
    LIMIT $3
  $sql$, v_state)
  USING p_lat, p_lon, v_limit;
END;
$function$;
