/*
# MI city trigram GIN index
# Creates GIN trigram index on "city" column of MI table (5M+ rows)
*/
CREATE INDEX IF NOT EXISTS idx_mi_postcity_trgm ON "MI" USING gin ("city" gin_trgm_ops);