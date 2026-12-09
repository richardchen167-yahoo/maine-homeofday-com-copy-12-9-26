/*
# Kentucky Setup — Indexes, Cache, Registration, ZIP Mapping

## Summary
Creates indexes on the KY table, refreshes the locations cache, registers
Kentucky in state_listing_urls, and populates zip_to_state for cross-state
redirects. Uses the new KY table schema columns.

## Indexes Created
- idx_ky_county_city_id: composite btree (source_county, city, id)
- idx_ky_street_trgm: GIN trigram on street
- idx_ky_city_trgm: GIN trigram on city
- idx_ky_county_trgm: GIN trigram on source_county
- idx_ky_lat_lon: btree (latitude, longitude)

## Data Populated
- locations_cache: KY counties/cities with listing counts
- state_listing_urls: KY registered with 1,210,752 listings
- zip_to_state: all unique KY ZIP codes mapped to KY
*/

CREATE INDEX IF NOT EXISTS idx_ky_county_city_id
  ON "KY" (source_county, city, id);
CREATE INDEX IF NOT EXISTS idx_ky_street_trgm
  ON "KY" USING gin (street gin_trgm_ops);
CREATE INDEX IF NOT EXISTS idx_ky_city_trgm
  ON "KY" USING gin (city gin_trgm_ops);
CREATE INDEX IF NOT EXISTS idx_ky_county_trgm
  ON "KY" USING gin (source_county gin_trgm_ops);
CREATE INDEX IF NOT EXISTS idx_ky_lat_lon
  ON "KY" USING btree (latitude, longitude);

SELECT * FROM refresh_locations_cache('KY');

INSERT INTO state_listing_urls (state, state_full, listings, url)
VALUES ('KY', 'Kentucky', '1210752', 'ky.homeofday.com')
ON CONFLICT (state) DO UPDATE SET
  state_full = EXCLUDED.state_full,
  listings = EXCLUDED.listings,
  url = EXCLUDED.url;

INSERT INTO zip_to_state (zip_code, state)
SELECT DISTINCT postcode, 'KY'
FROM "KY"
WHERE postcode IS NOT NULL AND trim(postcode) <> ''
ON CONFLICT (zip_code) DO NOTHING;

NOTIFY pgrst, 'reload schema';
