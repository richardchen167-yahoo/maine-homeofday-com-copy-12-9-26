/*
# NC: Populate locations cache from real 6M+ row data

Direct INSERT into locations_cache from the NC table aggregation.
This bypasses the function call timeout.
*/

DELETE FROM locations_cache WHERE state = 'NC';

INSERT INTO locations_cache (state, county_name, city, listing_count)
SELECT trim("State"), trim("County"), trim("Post_City"), COUNT(*)::bigint
FROM "NC"
WHERE "State" IS NOT NULL AND "County" IS NOT NULL AND "Post_City" IS NOT NULL
GROUP BY trim("State"), trim("County"), trim("Post_City")
ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = EXCLUDED.listing_count;

SELECT count(*) as cache_rows, sum(listing_count) as total_cached FROM locations_cache WHERE state = 'NC';