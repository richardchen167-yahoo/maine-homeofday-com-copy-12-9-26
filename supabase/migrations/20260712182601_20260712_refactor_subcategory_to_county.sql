/*
# Refactor homes table: subcategory → county + multi-photo columns

## Summary
This migration converts the homes table from a multi-topic content store (home tips,
market trends, neighborhoods, for sale) into a city-scoped property spotlight store.
Each row now represents a single-family property spotlight for a specific city.

## Changes Made
1. Deleted rows: removes all non-spotlight content (market trends, home tips, neighborhoods)
2. Added columns: image_url2 and image_url3 for additional Street View angles per property
3. Renamed column: subcategory → county
4. Updated values: existing 'for sale' rows updated to 'Chicago'
5. Updated unique constraint: renamed to reflect new column name

## New Columns
- `image_url2` (text, nullable): second Street View angle (heading +90°)
- `image_url3` (text, nullable): third Street View angle (heading +270°)

## Modified Columns
- `county` (formerly `subcategory`): now holds city names like 'Chicago', 'Los Angeles',
  'Phoenix', 'Seattle', 'Detroit'. One row per date per city.

## Security
- No RLS policy changes — existing anon/authenticated policies remain in place.
- Unique constraint updated from homes_date_subcategory_key to homes_date_county_key.

## Important Notes
1. DESTRUCTIVE: Deletes all rows where old subcategory was 'market trends', 'home tips',
   or 'neighborhoods'. These rows are intentionally removed per product direction.
2. After this migration, re-deploy the edge function which uses 'county' instead of
   'subcategory' for inserts.
3. Existing 9 Chicago photo rows and 17 no-photo rows are preserved; county = 'Chicago'.
*/

-- Step 1: Remove non-spotlight content (user-directed deletion)
DELETE FROM homes WHERE subcategory IN ('market trends', 'home tips', 'neighborhoods');

-- Step 2: Add multi-photo columns
ALTER TABLE homes ADD COLUMN IF NOT EXISTS image_url2 text;
ALTER TABLE homes ADD COLUMN IF NOT EXISTS image_url3 text;

-- Step 3: Rename subcategory → county
ALTER TABLE homes RENAME COLUMN subcategory TO county;

-- Step 4: Update Cook County rows from 'for sale' to 'Chicago'
UPDATE homes SET county = 'Chicago' WHERE county = 'for sale';

-- Step 5: Recreate unique constraint under new name
ALTER TABLE homes DROP CONSTRAINT IF EXISTS homes_date_subcategory_key;
ALTER TABLE homes DROP CONSTRAINT IF EXISTS homes_date_county_key;
ALTER TABLE homes ADD CONSTRAINT homes_date_county_key UNIQUE (date, county);

-- Step 6: Index for fast city+date queries
CREATE INDEX IF NOT EXISTS homes_county_date_idx ON homes (county, date DESC);
CREATE INDEX IF NOT EXISTS homes_county_photo_idx ON homes (county, image_url) WHERE image_url IS NOT NULL;
