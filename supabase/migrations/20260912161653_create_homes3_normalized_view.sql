/*
# Create homes3_normalized view

## Summary
Creates a view that maps the homes3 property parcel table (Utah tax assessment data,
188K rows across Utah County, Iron County, etc.) into the same shape as the homes
table, so the frontend can query it identically to homes2_normalized.
Since homes3 has no date column, a NULL date is returned — the frontend assigns a
random homes3 entry to whatever date the user is viewing.

## View Columns (mapped to HomeEntry interface)
- id: original homes3 id (cast to text)
- date: NULL — homes3 rows have no date assignment
- content: generated from Full_Address, Inc_Muni, county, State, ParcelYear, OWN_TYPE
- county: Inc_Muni (city/municipality name like 'LEHI', 'PROVO', 'CEDAR CITY')
- image_url: streetviewurl1
- image_url2: streetviewurl2
- image_url3: streetviewurl3
- listing_url: NULL
- created_at: DateUpdate

## Security
- View uses SECURITY INVOKER so RLS policies of the querying user are enforced
- anon + authenticated can SELECT (same as homes3 base table)

## Notes
- The view is read-only (no INSTEAD OF triggers)
- Only includes rows with streetviewurl1 (photo available)
- Many fields (Property_Type, Appraised_Total_Value, Lot_Size) are NULL in homes3,
  so the content string adapts to available data
*/

CREATE OR REPLACE VIEW homes3_normalized AS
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
    '. Located in ' || COALESCE("Inc_Muni", 'Unknown') || ', ' || COALESCE("State", 'Unknown') ||
    ' (' || COALESCE("county", 'Unknown') || ' County).'
  ) AS content,
  COALESCE("Inc_Muni", 'Unknown') AS county,
  "streetviewurl1" AS image_url,
  "streetviewurl2" AS image_url2,
  "streetviewurl3" AS image_url3,
  NULL::text AS listing_url,
  "DateUpdate" AS created_at
FROM homes3
WHERE "streetviewurl1" IS NOT NULL;

ALTER VIEW homes3_normalized SET (security_invoker = true);

GRANT SELECT ON homes3_normalized TO anon, authenticated;