/*
# Recreate daily_state_features table and functions

1. Purpose
- Recreate the daily_state_features table and all related functions after the table was dropped.
- County-only navigation, require lat/lon for Street View image generation.

2. New table
- `daily_state_features`: one featured listing per state/county/date with lat/lon coordinates.

3. Functions
- `refresh_daily_state_feature_for_location(date, state, county, city)`: pick next listing by county with lat/lon.
- `get_daily_state_feature(date, state, county, city)`: public read function.

4. Security
- RLS enabled, anon+authenticated can read, service_role can write.
*/

CREATE TABLE IF NOT EXISTS public.daily_state_features (
  feature_date date NOT NULL,
  state text NOT NULL,
  county_name text NOT NULL,
  city text NOT NULL,
  home_id text NOT NULL,
  content text NOT NULL,
  image_url text,
  image_url2 text,
  image_url3 text,
  listing_url text,
  latitude double precision,
  longitude double precision,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (feature_date, state, county_name, city)
);

CREATE INDEX IF NOT EXISTS idx_daily_state_features_location
  ON public.daily_state_features (state, county_name, city, feature_date DESC);

ALTER TABLE public.daily_state_features ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Public can read daily state features" ON public.daily_state_features;
CREATE POLICY "Public can read daily state features"
  ON public.daily_state_features FOR SELECT
  TO anon, authenticated
  USING (true);

DROP POLICY IF EXISTS "Service can insert daily state features" ON public.daily_state_features;
CREATE POLICY "Service can insert daily state features"
  ON public.daily_state_features FOR INSERT
  TO service_role
  WITH CHECK (true);

DROP POLICY IF EXISTS "Service can update daily state features" ON public.daily_state_features;
CREATE POLICY "Service can update daily state features"
  ON public.daily_state_features FOR UPDATE
  TO service_role
  USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS "Service can delete daily state features" ON public.daily_state_features;
CREATE POLICY "Service can delete daily state features"
  ON public.daily_state_features FOR DELETE
  TO service_role
  USING (true);

CREATE OR REPLACE FUNCTION public.refresh_daily_state_feature_for_location(
  p_date date,
  p_state text,
  p_county_name text,
  p_city text
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $func$
DECLARE
  v_state text := upper(trim(p_state));
  v_previous_text text;
  v_previous_id bigint;
  v_id text;
  v_content text;
  v_latitude double precision;
  v_longitude double precision;
BEGIN
  IF v_state !~ '^[A-Z]{2}$' OR trim(p_county_name) = '' OR trim(p_city) = '' THEN
    RETURN 0;
  END IF;

  SELECT f.home_id INTO v_previous_text
  FROM public.daily_state_features f
  WHERE f.state = v_state
    AND f.county_name = trim(p_county_name)
    AND f.city = trim(p_city)
    AND f.feature_date < p_date
  ORDER BY f.feature_date DESC
  LIMIT 1;

  IF v_previous_text ~ '^[0-9]+$' THEN
    v_previous_id := v_previous_text::bigint;
  END IF;

  IF v_previous_id IS NULL THEN
    EXECUTE format(
      'SELECT x.oid_text, x.content, x.lat, x.lon FROM (SELECT "OID_"::text AS oid_text, concat(COALESCE("AddNo_Full"::text, ''''), '' '', COALESCE("StNam_Full", ''''), '', '', COALESCE("Post_City", ''''), '', '', COALESCE("State", ''''), '' '', COALESCE("Zip_Code"::text, '''')) AS content, "Latitude"::double precision AS lat, "Longitude"::double precision AS lon FROM %I WHERE "State" = $1 AND "County" = $2 AND "Latitude" IS NOT NULL AND "Longitude" IS NOT NULL ORDER BY "OID_" LIMIT 1) x',
      v_state
    ) INTO v_id, v_content, v_latitude, v_longitude
    USING v_state, trim(p_county_name);
  ELSE
    EXECUTE format(
      'SELECT x.oid_text, x.content, x.lat, x.lon FROM (SELECT "OID_"::text AS oid_text, concat(COALESCE("AddNo_Full"::text, ''''), '' '', COALESCE("StNam_Full", ''''), '', '', COALESCE("Post_City", ''''), '', '', COALESCE("State", ''''), '' '', COALESCE("Zip_Code"::text, '''')) AS content, "Latitude"::double precision AS lat, "Longitude"::double precision AS lon FROM %I WHERE "State" = $1 AND "County" = $2 AND "Latitude" IS NOT NULL AND "Longitude" IS NOT NULL AND "OID_" > $3 ORDER BY "OID_" LIMIT 1) x',
      v_state
    ) INTO v_id, v_content, v_latitude, v_longitude
    USING v_state, trim(p_county_name), v_previous_id;

    IF v_id IS NULL THEN
      EXECUTE format(
        'SELECT x.oid_text, x.content, x.lat, x.lon FROM (SELECT "OID_"::text AS oid_text, concat(COALESCE("AddNo_Full"::text, ''''), '' '', COALESCE("StNam_Full", ''''), '', '', COALESCE("Post_City", ''''), '', '', COALESCE("State", ''''), '' '', COALESCE("Zip_Code"::text, '''')) AS content, "Latitude"::double precision AS lat, "Longitude"::double precision AS lon FROM %I WHERE "State" = $1 AND "County" = $2 AND "Latitude" IS NOT NULL AND "Longitude" IS NOT NULL ORDER BY "OID_" LIMIT 1) x',
        v_state
      ) INTO v_id, v_content, v_latitude, v_longitude
      USING v_state, trim(p_county_name);
    END IF;
  END IF;

  IF v_id IS NULL OR v_latitude IS NULL OR v_longitude IS NULL THEN
    RETURN 0;
  END IF;

  INSERT INTO public.daily_state_features (
    feature_date, state, county_name, city, home_id, content,
    image_url, image_url2, image_url3, listing_url, latitude, longitude
  ) VALUES (
    p_date, v_state, trim(p_county_name), trim(p_city), v_id, v_content,
    NULL, NULL, NULL, NULL, v_latitude, v_longitude
  )
  ON CONFLICT (feature_date, state, county_name, city) DO UPDATE SET
    home_id = EXCLUDED.home_id,
    content = EXCLUDED.content,
    image_url = EXCLUDED.image_url,
    image_url2 = EXCLUDED.image_url2,
    image_url3 = EXCLUDED.image_url3,
    listing_url = EXCLUDED.listing_url,
    latitude = EXCLUDED.latitude,
    longitude = EXCLUDED.longitude,
    created_at = now();

  RETURN 1;
END;
$func$;

GRANT EXECUTE ON FUNCTION public.refresh_daily_state_feature_for_location(date, text, text, text) TO service_role;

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
AS $func$
  SELECT
    f.home_id,
    f.feature_date::text,
    f.content,
    f.city,
    f.state,
    f.county_name,
    f.image_url,
    f.image_url2,
    f.image_url3,
    f.listing_url,
    f.created_at::text,
    'state_table'::text,
    f.latitude,
    f.longitude
  FROM public.daily_state_features f
  WHERE f.feature_date = COALESCE(p_date, CURRENT_DATE)
    AND (p_state IS NULL OR f.state = upper(trim(p_state)))
    AND (p_county_name IS NULL OR f.county_name = trim(p_county_name))
    AND (p_city IS NULL OR f.city = trim(p_city))
  ORDER BY f.state, f.county_name, f.city
  LIMIT 1;
$func$;

GRANT EXECUTE ON FUNCTION public.get_daily_state_feature(date, text, text, text) TO anon, authenticated;