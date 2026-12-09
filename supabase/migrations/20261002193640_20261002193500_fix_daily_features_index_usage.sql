/*
# Fix daily feature to use composite index via subquery

1. Purpose
- PostgreSQL chose a parallel sequential scan when ORDER BY and SELECT both referenced OID_::text.
- Wrapping the indexed query in a subquery lets the planner use idx_ma_state_county_city_oid and avoids scanning hundreds of thousands of rows.

2. Modified function
- `refresh_daily_state_feature_for_location(date, text, text, text)`: use a subquery wrapper for all three SELECT patterns (first, next, wrap-around).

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
      'SELECT x.oid_text, x.content, x.img1, x.img2, x.img3, x.lat, x.lon FROM (SELECT "OID_"::text AS oid_text, concat(COALESCE("AddNo_Full"::text, ''''), '' '', COALESCE("StNam_Full", ''''), '', '', COALESCE("Post_City", ''''), '', '', COALESCE("State", ''''), '' '', COALESCE("Zip_Code"::text, '''')) AS content, "streetview1"::text AS img1, "streetview2"::text AS img2, "streetview3"::text AS img3, "Latitude"::double precision AS lat, "Longitude"::double precision AS lon FROM %I WHERE "State" = $1 AND "County" = $2 AND "Post_City" = $3 AND "streetview1" IS NOT NULL ORDER BY "OID_" LIMIT 1) x',
      v_state
    ) INTO v_id, v_content, v_image_url, v_image_url2, v_image_url3, v_latitude, v_longitude
    USING v_state, trim(p_county_name), trim(p_city);
  ELSE
    EXECUTE format(
      'SELECT x.oid_text, x.content, x.img1, x.img2, x.img3, x.lat, x.lon FROM (SELECT "OID_"::text AS oid_text, concat(COALESCE("AddNo_Full"::text, ''''), '' '', COALESCE("StNam_Full", ''''), '', '', COALESCE("Post_City", ''''), '', '', COALESCE("State", ''''), '' '', COALESCE("Zip_Code"::text, '''')) AS content, "streetview1"::text AS img1, "streetview2"::text AS img2, "streetview3"::text AS img3, "Latitude"::double precision AS lat, "Longitude"::double precision AS lon FROM %I WHERE "State" = $1 AND "County" = $2 AND "Post_City" = $3 AND "streetview1" IS NOT NULL AND "OID_" > $4 ORDER BY "OID_" LIMIT 1) x',
      v_state
    ) INTO v_id, v_content, v_image_url, v_image_url2, v_image_url3, v_latitude, v_longitude
    USING v_state, trim(p_county_name), trim(p_city), v_previous_id;

    IF v_id IS NULL THEN
      EXECUTE format(
        'SELECT x.oid_text, x.content, x.img1, x.img2, x.img3, x.lat, x.lon FROM (SELECT "OID_"::text AS oid_text, concat(COALESCE("AddNo_Full"::text, ''''), '' '', COALESCE("StNam_Full", ''''), '', '', COALESCE("Post_City", ''''), '', '', COALESCE("State", ''''), '' '', COALESCE("Zip_Code"::text, '''')) AS content, "streetview1"::text AS img1, "streetview2"::text AS img2, "streetview3"::text AS img3, "Latitude"::double precision AS lat, "Longitude"::double precision AS lon FROM %I WHERE "State" = $1 AND "County" = $2 AND "Post_City" = $3 AND "streetview1" IS NOT NULL ORDER BY "OID_" LIMIT 1) x',
        v_state
      ) INTO v_id, v_content, v_image_url, v_image_url2, v_image_url3, v_latitude, v_longitude
      USING v_state, trim(p_county_name), trim(p_city);
    END IF;
  END IF;

  IF v_id IS NULL OR v_image_url IS NULL THEN
    RETURN 0;
  END IF;

  INSERT INTO public.daily_state_features (
    feature_date, state, county_name, city, home_id, content,
    image_url, image_url2, image_url3, listing_url, latitude, longitude
  ) VALUES (
    p_date, v_state, trim(p_county_name), trim(p_city), v_id, v_content,
    v_image_url, v_image_url2, v_image_url3, NULL, v_latitude, v_longitude
  )
  ON CONFLICT (feature_date, state, county_name, city) DO UPDATE SET
    home_id = EXCLUDED.home_id,
    content = EXCLUDED.content,
    image_url = EXCLUDED.image_url,
    image_url2 = EXCLUDED.image_url2,
    image_url3 = EXCLUDED.image_url3,
    latitude = EXCLUDED.latitude,
    longitude = EXCLUDED.longitude,
    created_at = now();

  RETURN 1;
END;
$func$;

GRANT EXECUTE ON FUNCTION public.refresh_daily_state_feature_for_location(date, text, text, text) TO service_role;