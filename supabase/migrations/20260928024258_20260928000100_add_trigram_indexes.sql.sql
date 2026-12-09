/*
# Add trigram indexes for fast substring search on TX

## Purpose
Enable fast ILIKE '%term%' substring search on TX address/street/city/county
columns using pg_trgm GIN indexes. This makes address search within a state
fast (sub-second) without requiring full-table scans.

## New indexes (TX table)
- GIN trigram index on "StNam_Full" (street name substring search)
- GIN trigram index on "Post_City" (city substring search)
- GIN trigram index on "County" (county substring search)
- GIN trigram index on a concatenated address expression (full-address substring search)

## Notes
- Uses IF NOT EXISTS so it is safe to re-run.
- pg_trgm is enabled (CREATE EXTENSION IF NOT EXISTS).
*/

CREATE EXTENSION IF NOT EXISTS pg_trgm;

CREATE INDEX IF NOT EXISTS idx_tx_stnam_trgm
  ON public."TX" USING gin ("StNam_Full" gin_trgm_ops);

CREATE INDEX IF NOT EXISTS idx_tx_postcity_trgm
  ON public."TX" USING gin ("Post_City" gin_trgm_ops);

CREATE INDEX IF NOT EXISTS idx_tx_county_trgm
  ON public."TX" USING gin ("County" gin_trgm_ops);

CREATE INDEX IF NOT EXISTS idx_tx_fulladdr_trgm
  ON public."TX" USING gin (
    (COALESCE("AddNo_Full"::text, '') || ' ' ||
     COALESCE("StNam_Full", '') || ', ' ||
     COALESCE("Post_City", '') || ', ' ||
     COALESCE("State", '') || ' ' ||
     COALESCE("Zip_Code"::text, '')) gin_trgm_ops
  );
