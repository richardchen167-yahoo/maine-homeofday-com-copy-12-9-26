/*
# NY index step 2A — composite location index

1. Purpose
- Adds the first, smallest setup index for the NY listing table.
- Supports state, county, city, and listing-order lookups used by location browsing.
2. Data safety
- Creates an index only; no rows or columns are changed.
- Uses IF NOT EXISTS so the operation is safe to retry.
3. Important note
- Trigram and latitude/longitude indexes remain separate follow-up operations.
*/
CREATE INDEX IF NOT EXISTS idx_ny_state_county_city_oid
ON public."NY" ("State", "County", "Post_City", "OID_");