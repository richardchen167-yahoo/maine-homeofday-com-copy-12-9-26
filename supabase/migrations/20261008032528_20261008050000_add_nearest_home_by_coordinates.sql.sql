/*
# Add dedicated nearest-home coordinate search

1. Purpose
- Adds a database-side nearest-address lookup for geocoded searches.
- Uses a latitude/longitude bounding box to reduce the candidate set.
- Orders candidates with the Haversine great-circle distance formula so the closest parcel is returned accurately.

2. New database objects
- `public.find_nearest_home`
- Inputs: a two-letter state code, latitude, longitude, and optional result limit.
- Output: the same home fields used by the browser search plus `distance` in miles.

3. Existing data
- No tables, columns, rows, or indexes are changed.
- The function reads the selected public state table and requires latitude and longitude values.

4. Security
- The function uses SECURITY DEFINER with a fixed public search path.
- The state value is validated as a two-letter code before it is used as a dynamic table identifier.
- Anonymous and authenticated visitors may execute this read-only function, matching the public search experience.
*/

CREATE OR REPLACE FUNCTION public.find_nearest_home(
  p_state text,
  p_lat double precision,
  p_lon double precision,
  p_limit integer DEFAULT 1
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
  longitude double precision,
  distance double precision
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_state text := upper(trim(coalesce(p_state, '')));
  v_limit integer := greatest(1, least(coalesce(p_limit, 1), 12));
  v_exists boolean;
BEGIN
  IF v_state !~ '^[A-Z]{2}$' OR p_lat IS NULL OR p_lon IS NULL
     OR p_lat < -90 OR p_lat > 90 OR p_lon < -180 OR p_lon > 180 THEN
    RETURN;
  END IF;

  SELECT EXISTS (
    SELECT 1
    FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name = v_state
  ) INTO v_exists;

  IF NOT v_exists THEN
    RETURN;
  END IF;

  RETURN QUERY EXECUTE format($sql$
    SELECT
      "OID_"::text,
      to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD'),
      concat_ws(', ', concat_ws(' ', "AddNo_Full"::text, "StNam_Full"), "Post_City", concat_ws(' ', "State", "Zip_Code"::text)),
      coalesce("Post_City", ''),
      coalesce("State", ''),
      coalesce("County", ''),
      NULL::text, NULL::text, NULL::text, NULL::text,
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
      AND "Latitude" BETWEEN $1 - 1.0 AND $1 + 1.0
      AND "Longitude" BETWEEN $2 - 1.0 AND $2 + 1.0
    ORDER BY distance
    LIMIT $3
  $sql$, v_state) USING p_lat, p_lon, v_limit;
END;
$function$;

GRANT EXECUTE ON FUNCTION public.find_nearest_home(text, double precision, double precision, integer) TO anon, authenticated;
NOTIFY pgrst, 'reload schema';