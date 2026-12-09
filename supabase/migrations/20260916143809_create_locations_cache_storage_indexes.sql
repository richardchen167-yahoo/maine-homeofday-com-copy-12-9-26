/*
# Create locations_cache table, storage bucket, indexes

1. locations_cache: fast cached location listing counts
2. homes-images storage bucket with public read + service write
3. Search indexes on homes2, homes3 for fast city/county/address lookups
4. Enable pg_cron extension
*/

CREATE TABLE IF NOT EXISTS locations_cache (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  state text NOT NULL,
  county_name text NOT NULL DEFAULT '',
  city text NOT NULL,
  created_at timestamptz DEFAULT now(),
  listing_count bigint NOT NULL DEFAULT 0
);
ALTER TABLE locations_cache ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "anon_select_locations_cache" ON locations_cache;
CREATE POLICY "anon_select_locations_cache" ON locations_cache FOR SELECT TO anon, authenticated USING (true);
GRANT SELECT ON locations_cache TO anon, authenticated;

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('homes-images', 'homes-images', true, 2097152, ARRAY['image/jpeg', 'image/png', 'image/webp'])
ON CONFLICT (id) DO NOTHING;
DROP POLICY IF EXISTS "public read homes-images" ON storage.objects;
CREATE POLICY "public read homes-images" ON storage.objects FOR SELECT TO anon, authenticated USING (bucket_id = 'homes-images');
DROP POLICY IF EXISTS "service role write homes-images" ON storage.objects;
CREATE POLICY "service role write homes-images" ON storage.objects FOR ALL TO service_role USING (bucket_id = 'homes-images') WITH CHECK (bucket_id = 'homes-images');

CREATE INDEX IF NOT EXISTS idx_homes2_state_county_city ON homes2 (state, county, city);
CREATE INDEX IF NOT EXISTS idx_homes3_state_county_city ON homes3 ("State", county, city);
CREATE INDEX IF NOT EXISTS homes2_city_search_idx ON homes2 ((lower(city)) text_pattern_ops);
CREATE INDEX IF NOT EXISTS homes2_county_search_idx ON homes2 ((lower(county)) text_pattern_ops);
CREATE INDEX IF NOT EXISTS homes2_address_search_idx ON homes2 ((lower("Full_Address")) text_pattern_ops);
CREATE INDEX IF NOT EXISTS homes3_city_search_idx ON homes3 ((lower(city)) text_pattern_ops);
CREATE INDEX IF NOT EXISTS homes3_county_search_idx ON homes3 ((lower(county)) text_pattern_ops);
CREATE INDEX IF NOT EXISTS homes3_address_search_idx ON homes3 ((lower("Full_Address")) text_pattern_ops);

CREATE EXTENSION IF NOT EXISTS pg_cron;
NOTIFY pgrst, 'reload schema';
