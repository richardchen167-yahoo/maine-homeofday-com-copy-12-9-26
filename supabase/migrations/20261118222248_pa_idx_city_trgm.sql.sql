/*
# PA City Trigram Index
Creates GIN trigram index on PA.city column for fuzzy city name search.
Large index on 5M+ row table.
*/
SET statement_timeout = '600000';
CREATE INDEX IF NOT EXISTS idx_pa_postcity_trgm ON "PA" USING gin ("city" gin_trgm_ops);
