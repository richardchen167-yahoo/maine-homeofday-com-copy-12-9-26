INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('homes-images', 'homes-images', true, 2097152, ARRAY['image/jpeg', 'image/png', 'image/webp'])
ON CONFLICT (id) DO NOTHING;

CREATE POLICY "public read homes-images" ON storage.objects
  FOR SELECT TO anon, authenticated
  USING (bucket_id = 'homes-images');

CREATE POLICY "service role write homes-images" ON storage.objects
  FOR ALL TO service_role
  USING (bucket_id = 'homes-images')
  WITH CHECK (bucket_id = 'homes-images');
