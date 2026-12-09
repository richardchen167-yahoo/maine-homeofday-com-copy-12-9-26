/*
# MI daily features - simple loop approach
# Calls refresh_daily_state_feature_for_location for each MI county/city pair
# Processes in groups to avoid timeout
*/
DO $$
DECLARE
  v_county text;
  v_city text;
  v_written integer := 0;
  v_processed integer := 0;
BEGIN
  FOR v_county, v_city IN
    SELECT lc.county_name, lc.city
    FROM locations_cache lc
    WHERE lc.state = 'MI'
      AND NOT EXISTS (
        SELECT 1 FROM daily_state_features dsf
        WHERE dsf.feature_date = CURRENT_DATE
          AND dsf.state = 'MI'
          AND dsf.county_name = lc.county_name
          AND dsf.city = lc.city
      )
    ORDER BY lc.county_name, lc.city
    LIMIT 20
  LOOP
    BEGIN
      v_written := v_written + refresh_daily_state_feature_for_location(CURRENT_DATE, 'MI', v_county, v_city);
      v_processed := v_processed + 1;
    EXCEPTION WHEN OTHERS THEN
      RAISE NOTICE 'Failed: % / %: %', v_county, v_city, SQLERRM;
    END;
  END LOOP;
  RAISE NOTICE 'Processed % locations, wrote % features', v_processed, v_written;
END;
$$;