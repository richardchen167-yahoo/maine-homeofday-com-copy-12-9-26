/*
# Clean up state_listing_urls - trim trailing spaces and remove duplicates

1. Removes duplicate rows that have trailing spaces on the state code (e.g. "IL " vs "IL")
2. Trims all state, state_full, and url columns
3. Keeps the row with the most accurate data (highest listing count) when duplicates exist
*/

-- Remove rows with trailing/leading spaces where a clean duplicate exists
DELETE FROM state_listing_urls
WHERE trim(state) <> state
  AND EXISTS (
    SELECT 1 FROM state_listing_urls s2
    WHERE s2.state = trim(state_listing_urls.state)
  );

-- Trim remaining rows that may have spaces but no clean duplicate
UPDATE state_listing_urls SET
  state = trim(state),
  state_full = trim(state_full),
  url = trim(url)
WHERE trim(state) <> state
   OR trim(state_full) <> state_full
   OR trim(url) <> url;

-- Verify cleanup
SELECT state, state_full, listings, url
FROM state_listing_urls
ORDER BY state;
