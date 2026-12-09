/*
# Fix refresh_locations_cache — missing state column in SELECT

## Summary
Fixes the refresh_locations_cache function: the INSERT targets 4 columns
(state, county_name, city, listing_count) but the SELECT only provided 3
expressions, missing the state column. This is the known lesson 13c bug.

## Changes
- Adds v_state as the first SELECT expression in both the single-state and
  multi-state branches of refresh_locations_cache.
- Also applies COALESCE(trim("city"), '') to handle NULL city values (lesson 13a).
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
      'INSERT INTO locations_cache (state, county_name, city, listing_count)
       SELECT $1, COALESCE(trim("source_county"), ''''), COALESCE(trim("city"), ''''), COUNT(*)::bigint
       FROM %I
       WHERE "source_county" IS NOT NULL AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
       GROUP BY trim("source_county"), trim("city")',
      v_state
    ) USING v_state;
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
        'INSERT INTO locations_cache (state, county_name, city, listing_count)
         SELECT $1, COALESCE(trim("source_county"), ''''), COALESCE(trim("city"), ''''), COUNT(*)::bigint
         FROM %I
         WHERE "source_county" IS NOT NULL AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
         GROUP BY trim("source_county"), trim("city")',
        v_state
      ) USING v_state;
    END LOOP;
  END IF;
END;
$func$;

GRANT EXECUTE ON FUNCTION refresh_locations_cache(text) TO service_role;

NOTIFY pgrst, 'reload schema';