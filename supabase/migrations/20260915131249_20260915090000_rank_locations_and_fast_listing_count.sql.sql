/*
# Rank locations by listings and make the total count fast

## Summary
1. Adds `get_ranked_locations()`, a read-only location catalog that returns
   each state/county/city combination with its listing count across homes1,
   homes2, and homes3. The frontend uses this count to choose the most
   populated county and city when a user selects a state or county.
2. Rewrites `get_total_homes_count()` to use PostgreSQL's maintained table row
   estimates instead of scanning more than 250,000 rows on every page load.

## Security
- Both functions are SECURITY DEFINER and read-only.
- EXECUTE is granted to anon and authenticated users.
*/

CREATE OR REPLACE FUNCTION get_ranked_locations()
RETURNS TABLE (
  state text,
  county_name text,
  city text,
  listing_count bigint
)
LANGUAGE sql
SECURITY DEFINER STABLE SET search_path = public
AS $$
  SELECT state, county_name, city, sum(cnt)::bigint AS listing_count
  FROM (
    SELECT
      COALESCE(dc.state, '')::text AS state,
      COALESCE(dc.county, '')::text AS county_name,
      h.county::text AS city,
      count(*)::bigint AS cnt
    FROM homes h
    INNER JOIN discovered_cities dc ON dc.name = h.county AND dc.active = true
    WHERE h.image_url IS NOT NULL
    GROUP BY dc.state, dc.county, h.county

    UNION ALL

    SELECT
      h2.state::text AS state,
      h2.county::text AS county_name,
      h2.city::text AS city,
      count(*)::bigint AS cnt
    FROM homes2 h2
    WHERE h2."streetviewurl1" IS NOT NULL
    GROUP BY h2.state, h2.county, h2.city

    UNION ALL

    SELECT
      h3."State"::text AS state,
      h3.county::text AS county_name,
      h3.city::text AS city,
      count(*)::bigint AS cnt
    FROM homes3 h3
    WHERE h3."streetviewurl1" IS NOT NULL
    GROUP BY h3."State", h3.county, h3.city
  ) locations
  WHERE state <> '' AND city <> ''
  GROUP BY state, county_name, city
  ORDER BY sum(cnt) DESC, state, county_name, city;
$$;

GRANT EXECUTE ON FUNCTION get_ranked_locations() TO anon, authenticated;

CREATE OR REPLACE FUNCTION get_total_homes_count()
RETURNS bigint
LANGUAGE sql
SECURITY DEFINER STABLE SET search_path = public
AS $$
  SELECT COALESCE(SUM(GREATEST(c.reltuples, 0)::bigint), 0)::bigint
  FROM pg_class c
  INNER JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'public'
    AND c.relname IN ('homes', 'homes2', 'homes3');
$$;

GRANT EXECUTE ON FUNCTION get_total_homes_count() TO anon, authenticated;
NOTIFY pgrst, 'reload schema';
