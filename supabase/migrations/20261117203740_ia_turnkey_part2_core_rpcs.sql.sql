/*
# Iowa IA Turnkey Setup Part 2: Core RPC Functions
Creates resolve_state_from_zip, refresh_locations_cache, get_all_locations,
get_ranked_locations, get_total_homes_count, count_homes_for_location.
*/

CREATE OR REPLACE FUNCTION resolve_state_from_zip(p_zip text)
RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
  SELECT state FROM zip_to_state WHERE zip_code = trim(p_zip)
  UNION ALL
  SELECT state FROM zip_to_state WHERE zip_code = left(trim(p_zip), 3)
  LIMIT 1;
$$;
GRANT EXECUTE ON FUNCTION resolve_state_from_zip(text) TO anon, authenticated;

CREATE OR REPLACE FUNCTION refresh_locations_cache(p_state text DEFAULT NULL)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $func$
DECLARE
  v_state text;
  v_table_exists boolean;
BEGIN
  IF p_state IS NOT NULL THEN
    v_state := upper(trim(p_state));
    SELECT EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema = 'public' AND table_name = v_state) INTO v_table_exists;
    IF NOT v_table_exists THEN RAISE NOTICE 'No data table found for state %', v_state; RETURN; END IF;
    DELETE FROM locations_cache WHERE state = v_state;
    EXECUTE format(
      'INSERT INTO locations_cache (state, county_name, city, listing_count)
       SELECT $1, COALESCE(trim("source_county"), ''''), COALESCE(trim("city"), ''''), COUNT(*)::bigint
       FROM %I WHERE "source_county" IS NOT NULL AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
       GROUP BY trim("source_county"), trim("city")',
      v_state) USING v_state;
  ELSE
    FOR v_state IN SELECT DISTINCT upper(trim(state)) AS st FROM state_listing_urls
      WHERE upper(trim(state)) IN (SELECT table_name FROM information_schema.tables WHERE table_schema = 'public' AND table_type = 'BASE TABLE')
    LOOP
      DELETE FROM locations_cache WHERE state = v_state;
      EXECUTE format(
        'INSERT INTO locations_cache (state, county_name, city, listing_count)
         SELECT $1, COALESCE(trim("source_county"), ''''), COALESCE(trim("city"), ''''), COUNT(*)::bigint
         FROM %I WHERE "source_county" IS NOT NULL AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
         GROUP BY trim("source_county"), trim("city")',
        v_state) USING v_state;
    END LOOP;
  END IF;
END;
$func$;
GRANT EXECUTE ON FUNCTION refresh_locations_cache(text) TO service_role;

CREATE OR REPLACE FUNCTION get_all_locations(p_state text DEFAULT NULL)
RETURNS TABLE (state text, county_name text, city text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
  SELECT lc.state, lc.county_name, lc.city FROM locations_cache lc
  WHERE (p_state IS NULL OR lc.state = upper(trim(p_state)))
  ORDER BY lc.state, lc.county_name, lc.city;
$$;
GRANT EXECUTE ON FUNCTION get_all_locations(text) TO anon, authenticated;

CREATE OR REPLACE FUNCTION get_ranked_locations(p_state text DEFAULT NULL)
RETURNS TABLE (state text, county_name text, city text, listing_count bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
  SELECT lc.state, lc.county_name, lc.city, lc.listing_count FROM locations_cache lc
  WHERE (p_state IS NULL OR lc.state = upper(trim(p_state)))
  ORDER BY lc.listing_count DESC, lc.state, lc.county_name, lc.city;
$$;
GRANT EXECUTE ON FUNCTION get_ranked_locations(text) TO anon, authenticated;

CREATE OR REPLACE FUNCTION get_total_homes_count(p_state text DEFAULT NULL)
RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
  SELECT COALESCE(SUM(listing_count), 0)::bigint FROM locations_cache
  WHERE (p_state IS NULL OR state = upper(trim(p_state)));
$$;
GRANT EXECUTE ON FUNCTION get_total_homes_count(text) TO anon, authenticated;

CREATE OR REPLACE FUNCTION count_homes_for_location(
  p_state text DEFAULT NULL, p_county_name text DEFAULT NULL, p_city text DEFAULT NULL
)
RETURNS TABLE (source text, total_count bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $function$
  SELECT 'homes1'::text AS source, COALESCE(SUM(lc.listing_count), 0)::bigint AS total_count
  FROM public.locations_cache lc
  WHERE (p_state IS NULL OR lc.state = upper(trim(p_state)))
    AND (p_county_name IS NULL OR lc.county_name = trim(p_county_name))
    AND (
      NULLIF(lower(trim(p_city)), '') IS NULL
      OR lower(trim(p_city)) IN ('not stated', 'unknown', 'n/a')
      OR NOT EXISTS (SELECT 1 FROM public.locations_cache usable WHERE usable.state = upper(trim(p_state)) AND usable.county_name = trim(p_county_name) AND usable.city IS NOT NULL AND lower(trim(usable.city)) NOT IN ('', 'not stated', 'unknown', 'n/a'))
      OR lc.city = trim(p_city)
    );
$function$;
GRANT EXECUTE ON FUNCTION count_homes_for_location(text, text, text) TO anon, authenticated;