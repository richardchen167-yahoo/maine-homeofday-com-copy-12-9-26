/*
# Fix refresh_locations_cache for NULL cities

## Summary
The refresh_locations_cache function produced duplicate-key errors when a
state table had rows with NULL city values. GROUP BY trim(city) returns NULL
for NULL cities, but the INSERT's COALESCE maps those NULLs to '', creating
duplicate (state, county, '') entries when multiple counties have NULL-city rows.

Fix: use COALESCE in the GROUP BY itself so NULL cities are grouped as ''
consistently. Also fix the branch in the ELSE loop (all states).
*/

CREATE OR REPLACE FUNCTION refresh_locations_cache(p_state text DEFAULT NULL)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $func$
DECLARE
  v_state text;
  v_table_exists boolean;
BEGIN
  IF p_state IS NOT NULL THEN
    v_state := upper(trim(p_state));
    SELECT EXISTS (
      SELECT 1 FROM information_schema.tables
      WHERE table_schema = 'public' AND table_name = v_state
    ) INTO v_table_exists;
    IF NOT v_table_exists THEN
      RAISE NOTICE 'No data table found for state %', v_state;
      RETURN;
    END IF;
    DELETE FROM locations_cache WHERE state = v_state;
    EXECUTE format(
      $sql$INSERT INTO locations_cache (state, county_name, city, listing_count)
       SELECT
         '%s' AS state,
         COALESCE(trim(source_county), '') AS county_name,
         COALESCE(trim(city), '') AS city,
         COUNT(*)::bigint AS listing_count
       FROM %I
       WHERE source_county IS NOT NULL AND latitude IS NOT NULL AND longitude IS NOT NULL
       GROUP BY COALESCE(trim(source_county), ''), COALESCE(trim(city), '')$sql$,
      v_state, v_state
    );
  ELSE
    FOR v_state IN
      SELECT DISTINCT upper(trim(state)) AS st
      FROM state_listing_urls
      WHERE upper(trim(state)) IN (
        SELECT table_name FROM information_schema.tables
        WHERE table_schema = 'public' AND table_type = 'BASE TABLE'
      )
    LOOP
      DELETE FROM locations_cache WHERE state = v_state;
      EXECUTE format(
        $sql$INSERT INTO locations_cache (state, county_name, city, listing_count)
         SELECT
           '%s' AS state,
           COALESCE(trim(source_county), '') AS county_name,
           COALESCE(trim(city), '') AS city,
           COUNT(*)::bigint AS listing_count
         FROM %I
         WHERE source_county IS NOT NULL AND latitude IS NOT NULL AND longitude IS NOT NULL
         GROUP BY COALESCE(trim(source_county), ''), COALESCE(trim(city), '')$sql$,
        v_state, v_state
      );
    END LOOP;
  END IF;
END;
$func$;
GRANT EXECUTE ON FUNCTION refresh_locations_cache(text) TO service_role;
