
-- Update the daily cron to use per-location processing for large states
-- instead of the set-based approach that runs out of disk space on 4M+ row tables
CREATE OR REPLACE FUNCTION refresh_daily_state_features_portable(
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
  v_written integer := 0;
  v_result integer;
  loc RECORD;
BEGIN
  FOR v_state IN
    SELECT DISTINCT lc.state
    FROM public.locations_cache AS lc
    WHERE NULLIF(upper(trim(p_state)), '') IS NULL
       OR lc.state = upper(trim(p_state))
    ORDER BY lc.state
  LOOP
    FOR loc IN
      SELECT county_name, city, listing_count
      FROM public.locations_cache
      WHERE state = v_state
      ORDER BY county_name, city
    LOOP
      SELECT generate_single_daily_feature(p_date, v_state, loc.county_name, loc.city, loc.listing_count) INTO v_result;
      v_written := v_written + COALESCE(v_result, 0);
    END LOOP;
  END LOOP;

  RETURN v_written;
END;
$function$;

REVOKE ALL ON FUNCTION refresh_daily_state_features_portable(date, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION refresh_daily_state_features_portable(date, text) TO service_role;

-- Reschedule the cron to use the portable version
SELECT cron.unschedule('daily-state-features')
WHERE EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'daily-state-features');

SELECT cron.schedule(
  'daily-state-features',
  '0 6 * * *',
  $$SELECT public.refresh_daily_state_features_portable(CURRENT_DATE, NULL);$$
);
