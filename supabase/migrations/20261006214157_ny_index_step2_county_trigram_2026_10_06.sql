/*
# NY index step 2D — county-name search index

1. Purpose
- Adds trigram search support for county-name lookups.
2. Data safety
- Creates an index only; no listing data is modified.
- Safe to retry with IF NOT EXISTS.
3. Important note
- The coordinate index remains a separate operation.
*/
CREATE INDEX IF NOT EXISTS idx_ny_county_trgm
ON public."NY" USING gin ("County" gin_trgm_ops);