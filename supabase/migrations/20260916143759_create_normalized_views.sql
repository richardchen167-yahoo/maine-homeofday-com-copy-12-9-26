/*
# Create normalized views: homes1, homes2, homes3 + all_locations

1. homes1_normalized: joins homes to discovered_cities for state/county mapping
2. homes2_normalized: Alaska parcel data with rich content generation
3. homes3_normalized: Utah parcel data (no Lot_Size/Appraised_Total_Value)
4. all_locations: union of all 3 sources for location dropdown
*/

DROP VIEW IF EXISTS all_locations;
DROP VIEW IF EXISTS homes1_normalized;
DROP VIEW IF EXISTS homes2_normalized;
DROP VIEW IF EXISTS homes3_normalized;

CREATE OR REPLACE VIEW homes1_normalized AS
SELECT h.id::text AS id, h.date, h.content, h.county,
  COALESCE(dc.state, '') AS state, COALESCE(dc.county, '') AS county_name,
  h.image_url, h.image_url2, h.image_url3, h.listing_url, h.created_at
FROM homes h
LEFT JOIN discovered_cities dc ON dc.name = h.county AND dc.active = true;
ALTER VIEW homes1_normalized SET (security_invoker = true);
GRANT SELECT ON homes1_normalized TO anon, authenticated;

CREATE VIEW homes2_normalized AS
SELECT id::text AS id, NULL::date AS date,
  (COALESCE("Property_Type", 'Residential') || ' property at ' || COALESCE("Full_Address", 'Unknown address') ||
   CASE WHEN "Lot_Size" IS NOT NULL AND "Lot_Size" != '' THEN ' on a ' || "Lot_Size" || ' sq ft lot' ELSE '' END ||
   '. Appraised at $' || TO_CHAR(COALESCE("Appraised_Total_Value", 0), 'FM999,999,999') ||
   CASE WHEN "Appraised_Building_Value" IS NOT NULL AND "Appraised_Building_Value" > 0
     THEN ' (building: $' || TO_CHAR("Appraised_Building_Value", 'FM999,999,999') || ')' ELSE '' END ||
   '. Property class: ' || COALESCE("Land_Use", 'Unknown') ||
   '. Assessment year: ' || COALESCE("Appraisal_Year"::text, 'Unknown') ||
   '. Located in ' || COALESCE(city, 'Unknown') || ', ' || COALESCE(state, 'Unknown') ||
   ' (' || COALESCE(county, 'Unknown') || ').'
  ) AS content,
  COALESCE(city, 'Unknown') AS county,
  COALESCE(state, 'Unknown') AS state,
  COALESCE(county, 'Unknown') AS county_name,
  "streetviewurl1" AS image_url, "streetviewurl2" AS image_url2, "streetviewurl3" AS image_url3,
  NULL::text AS listing_url,
  "DateUpdate" AS created_at
FROM homes2
WHERE "streetviewurl1" IS NOT NULL AND "Property_Type" = 'Residential';
ALTER VIEW homes2_normalized SET (security_invoker = true);
GRANT SELECT ON homes2_normalized TO anon, authenticated;

CREATE VIEW homes3_normalized AS
SELECT id::text AS id, NULL::date AS date,
  ('Property at ' || COALESCE("Full_Address", 'Unknown address') ||
   CASE WHEN "OWN_TYPE" IS NOT NULL THEN '. Ownership: ' || "OWN_TYPE" ELSE '' END ||
   '. Parcel year: ' || COALESCE("ParcelYear"::text, 'Unknown') ||
   '. Located in ' || COALESCE(city, 'Unknown') || ', ' || COALESCE("State", 'Unknown') ||
   ' (' || COALESCE(county, 'Unknown') || ' County).'
  ) AS content,
  COALESCE(city, 'Unknown') AS county,
  COALESCE("State", 'Unknown') AS state,
  COALESCE(county, 'Unknown') AS county_name,
  "streetviewurl1" AS image_url, "streetviewurl2" AS image_url2, "streetviewurl3" AS image_url3,
  NULL::text AS listing_url,
  "DateUpdate" AS created_at
FROM homes3
WHERE "streetviewurl1" IS NOT NULL;
ALTER VIEW homes3_normalized SET (security_invoker = true);
GRANT SELECT ON homes3_normalized TO anon, authenticated;

CREATE OR REPLACE VIEW all_locations AS
SELECT DISTINCT state, county_name, county AS city FROM (
  SELECT state, county_name, county FROM homes1_normalized WHERE state != '' AND county != ''
  UNION ALL
  SELECT state, county_name, county FROM homes2_normalized WHERE state != '' AND county != ''
  UNION ALL
  SELECT state, county_name, county FROM homes3_normalized WHERE state != '' AND county != ''
) combined
ORDER BY state, county_name, city;
ALTER VIEW all_locations SET (security_invoker = true);
GRANT SELECT ON all_locations TO anon, authenticated;
