/*
# Optimize portable daily feature refresh

1. Purpose
- Replaces the per-city loop with one set-based query per state table.
- Produces one listing per usable city, or one listing per county when city data is unavailable.
- Rotates the selected listing by date using each location's ordered listing position.

2. Performance
- Avoids repeatedly scanning a large state table for every cached city.
- Keeps the existing daily primary key and coordinate requirement.

3. Security
- Replaces only the existing SECURITY DEFINER refresh function.
- Retains service_role-only execution.
- No tables or existing rows are removed.
*/

CREATE OR REPLACE FUNCTION public.refresh_daily_state_features(
  p_date date DEFAULT CURRENT_DATE,
  p_state text DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_state text;
  v_table_exists boolean;
  v_written integer := 0;
  v_count integer;
BEGIN
  FOR v_state IN
    SELECT DISTINCT lc.state
    FROM public.locations_cache AS lc
    WHERE NULLIF(upper(trim(p_state)), '') IS NULL
       OR lc.state = upper(trim(p_state))
    ORDER BY lc.state
  LOOP
    SELECT EXISTS (
      SELECT 1
      FROM information_schema.tables
      WHERE table_schema = 'public'
        AND table_name = v_state
        AND table_type = 'BASE TABLE'
    ) INTO v_table_exists;

    IF NOT v_table_exists THEN
      CONTINUE;
    END IF;

    EXECUTE format($sql$
      WITH eligible AS (
        SELECT
          trim("County") AS county_name,
          CASE
            WHEN "Post_City" IS NULL OR lower(trim("Post_City")) IN ('', 'not stated', 'unknown', 'n/a')
              THEN trim("County")
            ELSE trim("Post_City")
          END AS city_key,
          "OID_"::text AS home_id,
          concat(COALESCE("AddNo_Full"::text, ''), ' ', COALESCE("StNam_Full", ''), ', ', COALESCE("Post_City", ''), ', ', COALESCE("State", ''), ' ', COALESCE("Zip_Code"::text, '')) AS content,
          "Latitude"::double precision AS latitude,
          "Longitude"::double precision AS longitude,
          row_number() OVER (
            PARTITION BY trim("County"), CASE
              WHEN "Post_City" IS NULL OR lower(trim("Post_City")) IN ('', 'not stated', 'unknown', 'n/a')
                THEN trim("County")
              ELSE trim("Post_City")
            END
            ORDER BY "OID_"
          ) - 1 AS position,
          count(*) OVER (
            PARTITION BY trim("County"), CASE
              WHEN "Post_City" IS NULL OR lower(trim("Post_City")) IN ('', 'not stated', 'unknown', 'n/a')
                THEN trim("County")
              ELSE trim("Post_City")
            END
          ) AS location_count
        FROM public.%I
        WHERE "County" IS NOT NULL
          AND trim("County") <> ''
          AND "Latitude" IS NOT NULL
          AND "Longitude" IS NOT NULL
      ), chosen AS (
        SELECT *
        FROM eligible
        WHERE position = (abs(('x' || substr(md5($1::text || county_name || city_key), 1, 15))::bit(60)::bigint) %% location_count)
      )
      INSERT INTO public.daily_state_features (
        feature_date, state, county_name, city, home_id, content,
        image_url, image_url2, image_url3, listing_url, latitude, longitude
      )
      SELECT $1, %L, county_name, city_key, home_id, content,
             NULL, NULL, NULL, NULL, latitude, longitude
      FROM chosen
      ON CONFLICT (feature_date, state, county_name, city) DO UPDATE SET
        home_id = EXCLUDED.home_id,
        content = EXCLUDED.content,
        image_url = NULL,
        image_url2 = NULL,
        image_url3 = NULL,
        listing_url = NULL,
        latitude = EXCLUDED.latitude,
        longitude = EXCLUDED.longitude,
        created_at = now()
    $sql$, v_state, v_state) USING p_date;

    GET DIAGNOSTICS v_count = ROW_COUNT;
    v_written := v_written + v_count;
  END LOOP;

  RETURN v_written;
END;
$function$;

REVOKE ALL ON FUNCTION public.refresh_daily_state_features(date, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.refresh_daily_state_features(date, text) TO service_role;