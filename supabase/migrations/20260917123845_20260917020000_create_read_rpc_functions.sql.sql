/*
# Create RPC functions for new schema (part 2)

Read-only RPC functions that the frontend calls:
- get_all_locations: all distinct state/county/city from locations_cache
- get_ranked_locations: locations sorted by listing count
- get_total_homes_count: total count from cache
- count_homes_for_location: per-source counts for a location filter
- get_random_home: random home with photo from any source matching location
- search_homes: search all sources by city/state/address/content
*/

CREATE OR REPLACE FUNCTION get_all_locations()
RETURNS TABLE (state text, county_name text, city text)
LANGUAGE sql SECURITY DEFINER STABLE SET search_path = public AS $$
  SELECT state, county_name, city FROM locations_cache ORDER BY state, county_name, city;
$$;
GRANT EXECUTE ON FUNCTION get_all_locations() TO anon, authenticated;

CREATE OR REPLACE FUNCTION get_ranked_locations()
RETURNS TABLE (state text, county_name text, city text, listing_count bigint)
LANGUAGE sql SECURITY DEFINER STABLE SET search_path = public AS $$
  SELECT state, county_name, city, listing_count FROM locations_cache
  WHERE state <> '' AND city <> '' ORDER BY listing_count DESC, state, county_name, city;
$$;
GRANT EXECUTE ON FUNCTION get_ranked_locations() TO anon, authenticated;

CREATE OR REPLACE FUNCTION get_total_homes_count()
RETURNS bigint
LANGUAGE sql SECURITY DEFINER STABLE SET search_path = public AS $$
  SELECT COALESCE(total_count, 0) FROM home_counts_cache WHERE id = 1;
$$;
GRANT EXECUTE ON FUNCTION get_total_homes_count() TO anon, authenticated;

CREATE OR REPLACE FUNCTION count_homes_for_location(
  p_state text DEFAULT NULL,
  p_county_name text DEFAULT NULL,
  p_city text DEFAULT NULL
)
RETURNS TABLE (source text, total_count bigint)
LANGUAGE plpgsql SECURITY DEFINER STABLE SET search_path = public AS $$
BEGIN
  -- Use locations_cache for fast counts (pre-aggregated)
  RETURN QUERY SELECT 'all'::text, COALESCE(sum(listing_count), 0)::bigint
  FROM locations_cache
  WHERE (p_state IS NULL OR state = p_state)
    AND (p_county_name IS NULL OR county_name = p_county_name)
    AND (p_city IS NULL OR city ILIKE p_city);
END;
$$;
GRANT EXECUTE ON FUNCTION count_homes_for_location(text, text, text) TO anon, authenticated;

NOTIFY pgrst, 'reload schema';
