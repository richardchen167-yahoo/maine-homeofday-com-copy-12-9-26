/*
# Force composite-index use for daily feature selection

1. Purpose
- Ensure each daily location lookup uses exact state, county, and city keys.
- Prevent the planner from choosing a full-table scan on the large MA source table.

2. Modified function
- `refresh_daily_state_features(date)`: use exact equality predicates and temporarily disable sequential scans for the small indexed lookups.

3. Security
- The function remains SECURITY DEFINER and executable only by service_role.
*/

CREATE OR REPLACE FUNCTION public.refresh_daily_state_features(p_date date DEFAULT CURRENT_DATE)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $func$
DECLARE
  v_table record;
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
  PERFORM set_config('enable_seqscan', 'off', true);

  FOR v_table IN
    SELECT c.table_name
    FROM information_schema.tables c
    WHERE c.table_schema = 'public'
      AND c.table_type = 'BASE TABLE'
      AND c.table_name ~ '^[A-Z]{2}$'
      AND EXISTS (SELECT 1 FROM information_schema.columns x WHERE x.table_schema = 'public' AND x.table_name = c.table_name AND x.column_name = 'OID_')
      AND EXISTS (SELECT 1 FROM information_schema.columns x WHERE x.table_schema = 'public' AND x.table_name = c.table_name AND x.column_name = 'County')
      AND EXISTS (SELECT 1 FROM information_schema.columns x WHERE x.table_schema = 'public' AND x.table_name = c.table_name AND x.column_name = 'Post_City')
      AND EXISTS (SELECT 1 FROM information_schema.columns x WHERE x.table_schema = 'public' AND x.table_name = c.table_name AND x.column_name = 'streetview1')
    ORDER BY c.table_name
  LOOP
    FOR v_location IN
      SELECT DISTINCT lc.state, lc.county_name, lc.city
      FROM public.locations_cache lc
      WHERE lc.state = v_table.table_name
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
          v_table.table_name
        ) INTO v_id, v_content, v_image_url, v_image_url2, v_image_url3, v_latitude, v_longitude
        USING v_location.state, v_location.county_name, v_location.city;
      ELSE
        EXECUTE format(
          'SELECT "OID_"::text, concat(COALESCE("AddNo_Full"::text, ''''), '' '', COALESCE("StNam_Full", ''''), '', '', COALESCE("Post_City", ''''), '', '', COALESCE("State", ''''), '' '', COALESCE("Zip_Code"::text, '''')), "streetview1"::text, "streetview2"::text, "streetview3"::text, "Latitude"::double precision, "Longitude"::double precision FROM %I WHERE "State" = $1 AND "County" = $2 AND "Post_City" = $3 AND "streetview1" IS NOT NULL AND "OID_" > $4 ORDER BY "OID_" LIMIT 1',
          v_table.table_name
        ) INTO v_id, v_content, v_image_url, v_image_url2, v_image_url3, v_latitude, v_longitude
        USING v_location.state, v_location.county_name, v_location.city, v_previous_id;

        IF v_id IS NULL THEN
          EXECUTE format(
            'SELECT "OID_"::text, concat(COALESCE("AddNo_Full"::text, ''''), '' '', COALESCE("StNam_Full", ''''), '', '', COALESCE("Post_City", ''''), '', '', COALESCE("State", ''''), '' '', COALESCE("Zip_Code"::text, '''')), "streetview1"::text, "streetview2"::text, "streetview3"::text, "Latitude"::double precision, "Longitude"::double precision FROM %I WHERE "State" = $1 AND "County" = $2 AND "Post_City" = $3 AND "streetview1" IS NOT NULL ORDER BY "OID_" LIMIT 1',
            v_table.table_name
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
  END LOOP;

  RETURN v_written;
END;
$func$;