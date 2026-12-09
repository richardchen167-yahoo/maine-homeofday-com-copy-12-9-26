/*
# Use indexed OID-range rotation for daily state features

1. Purpose
- Replace the offset-based picker that can scan hundreds of thousands of rows.
- Select one eligible photo-backed listing per cached location using the existing OID index.

2. Modified function
- `refresh_daily_state_features(date)`: calculate each location's eligible OID range, derive a date-specific target OID, and select the first eligible row at or after that target with wraparound.

3. Security
- The function remains SECURITY DEFINER and executable only by service_role.
- No table permissions or RLS policies are changed.

4. Important notes
- The picker avoids large window sorts and large OFFSET scans.
- Dates advance deterministically through the OID range and remain stable when source data is unchanged.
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
  v_min_oid bigint;
  v_max_oid bigint;
  v_target_oid bigint;
  v_oid text;
  v_content text;
  v_image_url text;
  v_image_url2 text;
  v_image_url3 text;
  v_listing_url text;
  v_latitude double precision;
  v_longitude double precision;
  v_written integer := 0;
BEGIN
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
      EXECUTE format(
        'SELECT min("OID_"), max("OID_") FROM %I WHERE "State" LIKE $1 || ''%%'' AND "County" LIKE $2 || ''%%'' AND "Post_City" LIKE $3 || ''%%'' AND "streetview1" IS NOT NULL AND btrim("streetview1"::text) <> ''''',
        v_table.table_name
      ) INTO v_min_oid, v_max_oid
      USING v_location.state, v_location.county_name, v_location.city;

      IF v_min_oid IS NULL OR v_max_oid IS NULL THEN
        CONTINUE;
      END IF;

      v_target_oid := v_min_oid + mod((p_date - DATE '2020-01-01')::bigint, v_max_oid - v_min_oid + 1);

      EXECUTE format(
        'SELECT "OID_"::text, concat(COALESCE("AddNo_Full"::text, ''''), '' '', COALESCE("StNam_Full", ''''), '', '', COALESCE("Post_City", ''''), '', '', COALESCE("State", ''''), '' '', COALESCE("Zip_Code"::text, '''')), "streetview1"::text, "streetview2"::text, "streetview3"::text, NULL::text, "Latitude"::double precision, "Longitude"::double precision FROM %I WHERE "State" LIKE $1 || ''%%'' AND "County" LIKE $2 || ''%%'' AND "Post_City" LIKE $3 || ''%%'' AND "streetview1" IS NOT NULL AND btrim("streetview1"::text) <> '''' AND "OID_" >= $4 ORDER BY "OID_" LIMIT 1',
        v_table.table_name
      ) INTO v_oid, v_content, v_image_url, v_image_url2, v_image_url3, v_listing_url, v_latitude, v_longitude
      USING v_location.state, v_location.county_name, v_location.city, v_target_oid;

      IF v_oid IS NULL THEN
        EXECUTE format(
          'SELECT "OID_"::text, concat(COALESCE("AddNo_Full"::text, ''''), '' '', COALESCE("StNam_Full", ''''), '', '', COALESCE("Post_City", ''''), '', '', COALESCE("State", ''''), '' '', COALESCE("Zip_Code"::text, '''')), "streetview1"::text, "streetview2"::text, "streetview3"::text, NULL::text, "Latitude"::double precision, "Longitude"::double precision FROM %I WHERE "State" LIKE $1 || ''%%'' AND "County" LIKE $2 || ''%%'' AND "Post_City" LIKE $3 || ''%%'' AND "streetview1" IS NOT NULL AND btrim("streetview1"::text) <> '''' ORDER BY "OID_" LIMIT 1',
          v_table.table_name
        ) INTO v_oid, v_content, v_image_url, v_image_url2, v_image_url3, v_listing_url, v_latitude, v_longitude
        USING v_location.state, v_location.county_name, v_location.city;
      END IF;

      IF v_oid IS NULL THEN
        CONTINUE;
      END IF;

      INSERT INTO public.daily_state_features (
        feature_date, state, county_name, city, home_id, content,
        image_url, image_url2, image_url3, listing_url, latitude, longitude
      ) VALUES (
        p_date, v_location.state, v_location.county_name, v_location.city, v_oid,
        v_content, v_image_url, v_image_url2, v_image_url3, v_listing_url,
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