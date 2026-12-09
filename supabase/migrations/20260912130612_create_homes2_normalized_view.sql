/*
# Create homes2_normalized view

## Summary
Creates a view that maps the homes2 property parcel table (Anchorage AK tax assessment data)
into the same shape as the homes table, so the frontend can query both identically.
Since homes2 has no date column, a NULL date is returned — the frontend assigns a
random homes2 entry to whatever date the user is viewing.

## View Columns (mapped to HomeEntry interface)
- id: original homes2 id (cast to text for compatibility)
- date: NULL — homes2 rows have no date assignment
- content: generated from Full_Address, Property_Type, Land_Use, Appraised_Total_Value,
  Lot_Size, Appraisal_Year, County, State
- county: Inc_Muni (city/municipality name like 'Anchorage', 'Girdwood')
- image_url: streetviewurl1
- image_url2: streetviewurl2
- image_url3: streetviewurl3
- listing_url: NULL
- created_at: DateUpdate

## Security
- View inherits RLS from homes2 base table
- anon + authenticated can SELECT (same as homes2)

## Notes
- The view is NOT updatable (no INSTEAD OF triggers) — it's read-only
- Only includes rows with streetviewurl1 (photo available)
- Only includes Residential property types for relevance
*/

CREATE OR REPLACE VIEW homes2_normalized AS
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
    '. Located in ' || COALESCE("Inc_Muni", 'Unknown') || ', ' || COALESCE("State", 'Unknown') ||
    ' (' || COALESCE("County", 'Unknown') || ').'
  ) AS content,
  COALESCE("Inc_Muni", 'Unknown') AS county,
  "streetviewurl1" AS image_url,
  "streetviewurl2" AS image_url2,
  "streetviewurl3" AS image_url3,
  NULL::text AS listing_url,
  "DateUpdate" AS created_at
FROM homes2
WHERE "streetviewurl1" IS NOT NULL
  AND "Property_Type" = 'Residential';

-- Grant access via the view (inherits from base table RLS, but be explicit)
GRANT SELECT ON homes2_normalized TO anon, authenticated;