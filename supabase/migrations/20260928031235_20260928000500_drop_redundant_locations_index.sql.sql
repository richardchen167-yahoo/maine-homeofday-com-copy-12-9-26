-- Drop redundant locations_cache index (duplicate of locations_cache_state_county_city_idx)
DROP INDEX IF EXISTS public.locations_cache_state_location_idx;
