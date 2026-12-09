/*
# PA County Trigram Index
Creates GIN trigram index on PA.source_county column for fuzzy county name search.
*/
SET statement_timeout = '600000';
CREATE INDEX IF NOT EXISTS idx_pa_county_trgm ON "PA" USING gin ("source_county" gin_trgm_ops);
