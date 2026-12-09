/*
# Add portable daily feature rotation

1. Purpose
- Creates one daily featured listing for every registered state/county/city location with usable coordinates.
- Replaces the project-specific edge-function cron dependency with a database-native scheduled refresh.
- Keeps North Carolina's current data and frontend behavior intact while allowing any future state registered in locations_cache to participate automatically.

2. New function
- `refresh_daily_state_features(p_date, p_state)`: loops through cached locations for one state or all registered states and calls the existing state-agnostic location selector.
- The existing primary key prevents duplicate rows for the same date, state, county, and city.

3. Scheduling
- Replaces the old `daily-state-features` cron job, which pointed to a hard-coded project URL and token.
- Schedules the database function at 06:00 UTC every day.

4. Security
- The refresh function is SECURITY DEFINER with a fixed public search_path.
- Execution is restricted to service_role; pg_cron invokes it inside the database.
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
  v_location record;
  v_written integer := 0;
  v_state text := NULLIF(upper(trim(p_state)), '');
BEGIN
  FOR v_location IN
    SELECT DISTINCT lc.state, lc.county_name, lc.city
    FROM public.locations_cache AS lc
    WHERE v_state IS NULL OR lc.state = v_state
    ORDER BY lc.state, lc.county_name, lc.city
  LOOP
    v_written := v_written + public.refresh_daily_state_feature_for_location(
      p_date,
      v_location.state,
      v_location.county_name,
      v_location.city
    );
  END LOOP;

  RETURN v_written;
END;
$function$;

REVOKE ALL ON FUNCTION public.refresh_daily_state_features(date, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.refresh_daily_state_features(date, text) TO service_role;

CREATE EXTENSION IF NOT EXISTS pg_cron;

SELECT cron.unschedule('daily-state-features')
WHERE EXISTS (
  SELECT 1 FROM cron.job WHERE jobname = 'daily-state-features'
);

SELECT cron.schedule(
  'daily-state-features',
  '0 6 * * *',
  $$SELECT public.refresh_daily_state_features(CURRENT_DATE, NULL);$$
);

NOTIFY pgrst, 'reload schema';