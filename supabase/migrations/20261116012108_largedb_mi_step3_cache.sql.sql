/*
# MI locations cache refresh
# Scans the full MI table (5M+ rows) to populate locations_cache
# with county/city grouping and counts. This is a heavy operation.
*/
SELECT refresh_locations_cache('MI');