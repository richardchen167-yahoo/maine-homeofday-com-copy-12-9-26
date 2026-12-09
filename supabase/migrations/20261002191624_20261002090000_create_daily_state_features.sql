/*
# Optimize daily state feature rotation

1. Purpose
- Replace the full-table window sort in refresh_daily_state_features().
- Use the existing state/county/city/OID index and a date-based offset within each cached location.

2. Modified functions
- `refresh_daily_state_features(date)`: count eligible photo-backed rows per cached location, select the date-specific OID using indexed ordering, and upsert the result.

3. Security
- The function remains SECURITY DEFINER and executable only by service_role.
- No table permissions or RLS policies are changed.

4. Important notes
- This avoids large temporary sort files on the constrained database disk.
- Consecutive dates advance through eligible rows in OID order.
- The function uses locations_cache as the location list, so cache refresh must run after importing a new state.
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
  v_count bigint;
  v_offset bigint;
  v_written integer := 0;
  v_oid text;
  v_content text;
  v_image_url text;
  v_image_url2 text;
  v_image_url3 text;
  v_listing_url text;
  v_latitude double precision;
  v_longitude double precision;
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
        'SELECT count(*) FROM %I WHERE "State" LIKE $1 || ''%%'' AND "County" LIKE $2 || ''%%'' AND "Post_City" LIKE $3 || ''%%'' AND "streetview1" IS NOT NULL AND btrim("streetview1"::text) <> ''''',
        v_table.table_name
      ) INTO v_count USING v_location.state, v_location.county_name, v_location.city;

      IF v_count = 0 THEN
        CONTINUE;
      END IF;

      v_offset := mod((p_date - DATE '2020-01-01')::bigint, v_count);

      EXECUTE format(
        'SELECT "OID_"::text, concat(COALESCE("AddNo_Full"::text, ''''), '' '', COALESCE("StNam_Full", ''''), '', '', COALESCE("Post_City", ''''), '', '', COALESCE("State", ''''), '' '', COALESCE("Zip_Code"::text, '''')), "streetview1"::text, "streetview2"::text, "streetview3"::text, NULL::text, "Latitude"::double precision, "Longitude"::double precision FROM %I WHERE "State" LIKE $1 || ''%%'' AND "County" LIKE $2 || ''%%'' AND "Post_City" LIKE $3 || ''%%'' AND "streetview1" IS NOT NULL AND btrim("streetview1"::text) <> '''' ORDER BY "OID_" LIMIT 1 OFFSET $4',
        v_table.table_name
      ) INTO v_oid, v_content, v_image_url, v_image_url2, v_image_url3, v_listing_url, v_latitude, v_longitude
      USING v_location.state, v_location.county_name, v_location.city, v_offset;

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