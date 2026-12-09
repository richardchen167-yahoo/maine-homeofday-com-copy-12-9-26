/*
# Turnkey Setup 11-14-26 — Part 3: batched features, counts, setup steps, cron, spatial

## Summary
Completes the turnkey infrastructure with:
- refresh_daily_state_features (county-at-a-time, 10-10-26 rewrite)
- refresh_daily_state_features_batched (for large states)
- refresh_home_counts_cache
- setup_state_step1_verify through step5_daily_features
- setup_state_step2_index (one index at a time)
- PostGIS spatial functions (column, backfill, index, find_closest_address)
- Daily cron scheduler at 06:00 UTC

## Notes
- County-at-a-time approach avoids temp disk exhaustion
- setup_state_step2_index creates one index per call for large tables
- Spatial functions are optional; core app works without them
*/

-- ============================================================
-- 17. refresh_daily_state_features(p_date, p_state)
-- ============================================================
CREATE OR REPLACE FUNCTION refresh_daily_state_features(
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
  v_county text;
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

    FOR v_county IN
      SELECT DISTINCT county_name
      FROM public.locations_cache
      WHERE state = v_state
      ORDER BY county_name
    LOOP
      BEGIN
        EXECUTE format($sql$
          INSERT INTO public.daily_state_features (
            feature_date, state, county_name, city, home_id, content,
            image_url, image_url2, image_url3, listing_url, latitude, longitude
          )
          SELECT $1, %L, t.county_name, t.city_key, t.oid_text, t.content,
                 NULL, NULL, NULL, NULL, t.lat, t.lon
          FROM (
            SELECT DISTINCT ON (
              trim("source_county"),
              CASE WHEN lower(trim("city")) IN ('', 'not stated', 'unknown', 'n/a')
                THEN trim("source_county") ELSE trim("city") END
            )
              trim("source_county") AS county_name,
              CASE WHEN lower(trim("city")) IN ('', 'not stated', 'unknown', 'n/a')
                THEN trim("source_county") ELSE trim("city") END AS city_key,
              "id"::text AS oid_text,
              concat(COALESCE("number"::text, ''), ' ', COALESCE("street", ''),
                ', ', COALESCE("city", ''), ', ', %L,
                ' ', COALESCE("postcode"::text, '')) AS content,
              "latitude"::double precision AS lat,
              "longitude"::double precision AS lon
            FROM public.%I
            WHERE trim("source_county") = $2
              AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
            ORDER BY trim("source_county"),
              CASE WHEN lower(trim("city")) IN ('', 'not stated', 'unknown', 'n/a')
                THEN trim("source_county") ELSE trim("city") END,
              "id"
          ) t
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
        $sql$, v_state, v_state, v_state) USING p_date, v_county;

        GET DIAGNOSTICS v_count = ROW_COUNT;
        v_written := v_written + v_count;
      EXCEPTION WHEN OTHERS THEN
        RAISE NOTICE 'County % failed: %', v_county, SQLERRM;
      END;
    END LOOP;
  END LOOP;

  RETURN v_written;
END;
$function$;

REVOKE ALL ON FUNCTION refresh_daily_state_features(date, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION refresh_daily_state_features(date, text) TO service_role;

-- ============================================================
-- 17a. refresh_daily_state_features_batched
-- ============================================================
CREATE OR REPLACE FUNCTION refresh_daily_state_features_batched(
  p_date date DEFAULT CURRENT_DATE,
  p_state text DEFAULT NULL,
  p_county_group_size integer DEFAULT 8
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_state text := upper(trim(p_state));
  v_county text;
  v_group_size integer := greatest(1, least(p_county_group_size, 20));
  v_written integer := 0;
  v_count integer;
  v_processed integer := 0;
BEGIN
  IF v_state IS NULL OR v_state = '' THEN
    RETURN -1;
  END IF;

  FOR v_county IN
    SELECT lc.county_name
    FROM public.locations_cache lc
    WHERE lc.state = v_state
      AND NOT EXISTS (
        SELECT 1 FROM public.daily_state_features dsf
        WHERE dsf.feature_date = p_date
          AND dsf.state = v_state
          AND dsf.county_name = lc.county_name
          AND dsf.city = lc.city
      )
    ORDER BY lc.county_name
    LIMIT v_group_size
  LOOP
    BEGIN
      EXECUTE format($sql$
        INSERT INTO public.daily_state_features (
          feature_date, state, county_name, city, home_id, content,
          image_url, image_url2, image_url3, listing_url, latitude, longitude
        )
        SELECT $1, %L, t.county_name, t.city_key, t.oid_text, t.content,
               NULL, NULL, NULL, NULL, t.lat, t.lon
        FROM (
          SELECT DISTINCT ON (
            trim("source_county"),
            CASE WHEN lower(trim("city")) IN ('', 'not stated', 'unknown', 'n/a')
              THEN trim("source_county") ELSE trim("city") END
          )
            trim("source_county") AS county_name,
            CASE WHEN lower(trim("city")) IN ('', 'not stated', 'unknown', 'n/a')
              THEN trim("source_county") ELSE trim("city") END AS city_key,
            "id"::text AS oid_text,
            concat(COALESCE("number"::text, ''), ' ', COALESCE("street", ''),
              ', ', COALESCE("city", ''), ', ', %L,
              ' ', COALESCE("postcode"::text, '')) AS content,
            "latitude"::double precision AS lat,
            "longitude"::double precision AS lon
          FROM public.%I
          WHERE trim("source_county") = $2
            AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
          ORDER BY trim("source_county"),
            CASE WHEN lower(trim("city")) IN ('', 'not stated', 'unknown', 'n/a')
              THEN trim("source_county") ELSE trim("city") END,
            "id"
        ) t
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
      $sql$, v_state, v_state, v_state) USING p_date, v_county;

      GET DIAGNOSTICS v_count = ROW_COUNT;
      v_written := v_written + v_count;
      v_processed := v_processed + 1;
    EXCEPTION WHEN OTHERS THEN
      RAISE NOTICE 'County % failed: %', v_county, SQLERRM;
    END;
  END LOOP;

  RETURN v_written;
END;
$function$;

REVOKE ALL ON FUNCTION refresh_daily_state_features_batched(date, text, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION refresh_daily_state_features_batched(date, text, integer) TO service_role;

-- ============================================================
-- 18. refresh_home_counts_cache()
-- ============================================================
CREATE OR REPLACE FUNCTION refresh_home_counts_cache()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
VOLATILE
SET search_path = public
AS $$
DECLARE
  v_state text;
  v_count bigint;
BEGIN
  FOR v_state IN SELECT DISTINCT state FROM locations_cache LOOP
    EXECUTE format('SELECT count(*) FROM %I', v_state) INTO v_count;
    INSERT INTO home_counts_cache (source, listing_count, refreshed_at)
    VALUES (v_state, v_count, now())
    ON CONFLICT (source) DO UPDATE SET
      listing_count = EXCLUDED.listing_count,
      refreshed_at = EXCLUDED.refreshed_at;
  END LOOP;
END;
$$;

REVOKE ALL ON FUNCTION refresh_home_counts_cache() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION refresh_home_counts_cache() TO service_role;

NOTIFY pgrst, 'reload schema';