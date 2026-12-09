/*
# Fix county-only listing selection and availability

1. Purpose
- The source data stores every city as “Not stated”, so city filtering incorrectly produces empty results for county selections.
- The old random-home function still selected removed Street View columns, causing the Worcester request to fail before the frontend could show a listing.
- Listings must have latitude and longitude because the app now generates Street View images from coordinates.

2. Modified functions
- `get_random_home`: selects by state and county only, ignores city, reads no removed Street View columns, and requires coordinates.
- `count_homes_for_location`: reports the county total regardless of city, matching the listings the app can display.
- `get_daily_state_feature`: reads the county feature regardless of city, while retaining the city argument for API compatibility.

3. Security
- Existing SECURITY DEFINER behavior and grants are preserved.
- No tables, columns, or stored data are removed.
*/

CREATE OR REPLACE FUNCTION public.count_homes_for_location(
  p_state text DEFAULT NULL,
  p_county_name text DEFAULT NULL,
  p_city text DEFAULT NULL
)
RETURNS TABLE(source text, total_count bigint)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $function$
  SELECT
    'homes1'::text AS source,
    COALESCE(SUM(lc.listing_count), 0)::bigint AS total_count
  FROM public.locations_cache lc
  WHERE (p_state IS NULL OR lc.state = upper(trim(p_state)))
    AND (p_county_name IS NULL OR lc.county_name = trim(p_county_name));
$function$;

GRANT EXECUTE ON FUNCTION public.count_homes_for_location(text, text, text) TO anon, authenticated;

CREATE OR REPLACE FUNCTION public.get_random_home(
  p_date text DEFAULT NULL,
  p_state text DEFAULT NULL,
  p_county_name text DEFAULT NULL,
  p_city text DEFAULT NULL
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
  v_state text;
  v_county text;
  v_min_oid bigint;
  v_max_oid bigint;
  v_target_oid bigint;
  v_table_exists boolean;
  v_date text;
BEGIN
  v_date := COALESCE(p_date, to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD'));

  IF p_state IS NOT NULL THEN
    v_state := upper(trim(p_state));
  ELSE
    SELECT lc.state INTO v_state
    FROM public.locations_cache lc
    ORDER BY lc.listing_count * random() DESC
    LIMIT 1;
    IF v_state IS NULL THEN RETURN; END IF;
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name = v_state
  ) INTO v_table_exists;
  IF NOT v_table_exists THEN RETURN; END IF;

  IF p_county_name IS NULL THEN
    SELECT lc.county_name INTO v_county
    FROM public.locations_cache lc
    WHERE lc.state = v_state
    ORDER BY lc.listing_count * random() DESC
    LIMIT 1;
    IF v_county IS NULL THEN RETURN; END IF;
  ELSE
    v_county := trim(p_county_name);
  END IF;

  EXECUTE format(
    'SELECT MIN("OID_"), MAX("OID_") FROM %I WHERE "County" LIKE $1 || ''%%'' AND "Latitude" IS NOT NULL AND "Longitude" IS NOT NULL',
    v_state
  ) INTO v_min_oid, v_max_oid USING v_county;

  IF v_min_oid IS NULL OR v_max_oid IS NULL THEN RETURN; END IF;

  v_target_oid := v_min_oid + floor(random() * (v_max_oid - v_min_oid + 1))::bigint;

  RETURN QUERY EXECUTE format(
    'SELECT
      "OID_"::text,
      $1::text,
      concat(COALESCE("AddNo_Full"::text, $4), $5, COALESCE("StNam_Full", $4), $6, COALESCE("Post_City", $4), $6, COALESCE("State", $4), $5, COALESCE("Zip_Code"::text, $4)),
      COALESCE("Post_City", $4),
      COALESCE("State", $4),
      COALESCE("County", $4),
      NULL::text,
      NULL::text,
      NULL::text,
      NULL::text,
      to_char(now(), $7::text),
      $8::text,
      "Latitude",
      "Longitude"
    FROM %I
    WHERE "County" LIKE $2 || ''%%''
      AND "Latitude" IS NOT NULL
      AND "Longitude" IS NOT NULL
      AND "OID_" >= $3
    ORDER BY "OID_"
    LIMIT 1',
    v_state
  ) USING v_date, v_county, v_target_oid, '', ' ', ', ', 'YYYY-MM-DD"T"HH24:MI:SS', 'homes1';
END;
$function$;

GRANT EXECUTE ON FUNCTION public.get_random_home(text, text, text, text) TO anon, authenticated;

CREATE OR REPLACE FUNCTION public.get_daily_state_feature(
  p_date date DEFAULT CURRENT_DATE,
  p_state text DEFAULT NULL,
  p_county_name text DEFAULT NULL,
  p_city text DEFAULT NULL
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
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $function$
  SELECT
    f.home_id,
    f.feature_date::text,
    f.content,
    f.city,
    f.state,
    f.county_name,
    NULL::text,
    NULL::text,
    NULL::text,
    f.listing_url,
    f.created_at::text,
    'state_table'::text,
    f.latitude,
    f.longitude
  FROM public.daily_state_features f
  WHERE f.feature_date = COALESCE(p_date, CURRENT_DATE)
    AND (p_state IS NULL OR f.state = upper(trim(p_state)))
    AND (p_county_name IS NULL OR f.county_name = trim(p_county_name))
    AND f.latitude IS NOT NULL
    AND f.longitude IS NOT NULL
  ORDER BY f.state, f.county_name, f.city
  LIMIT 1;
$function$;

GRANT EXECUTE ON FUNCTION public.get_daily_state_feature(date, text, text, text) TO anon, authenticated;