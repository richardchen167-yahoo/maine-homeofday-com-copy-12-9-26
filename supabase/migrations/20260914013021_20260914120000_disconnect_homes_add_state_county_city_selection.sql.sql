/*
# Disconnect from homes table — use homes1, homes2, homes3 normalized views
# Expand dynamic selection to State, County, and City

## Summary
1. Adds `county` column to `discovered_cities`.
2. Inserts missing homes cities (Chicago, Detroit, etc.) into `discovered_cities`.
3. Creates `homes1_normalized` view from `homes` with state + county_name.
4. Drops and recreates `homes2_normalized` and `homes3_normalized` to add
   state + county_name + city columns (column layout changes, so DROP required).
5. Creates `all_locations` view for State → County → City cascade dropdown.

## Security
- All views use SECURITY INVOKER; anon + authenticated SELECT granted.
*/

-- 1. Add county column to discovered_cities
ALTER TABLE discovered_cities ADD COLUMN IF NOT EXISTS county text;

-- 2. Insert missing cities from homes table into discovered_cities
INSERT INTO discovered_cities (name, state, county, source)
VALUES
  ('Chicago', 'IL', 'Cook', 'manual'),
  ('Detroit', 'MI', 'Wayne', 'manual'),
  ('New York', 'NY', 'New York', 'manual'),
  ('Philadelphia', 'PA', 'Philadelphia', 'manual'),
  ('Phoenix', 'AZ', 'Maricopa', 'manual'),
  ('San Francisco', 'CA', 'San Francisco', 'manual'),
  ('Seattle', 'WA', 'King', 'manual'),
  ('St. Paul', 'MN', 'Ramsey', 'manual'),
  ('Norfolk', 'VA', 'Norfolk City', 'manual'),
  ('Los Angeles', 'CA', 'Los Angeles', 'manual'),
  ('Bridgeport', 'CT', 'Fairfield', 'manual'),
  ('Hartford', 'CT', 'Hartford', 'manual'),
  ('New Haven', 'CT', 'New Haven', 'manual'),
  ('New London', 'CT', 'New London', 'manual'),
  ('Norwalk', 'CT', 'Fairfield', 'manual'),
  ('Stamford', 'CT', 'Fairfield', 'manual'),
  ('Danbury', 'CT', 'Fairfield', 'manual'),
  ('Bristol', 'CT', 'Hartford', 'manual'),
  ('Meriden', 'CT', 'New Haven', 'manual'),
  ('Middletown', 'CT', 'Middlesex', 'manual'),
  ('Waterbury', 'CT', 'New Haven', 'manual')
ON CONFLICT (name, state) DO UPDATE SET county = EXCLUDED.county;

-- Update existing discovered_cities rows with NULL county
UPDATE discovered_cities SET county = 'Cook' WHERE state = 'IL' AND county IS NULL;
UPDATE discovered_cities SET county = 'Fairfield' WHERE state = 'CT' AND county IS NULL AND name IN ('Ashford','Fairfield','Easton','Monroe','Trumbull','Wallingford');
UPDATE discovered_cities SET county = 'Hartford' WHERE state = 'CT' AND county IS NULL AND name IN ('Bolton','Hartland','Simsbury');
UPDATE discovered_cities SET county = 'New London' WHERE state = 'CT' AND county IS NULL AND name IN ('East Windsor','Stonington');
UPDATE discovered_cities SET county = 'Windham' WHERE state = 'CT' AND county IS NULL AND name IN ('Killingly','Plainfield');
UPDATE discovered_cities SET county = 'Litchfield' WHERE state = 'CT' AND county IS NULL AND name IN ('Torrington');
UPDATE discovered_cities SET county = 'New Haven' WHERE state = 'CT' AND county IS NULL AND name IN ('East Haven','Guilford');
UPDATE discovered_cities SET county = 'Plymouth' WHERE state = 'CT' AND county IS NULL AND name IN ('Plymouth');
UPDATE discovered_cities SET county = 'Tolland' WHERE state = 'CT' AND county IS NULL AND name IN ('Tolland');

-- 3. Drop old views (column layout changes require DROP + CREATE, not OR REPLACE)
DROP VIEW IF EXISTS homes2_normalized;
DROP VIEW IF EXISTS homes3_normalized;

-- 4. Create homes1_normalized (from homes table)
CREATE OR REPLACE VIEW homes1_normalized AS
SELECT
  h.id::text AS id,
  h.date,
  h.content,
  h.county,
  COALESCE(dc.state, '') AS state,
  COALESCE(dc.county, '') AS county_name,
  h.image_url,
  h.image_url2,
  h.image_url3,
  h.listing_url,
  h.created_at
FROM homes h
LEFT JOIN discovered_cities dc ON dc.name = h.county;

ALTER VIEW homes1_normalized SET (security_invoker = true);
GRANT SELECT ON homes1_normalized TO anon, authenticated;

-- 5. Recreate homes2_normalized with state + county_name + city
CREATE VIEW homes2_normalized AS
SELECT
  id::text AS id,
  NULL::date AS date,
  (
    COALESCE("Property_Type", 'Residential') || ' property at ' ||
    COALESCE("Full_Address", 'Unknown address') ||
    CASE WHEN "Lot_Size" IS NOT NULL AND "Lot_Size" != ''
      THEN ' on a ' || "Lot_Size" || ' sq ft lot'
      ELSE ''
    END ||
    '. Appraised at $' || TO_CHAR(COALESCE("Appraised_Total_Value", 0), 'FM999,999,999') ||
    CASE WHEN "Appraised_Building_Value" IS NOT NULL AND "Appraised_Building_Value" > 0
      THEN ' (building: $' || TO_CHAR("Appraised_Building_Value", 'FM999,999,999') || ')'
      ELSE ''
    END ||
    '. Property class: ' || COALESCE("Land_Use", 'Unknown') ||
    '. Assessment year: ' || COALESCE("Appraisal_Year"::text, 'Unknown') ||
    '. Located in ' || COALESCE(city, 'Unknown') || ', ' || COALESCE(state, 'Unknown') ||
    ' (' || COALESCE(county, 'Unknown') || ').'
  ) AS content,
  COALESCE(city, 'Unknown') AS county,
  COALESCE(state, 'Unknown') AS state,
  COALESCE(county, 'Unknown') AS county_name,
  "streetviewurl1" AS image_url,
  "streetviewurl2" AS image_url2,
  "streetviewurl3" AS image_url3,
  NULL::text AS listing_url,
  "DateUpdate" AS created_at
FROM homes2
WHERE "streetviewurl1" IS NOT NULL
  AND "Property_Type" = 'Residential';

ALTER VIEW homes2_normalized SET (security_invoker = true);
GRANT SELECT ON homes2_normalized TO anon, authenticated;

-- 6. Recreate homes3_normalized with state + county_name + city
CREATE VIEW homes3_normalized AS
SELECT
  id::text AS id,
  NULL::date AS date,
  (
    'Property at ' || COALESCE("Full_Address", 'Unknown address') ||
    CASE WHEN "Lot_Size" IS NOT NULL AND "Lot_Size" != ''
      THEN ' on a ' || "Lot_Size" || ' sq ft lot'
      ELSE ''
    END ||
    CASE WHEN "Appraised_Total_Value" IS NOT NULL AND "Appraised_Total_Value" != ''
      THEN '. Appraised at $' || "Appraised_Total_Value"
      ELSE ''
    END ||
    CASE WHEN "Property_Type" IS NOT NULL
      THEN '. Property type: ' || "Property_Type"
      ELSE ''
    END ||
    CASE WHEN "Land_Use" IS NOT NULL
      THEN '. Land use: ' || "Land_Use"
      ELSE ''
    END ||
    CASE WHEN "OWN_TYPE" IS NOT NULL
      THEN '. Ownership: ' || "OWN_TYPE"
      ELSE ''
    END ||
    '. Parcel year: ' || COALESCE("ParcelYear"::text, 'Unknown') ||
    '. Located in ' || COALESCE(city, 'Unknown') || ', ' || COALESCE("State", 'Unknown') ||
    ' (' || COALESCE(county, 'Unknown') || ' County).'
  ) AS content,
  COALESCE(city, 'Unknown') AS county,
  COALESCE("State", 'Unknown') AS state,
  COALESCE(county, 'Unknown') AS county_name,
  "streetviewurl1" AS image_url,
  "streetviewurl2" AS image_url2,
  "streetviewurl3" AS image_url3,
  NULL::text AS listing_url,
  "DateUpdate" AS created_at
FROM homes3
WHERE "streetviewurl1" IS NOT NULL;

ALTER VIEW homes3_normalized SET (security_invoker = true);
GRANT SELECT ON homes3_normalized TO anon, authenticated;

-- 7. Create all_locations view for State → County → City dropdown
CREATE OR REPLACE VIEW all_locations AS
SELECT DISTINCT
  state,
  county_name,
  county AS city
FROM (
  SELECT state, county_name, county FROM homes1_normalized WHERE state != '' AND county != ''
  UNION ALL
  SELECT state, county_name, county FROM homes2_normalized WHERE state != '' AND county != ''
  UNION ALL
  SELECT state, county_name, county FROM homes3_normalized WHERE state != '' AND county != ''
) combined
ORDER BY state, county_name, city;

ALTER VIEW all_locations SET (security_invoker = true);
GRANT SELECT ON all_locations TO anon, authenticated;
