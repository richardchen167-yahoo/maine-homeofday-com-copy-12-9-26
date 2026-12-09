/*
# Make daily state feature rotation sequential

1. Purpose
- Avoid scanning the large source tables during the daily job.
- Advance each location from its most recent saved feature to the next listing using the existing indexed neighbor lookup.

2. Modified function
- `refresh_daily_state_features(date)`: read the latest prior feature, fetch the next listing with get_neighbor_home(), wrap to the first listing at the end, and save the result.

3. Security
- The function remains SECURITY DEFINER and executable only by service_role.
- No table permissions or RLS policies are changed.

4. Important notes
- A listing must have a primary image URL to be saved.
- The first run starts at the first available listing for each location; subsequent daily runs advance one listing at a time.
- Re-running the same date is idempotent through the table primary key.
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
  v_previous_id text;
  v_id text;
  v_date text;
  v_content text;
  v_county text;
  v_state text;
  v_county_name text;
  v_image_url text;
  v_image_url2 text;
  v_image_url3 text;
  v_listing_url text;
  v_created_at text;
  v_source text;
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
      SELECT f.home_id INTO v_previous_id
      FROM public.daily_state_features f
      WHERE f.state = v_location.state
        AND f.county_name = v_location.county_name
        AND f.city = v_location.city
        AND f.feature_date < p_date
      ORDER BY f.feature_date DESC
      LIMIT 1;

      SELECT n.id, n.date, n.content, n.county, n.state, n.county_name,
        n.image_url, n.image_url2, n.image_url3, n.listing_url, n.created_at,
        n.source, n.latitude, n.longitude
      INTO v_id, v_date, v_content, v_county, v_state, v_county_name,
        v_image_url, v_image_url2, v_image_url3, v_listing_url, v_created_at,
        v_source, v_latitude, v_longitude
      FROM public.get_neighbor_home(
        v_location.state,
        v_location.county_name,
        v_location.city,
        v_previous_id,
        1
      ) n
      WHERE n.image_url IS NOT NULL
      LIMIT 1;

      IF v_id IS NULL THEN
        SELECT n.id, n.date, n.content, n.county, n.state, n.county_name,
          n.image_url, n.image_url2, n.image_url3, n.listing_url, n.created_at,
          n.source, n.latitude, n.longitude
        INTO v_id, v_date, v_content, v_county, v_state, v_county_name,
          v_image_url, v_image_url2, v_image_url3, v_listing_url, v_created_at,
          v_source, v_latitude, v_longitude
        FROM public.get_neighbor_home(
          v_location.state,
          v_location.county_name,
          v_location.city,
          NULL,
          1
        ) n
        WHERE n.image_url IS NOT NULL
        LIMIT 1;
      END IF;

      IF v_id IS NULL THEN
        CONTINUE;
      END IF;

      INSERT INTO public.daily_state_features (
        feature_date, state, county_name, city, home_id, content,
        image_url, image_url2, image_url3, listing_url, latitude, longitude
      ) VALUES (
        p_date, v_location.state, v_location.county_name, v_location.city, v_id,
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