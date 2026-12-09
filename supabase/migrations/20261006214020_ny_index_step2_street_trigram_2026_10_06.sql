/*
# NY index step 2B — street-name search index

1. Purpose
- Adds trigram search support for the street-name field used by address searches.
2. Data safety
- Creates an index only; no listing data is modified.
- Safe to retry because the index name is guarded with IF NOT EXISTS.
3. Important note
- City, county, and coordinate indexes remain separate operations.
*/
CREATE INDEX IF NOT EXISTS idx_ny_stnam_trgm
ON public."NY" USING gin ("StNam_Full" gin_trgm_ops);