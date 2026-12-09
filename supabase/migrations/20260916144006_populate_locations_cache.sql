/*
# Populate locations_cache with listing counts from all 3 sources

Inserts all distinct state/county/city combinations from homes2 and homes3
(homes1 is empty until seeded by the edge function) and computes listing counts.
*/

INSERT INTO locations_cache (state, county_name, city, listing_count)
SELECT state, county_name, city, sum(cnt)::bigint AS listing_count FROM (
  SELECT h2.state::text AS state, h2.county::text AS county_name, h2.city::text AS city, count(*)::bigint AS cnt
  FROM homes2 h2 WHERE h2."streetviewurl1" IS NOT NULL AND h2.state IS NOT NULL AND h2.state <> '' AND h2.city IS NOT NULL AND h2.city <> ''
  GROUP BY h2.state, h2.county, h2.city
  UNION ALL
  SELECT h3."State"::text AS state, h3.county::text AS county_name, h3.city::text AS city, count(*)::bigint AS cnt
  FROM homes3 h3 WHERE h3."streetviewurl1" IS NOT NULL AND h3."State" IS NOT NULL AND h3."State" <> '' AND h3.city IS NOT NULL AND h3.city <> ''
  GROUP BY h3."State", h3.county, h3.city
) combined
GROUP BY state, county_name, city
ON CONFLICT DO NOTHING;
