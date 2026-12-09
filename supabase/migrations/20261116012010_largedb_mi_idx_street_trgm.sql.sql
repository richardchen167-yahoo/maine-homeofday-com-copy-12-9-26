/*
# MI street trigram GIN index
# Creates GIN trigram index on "street" column of MI table (5M+ rows)
# This is a large index operation that may take several minutes
*/
CREATE INDEX IF NOT EXISTS idx_mi_stnam_trgm ON "MI" USING gin ("street" gin_trgm_ops);