/*
# Prepare Massachusetts setup indexes

1. Purpose
- Add the first index required by the turnkey state setup before rebuilding the location cache.
- This avoids repeatedly scanning the entire Massachusetts table for location and neighbor lookups.

2. Modified tables
- `MA`: add a composite btree index over state, county, city, and OID.

3. Security
- No tables, columns, grants, or RLS policies are changed.

4. Important notes
- The index is idempotent and safe to rerun.
- No rows or user data are deleted or changed.
*/

CREATE INDEX IF NOT EXISTS idx_ma_state_county_city_oid
  ON public."MA" ("State", "County", "Post_City", "OID_");