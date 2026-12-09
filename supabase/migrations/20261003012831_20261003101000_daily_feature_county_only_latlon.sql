/*
# Update daily feature picker: county-only, require lat/lon

1. Purpose
- Cities are not indexed in the source tables, so selecting by city is meaningless.
- Pick the daily featured home by county only.
- Require non-null Latitude and Longitude so Street View images can be generated from coordinates.

2. Modified function
- `refresh_daily_state_feature_for_location(date, state, county, city)`: drop Post_City filter from source table queries, add Latitude/Longitude NOT NULL filter. The city parameter is kept for the feature table primary key but not used to filter the source.

3. Security
- No security changes.
*/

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
  v_image_url text;
  v_image_url2 text;
  v_image_url3 text;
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
      'SELECT x.oid_text, x.content, x.img1, x.img2, x.img3, x.lat, x.lon FROM (SELECT "OID_"::text AS oid_text, concat(COALESCE("AddNo_Full"::text, ''''), '' '', COALESCE("StNam_Full", ''''), '', '', COALESCE("Post_City", ''''), '', '', COALESCE("State", ''''), '' '', COALESCE("Zip_Code"::text, '''')) AS content, NULL::text AS img1, NULL::text AS img2, NULL::text AS img3, "Latitude"::double precision AS lat, "Longitude"::double precision AS lon FROM %I WHERE "State" = $1 AND "County" = $2 AND "Latitude" IS NOT NULL AND "Longitude" IS NOT NULL ORDER BY "OID_" LIMIT 1) x',
      v_state
    ) INTO v_id, v_content, v_image_url, v_image_url2, v_image_url3, v_latitude, v_longitude
    USING v_state, trim(p_county_name);
  ELSE
    EXECUTE format(
      'SELECT x.oid_text, x.content, x.img1, x.img2, x.img3, x.lat, x.lon FROM (SELECT "OID_"::text AS oid_text, concat(COALESCE("AddNo_Full"::text, ''''), '' '', COALESCE("StNam_Full", ''''), '', '', COALESCE("Post_City", ''''), '', '', COALESCE("State", ''''), '' '', COALESCE("Zip_Code"::text, '''')) AS content, NULL::text AS img1, NULL::text AS img2, NULL::text AS img3, "Latitude"::double precision AS lat, "Longitude"::double precision AS lon FROM %I WHERE "State" = $1 AND "County" = $2 AND "Latitude" IS NOT NULL AND "Longitude" IS NOT NULL AND "OID_" > $4 ORDER BY "OID_" LIMIT 1) x',
      v_state
    ) INTO v_id, v_content, v_image_url, v_image_url2, v_image_url3, v_latitude, v_longitude
    USING v_state, trim(p_county_name), v_previous_id;

    IF v_id IS NULL THEN
      EXECUTE format(
        'SELECT x.oid_text, x.content, x.img1, x.img2, x.img3, x.lat, x.lon FROM (SELECT "OID_"::text AS oid_text, concat(COALESCE("AddNo_Full"::text, ''''), '' '', COALESCE("StNam_Full", ''''), '', '', COALESCE("Post_City", ''''), '', '', COALESCE("State", ''''), '' '', COALESCE("Zip_Code"::text, '''')) AS content, NULL::text AS img1, NULL::text AS img2, NULL::text AS img3, "Latitude"::double precision AS lat, "Longitude"::double precision AS lon FROM %I WHERE "State" = $1 AND "County" = $2 AND "Latitude" IS NOT NULL AND "Longitude" IS NOT NULL ORDER BY "OID_" LIMIT 1) x',
        v_state
      ) INTO v_id, v_content, v_image_url, v_image_url2, v_image_url3, v_latitude, v_longitude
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