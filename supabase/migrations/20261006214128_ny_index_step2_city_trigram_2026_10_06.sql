/*
# NY index step 2C — city-name search index

1. Purpose
- Adds trigram search support for city-name lookups.
2. Data safety
- Creates an index only; no listing data is modified.
- Safe to retry with IF NOT EXISTS.
3. Important note
- County and coordinate indexes remain separate operations.
*/
CREATE INDEX IF NOT EXISTS idx_ny_postcity_trgm
ON public."NY" USING gin ("Post_City" gin_trgm_ops);