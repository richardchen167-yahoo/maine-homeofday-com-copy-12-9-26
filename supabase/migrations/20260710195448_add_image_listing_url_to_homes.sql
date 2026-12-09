/*
# Add image_url and listing_url columns to homes table

1. Changes
   - `homes.image_url` (TEXT, nullable) — primary property photo URL from Zillow/API
   - `homes.listing_url` (TEXT, nullable) — deep-link to the full listing on Zillow
   These columns are only populated for "for sale" entries; other subcategories have NULL.

2. Notes
   - Both columns default to NULL for existing rows (backward-compatible)
   - No RLS changes needed — existing policies cover these columns
*/

ALTER TABLE homes ADD COLUMN IF NOT EXISTS image_url TEXT;
ALTER TABLE homes ADD COLUMN IF NOT EXISTS listing_url TEXT;
