/*
# Add state-scoped daily feature refresh

1. Purpose
- Process one registered state at a time instead of discovering every state table inside one long-running call.
- Keep the edge function responsive and isolate a slow or malformed state from other states.

2. New function
- `refresh_daily_state_features_for_state(date, state)`: validates a two-letter state table, then advances one listing for each cached county/city location.

3. Security
- SECURITY DEFINER; executable only by service_role.
- No table permissions or RLS policies are changed.
*/

CREATE OR REPLACE FUNCTION public.refresh_daily_state_features_for_state(
  p_date date DEFAULT CURRENT_DATE,
  p_state text DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $func$
DECLARE
  v_state text := upper(trim(p_state));
  v_table_exists boolean;
  v_location record;
  v_previous_id bigint;
  v_previous_text text;
  v_id text;
  v_content text;
  v_image_url text;
  v_image_url2 text;
  v_image_url3 text;
  v_latitude double precision;
  v_longitude double precision;
  v_written integer := 0;
BEGIN
  IF v_state IS NULL OR v_state !~ '^[A-Z]{2}$' THEN
    RAISE EXCEPTION 'Invalid state code';
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name = v_state AND table_type = 'BASE TABLE'
  ) INTO v_table_exists;

  IF NOT v_table_exists THEN
    RETURN 0;
  END IF;

  FOR v_location IN
    SELECT DISTINCT lc.state, lc.county_name, lc.city
    FROM public.locations_cache lc
    WHERE lc.state = v_state
  LOOP
    SELECT f.home_id INTO v_previous_text
    FROM public.daily_state_features f
    WHERE f.state = v_location.state
      AND f.county_name = v_location.county_name
      AND f.city = v_location.city
      AND f.feature_date < p_date
    ORDER BY f.feature_date DESC
    LIMIT 1;

    v_previous_id := NULL;
    IF v_previous_text ~ '^[0-9]+$' THEN
      v_previous_id := v_previous_text::bigint;
    END IF;

    IF v_previous_id IS NULL THEN
      EXECUTE format(
        'SELECT "OID_"::text, concat(COALESCE("AddNo_Full"::text, ''''), '' '', COALESCE("StNam_Full", ''''), '', '', COALESCE("Post_City", ''''), '', '', COALESCE("State", ''''), '' '', COALESCE("Zip_Code"::text, '''')), "streetview1"::text, "streetview2"::text, "streetview3"::text, "Latitude"::double precision, "Longitude"::double precision FROM %I WHERE "State" = $1 AND "County" = $2 AND "Post_City" = $3 AND "streetview1" IS NOT NULL ORDER BY "OID_" LIMIT 1',
        v_state
      ) INTO v_id, v_content, v_image_url, v_image_url2, v_image_url3, v_latitude, v_longitude
      USING v_location.state, v_location.county_name, v_location.city;
    ELSE
      EXECUTE format(
        'SELECT "OID_"::text, concat(COALESCE("AddNo_Full"::text, ''''), '' '', COALESCE("StNam_Full", ''''), '', '', COALESCE("Post_City", ''''), '', '', COALESCE("State", ''''), '' '', COALESCE("Zip_Code"::text, '''')), "streetview1"::text, "streetview2"::text, "streetview3"::text, "Latitude"::double precision, "Longitude"::double precision FROM %I WHERE "State" = $1 AND "County" = $2 AND "Post_City" = $3 AND "streetview1" IS NOT NULL AND "OID_" > $4 ORDER BY "OID_" LIMIT 1',
        v_state
      ) INTO v_id, v_content, v_image_url, v_image_url2, v_image_url3, v_latitude, v_longitude
      USING v_location.state, v_location.county_name, v_location.city, v_previous_id;

      IF v_id IS NULL THEN
        EXECUTE format(
          'SELECT "OID_"::text, concat(COALESCE("AddNo_Full"::text, ''''), '' '', COALESCE("StNam_Full", ''''), '', '', COALESCE("Post_City", ''''), '', '', COALESCE("State", ''''), '' '', COALESCE("Zip_Code"::text, '''')), "streetview1"::text, "streetview2"::text, "streetview3"::text, "Latitude"::double precision, "Longitude"::double precision FROM %I WHERE "State" = $1 AND "County" = $2 AND "Post_City" = $3 AND "streetview1" IS NOT NULL ORDER BY "OID_" LIMIT 1',
          v_state
        ) INTO v_id, v_content, v_image_url, v_image_url2, v_image_url3, v_latitude, v_longitude
        USING v_location.state, v_location.county_name, v_location.city;
      END IF;
    END IF;

    IF v_id IS NULL THEN
      CONTINUE;
    END IF;

    INSERT INTO public.daily_state_features (
      feature_date, state, county_name, city, home_id, content,
      image_url, image_url2, image_url3, listing_url, latitude, longitude
    ) VALUES (
      p_date, v_location.state, v_location.county_name, v_location.city, v_id,
      v_content, v_image_url, v_image_url2, v_image_url3, NULL,
      v_latitude, v_longitude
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

    v_written := v_written + 1;
  END LOOP;

  RETURN v_written;
END;
$func$;

GRANT EXECUTE ON FUNCTION public.refresh_daily_state_features_for_state(date, text) TO service_role;