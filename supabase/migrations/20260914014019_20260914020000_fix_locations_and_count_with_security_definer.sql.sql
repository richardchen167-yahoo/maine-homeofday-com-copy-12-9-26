/*
# Fix all_locations view and total home count with SECURITY DEFINER functions

## Problem
1. The `all_locations` view uses `security_invoker = true` and chains through
   `homes1_normalized` (also `security_invoker = true`) which reads `homes` + 
   `discovered_cities`. The nested security_invoker chain can cause the anon 
   role to see no rows, making the State/County/City dropdowns empty.
2. The total home count (Box1) uses `count: 'exact'` on 250K+ rows across 3 views,
   which is slow and often returns 0 or times out from the client.

## Solution
1. Create `get_all_locations()` SECURITY DEFINER function that reads the 
   `all_locations` view with privileged access, returning distinct 
   state/county_name/city rows. Grant EXECUTE to anon + authenticated.
2. Create `get_total_homes_count()` SECURITY DEFINER function that returns 
   the sum of row counts across homes, homes2, and homes3 base tables.
   Grant EXECUTE to anon + authenticated.

## Security
- Both functions are read-only (SELECT only, no mutations)
- SECURITY DEFINER runs with the function owner's privileges (postgres), 
  bypassing RLS — this is intentional for read-only aggregate queries
- EXECUTE granted to anon + authenticated so the frontend can call them
- No sensitive data is exposed beyond what the views already expose

## Notes
- The `all_locations` view remains for direct SQL use; the RPC function 
  is the frontend entry point
- `get_total_homes_count` counts base tables (homes + homes2 + homes3) 
  to get the true total of ~250K
*/

-- =========================================================
-- 1. get_all_locations() — returns all distinct state/county/city combos
-- =========================================================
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
    al.state,
    al.county_name,
    al.city
  FROM all_locations al
  ORDER BY al.state, al.county_name, al.city;
$$;

GRANT EXECUTE ON FUNCTION get_all_locations() TO anon, authenticated;

-- =========================================================
-- 2. get_total_homes_count() — returns total row count across all 3 base tables
-- =========================================================
CREATE OR REPLACE FUNCTION get_total_homes_count()
RETURNS bigint
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT
    (SELECT count(*) FROM homes) +
    (SELECT count(*) FROM homes2) +
    (SELECT count(*) FROM homes3);
$$;

GRANT EXECUTE ON FUNCTION get_total_homes_count() TO anon, authenticated;
