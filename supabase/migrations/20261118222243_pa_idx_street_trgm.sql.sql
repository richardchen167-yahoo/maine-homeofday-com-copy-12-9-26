/*
# PA Street Trigram Index
Creates GIN trigram index on PA.street column for fuzzy street name search.
This is a large index on a 5M+ row table and may take several minutes.
*/
SET statement_timeout = '600000';
CREATE INDEX IF NOT EXISTS idx_pa_stnam_trgm ON "PA" USING gin ("street" gin_trgm_ops);
