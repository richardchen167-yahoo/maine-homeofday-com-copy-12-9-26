/*
# Fix State, County, and City selector data source

## Problem
The first location function selected from a chain of nested normalized views.
Although the database could read those views with an administrator connection,
the browser's RPC response was not producing location rows for the selector.

## Change
Replace `get_all_locations()` so it reads the three source tables directly:
- `homes` joined to `discovered_cities` for the first source
- `homes2` for Alaska parcel records
- `homes3` for Utah parcel records

The function still returns only distinct state, county, and city combinations,
so it does not expose property records or increase the selector payload.

## Security
- The function remains SECURITY DEFINER and read-only.
- EXECUTE remains limited to anon and authenticated roles.
- No table data is modified or deleted.
*/

CREATE OR REPLACE FUNCTION get_all_locations()
RETURNS TABLE (
  state text,
  county_name text,
  city text
)
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT DISTINCT
    dc.state,
    COALESCE(dc.county, '') AS county_name,
    h.county AS city
  FROM homes h
  INNER JOIN discovered_cities dc ON dc.name = h.county AND dc.active = true
  WHERE dc.state IS NOT NULL AND dc.state <> ''
    AND h.county IS NOT NULL AND h.county <> ''

  UNION

  SELECT DISTINCT
    h2.state,
    COALESCE(h2.county, '') AS county_name,
    h2.city
  FROM homes2 h2
  WHERE h2.state IS NOT NULL AND h2.state <> ''
    AND h2.county IS NOT NULL AND h2.county <> ''
    AND h2.city IS NOT NULL AND h2.city <> ''

  UNION

  SELECT DISTINCT
    h3."State" AS state,
    COALESCE(h3.county, '') AS county_name,
    h3.city
  FROM homes3 h3
  WHERE h3."State" IS NOT NULL AND h3."State" <> ''
    AND h3.county IS NOT NULL AND h3.county <> ''
    AND h3.city IS NOT NULL AND h3.city <> ''

  ORDER BY state, county_name, city;
$$;

GRANT EXECUTE ON FUNCTION get_all_locations() TO anon, authenticated;
