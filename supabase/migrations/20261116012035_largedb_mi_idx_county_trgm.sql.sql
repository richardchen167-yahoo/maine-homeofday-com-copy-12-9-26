/*
# MI county trigram GIN index
# Creates GIN trigram index on "source_county" column of MI table (5M+ rows)
*/
CREATE INDEX IF NOT EXISTS idx_mi_county_trgm ON "MI" USING gin ("source_county" gin_trgm_ops);