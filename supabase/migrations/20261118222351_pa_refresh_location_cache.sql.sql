/*
# PA Location Cache Refresh
Scans the full PA table (5M+ rows) to build the city/county dropdown cache.
This is a SELECT GROUP BY — no WAL generated, safe to retry if timeout.
*/
SET statement_timeout = '600000';
SELECT * FROM setup_state_step3_cache('PA');
