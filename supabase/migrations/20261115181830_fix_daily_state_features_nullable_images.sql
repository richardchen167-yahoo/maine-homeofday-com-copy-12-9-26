/*
# Fix daily_state_features — image_url NOT NULL constraint

## Summary
The daily_state_features table has image_url defined as NOT NULL (no nullable
flag), but the refresh functions insert NULL for image_url, image_url2,
image_url3, and listing_url. This causes every daily feature insert to fail
with a NOT NULL constraint violation, silently caught by the EXCEPTION block.

## Changes
- ALTER TABLE daily_state_features to make image_url, image_url2, image_url3,
  and listing_url columns nullable (DROP NOT NULL).
*/

ALTER TABLE daily_state_features ALTER COLUMN image_url DROP NOT NULL;
ALTER TABLE daily_state_features ALTER COLUMN image_url2 DROP NOT NULL;
ALTER TABLE daily_state_features ALTER COLUMN image_url3 DROP NOT NULL;
ALTER TABLE daily_state_features ALTER COLUMN listing_url DROP NOT NULL;

NOTIFY pgrst, 'reload schema';