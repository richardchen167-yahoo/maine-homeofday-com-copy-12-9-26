/*
# NC: Generate daily features for all NC counties (today)

For each county, picks the listing with the lowest OID_ that has lat/lon.
Uses a direct INSERT...SELECT approach for speed on 6M+ rows.
*/

DELETE FROM daily_state_features WHERE state = 'NC' AND feature_date = CURRENT_DATE;

INSERT INTO daily_state_features (feature_date, state, county_name, city, home_id, content, latitude, longitude)
SELECT CURRENT_DATE, 'NC', t.county_name, t.county_name as city,
  t.home_id, t.content, t.latitude, t.longitude
FROM (
  SELECT DISTINCT ON (trim("County"))
    trim("County") as county_name,
    "OID_"::text as home_id,
    concat(COALESCE("AddNo_Full"::text, ''), ' ', COALESCE("StNam_Full", ''), ', ', COALESCE("Post_City", ''), ', ', COALESCE("State", ''), ' ', COALESCE("Zip_Code"::text, '')) as content,
    "Latitude" as latitude,
    "Longitude" as longitude
  FROM "NC"
  WHERE "Latitude" IS NOT NULL AND "Longitude" IS NOT NULL
  ORDER BY trim("County"), "OID_"
) t;