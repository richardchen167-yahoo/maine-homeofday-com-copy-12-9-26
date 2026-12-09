-- =========================================================
-- CONSOLIDATED: Rebuild homes1 infrastructure on new database
-- Adapted for new DB schema where homes3 lacks Lot_Size, Appraised_Total_Value, Property_Type, Land_Use
-- =========================================================

-- 1. Create homes table
CREATE TABLE IF NOT EXISTS homes (
  id text PRIMARY KEY,
  date date,
  content text,
  county text,
  image_url text,
  image_url2 text,
  image_url3 text,
  listing_url text,
  created_at timestamptz DEFAULT now()
);

ALTER TABLE homes ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "anon_select_homes" ON homes;
CREATE POLICY "anon_select_homes" ON homes FOR SELECT
  TO anon, authenticated USING (true);
DROP POLICY IF EXISTS "service_insert_homes" ON homes;
CREATE POLICY "service_insert_homes" ON homes FOR INSERT
  TO service_role WITH CHECK (true);
DROP POLICY IF EXISTS "service_update_homes" ON homes;
CREATE POLICY "service_update_homes" ON homes FOR UPDATE
  TO service_role USING (true) WITH CHECK (true);
DROP POLICY IF EXISTS "service_delete_homes" ON homes;
CREATE POLICY "service_delete_homes" ON homes FOR DELETE
  TO service_role USING (true);

ALTER TABLE homes DROP CONSTRAINT IF EXISTS homes_date_county_key;
ALTER TABLE homes ADD CONSTRAINT homes_date_county_key UNIQUE (date, county);

CREATE INDEX IF NOT EXISTS homes_county_date_idx ON homes (county, date DESC);
CREATE INDEX IF NOT EXISTS homes_county_photo_idx ON homes (county, image_url) WHERE image_url IS NOT NULL;

-- 2. Create discovered_cities table
CREATE TABLE IF NOT EXISTS discovered_cities (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL,
  state text NOT NULL,
  source text NOT NULL DEFAULT 'ct-cama',
  discovered_at timestamptz NOT NULL DEFAULT now(),
  active boolean NOT NULL DEFAULT true,
  county text,
  UNIQUE(name, state)
);

ALTER TABLE discovered_cities ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "anon_select_discovered_cities" ON discovered_cities;
CREATE POLICY "anon_select_discovered_cities" ON discovered_cities FOR SELECT
  TO anon, authenticated USING (true);
DROP POLICY IF EXISTS "service_insert_discovered_cities" ON discovered_cities;
CREATE POLICY "service_insert_discovered_cities" ON discovered_cities FOR INSERT
  TO service_role WITH CHECK (true);
DROP POLICY IF EXISTS "service_update_discovered_cities" ON discovered_cities;
CREATE POLICY "service_update_discovered_cities" ON discovered_cities FOR UPDATE
  TO service_role USING (true) WITH CHECK (true);
DROP POLICY IF EXISTS "service_delete_discovered_cities" ON discovered_cities;
CREATE POLICY "service_delete_discovered_cities" ON discovered_cities FOR DELETE
  TO service_role USING (true);

-- 3. Insert known cities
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

-- 4. Drop old views
DROP VIEW IF EXISTS homes2_normalized;
DROP VIEW IF EXISTS homes3_normalized;
DROP VIEW IF EXISTS homes1_normalized;
DROP VIEW IF EXISTS all_locations;

-- 5. Create homes1_normalized
CREATE OR REPLACE VIEW homes1_normalized AS
SELECT
  h.id::text AS id, h.date, h.content, h.county,
  COALESCE(dc.state, '') AS state, COALESCE(dc.county, '') AS county_name,
  h.image_url, h.image_url2, h.image_url3, h.listing_url, h.created_at
FROM homes h
LEFT JOIN discovered_cities dc ON dc.name = h.county;

ALTER VIEW homes1_normalized SET (security_invoker = true);
GRANT SELECT ON homes1_normalized TO anon, authenticated;

-- 6. Recreate homes2_normalized (homes2 has Lot_Size, Appraised_Total_Value, etc.)
CREATE VIEW homes2_normalized AS
SELECT
  id::text AS id, NULL::date AS date,
  (
    COALESCE("Property_Type", 'Residential') || ' property at ' ||
    COALESCE("Full_Address", 'Unknown address') ||
    CASE WHEN "Lot_Size" IS NOT NULL AND "Lot_Size" != '' THEN ' on a ' || "Lot_Size" || ' sq ft lot' ELSE '' END ||
    '. Appraised at $' || TO_CHAR(COALESCE("Appraised_Total_Value", 0), 'FM999,999,999') ||
    CASE WHEN "Appraised_Building_Value" IS NOT NULL AND "Appraised_Building_Value" > 0
      THEN ' (building: $' || TO_CHAR("Appraised_Building_Value", 'FM999,999,999') || ')' ELSE '' END ||
    '. Property class: ' || COALESCE("Land_Use", 'Unknown') ||
    '. Assessment year: ' || COALESCE("Appraisal_Year"::text, 'Unknown') ||
    '. Located in ' || COALESCE(city, 'Unknown') || ', ' || COALESCE(state, 'Unknown') ||
    ' (' || COALESCE(county, 'Unknown') || ').'
  ) AS content,
  COALESCE(city, 'Unknown') AS county,
  COALESCE(state, 'Unknown') AS state,
  COALESCE(county, 'Unknown') AS county_name,
  "streetviewurl1" AS image_url, "streetviewurl2" AS image_url2, "streetviewurl3" AS image_url3,
  NULL::text AS listing_url, "DateUpdate" AS created_at
FROM homes2
WHERE "streetviewurl1" IS NOT NULL AND "Property_Type" = 'Residential';

ALTER VIEW homes2_normalized SET (security_invoker = true);
GRANT SELECT ON homes2_normalized TO anon, authenticated;

-- 7. Recreate homes3_normalized (adapted: no Lot_Size, Appraised_Total_Value, Property_Type, Land_Use)
CREATE VIEW homes3_normalized AS
SELECT
  id::text AS id, NULL::date AS date,
  (
    'Property at ' || COALESCE("Full_Address", 'Unknown address') ||
    CASE WHEN "OWN_TYPE" IS NOT NULL THEN '. Ownership: ' || "OWN_TYPE" ELSE '' END ||
    '. Parcel year: ' || COALESCE("ParcelYear"::text, 'Unknown') ||
    '. Located in ' || COALESCE(city, 'Unknown') || ', ' || COALESCE("State", 'Unknown') ||
    ' (' || COALESCE(county, 'Unknown') || ' County).'
  ) AS content,
  COALESCE(city, 'Unknown') AS county,
  COALESCE("State", 'Unknown') AS state,
  COALESCE(county, 'Unknown') AS county_name,
  "streetviewurl1" AS image_url, "streetviewurl2" AS image_url2, "streetviewurl3" AS image_url3,
  NULL::text AS listing_url, "DateUpdate" AS created_at
FROM homes3
WHERE "streetviewurl1" IS NOT NULL;

ALTER VIEW homes3_normalized SET (security_invoker = true);
GRANT SELECT ON homes3_normalized TO anon, authenticated;

-- 8. Create all_locations view
CREATE OR REPLACE VIEW all_locations AS
SELECT DISTINCT state, county_name, county AS city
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

-- 9. Create locations_cache table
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
CREATE POLICY "anon_select_locations_cache" ON locations_cache
  FOR SELECT TO anon, authenticated USING (true);

GRANT SELECT ON locations_cache TO anon, authenticated;

-- 10. Populate locations_cache
INSERT INTO locations_cache (state, county_name, city)
SELECT DISTINCT dc.state, COALESCE(dc.county, '') AS county_name, h.county AS city
FROM homes h
INNER JOIN discovered_cities dc ON dc.name = h.county AND dc.active = true
WHERE dc.state IS NOT NULL AND dc.state <> '' AND h.county IS NOT NULL AND h.county <> ''
UNION
SELECT DISTINCT h2.state, COALESCE(h2.county, '') AS county_name, h2.city
FROM homes2 h2
WHERE h2.state IS NOT NULL AND h2.state <> '' AND h2.county IS NOT NULL AND h2.county <> '' AND h2.city IS NOT NULL AND h2.city <> ''
UNION
SELECT DISTINCT h3."State" AS state, COALESCE(h3.county, '') AS county_name, h3.city
FROM homes3 h3
WHERE h3."State" IS NOT NULL AND h3."State" <> '' AND h3.county IS NOT NULL AND h3.county <> '' AND h3.city IS NOT NULL AND h3.city <> ''
ON CONFLICT DO NOTHING;

-- 11. Create storage bucket
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('homes-images', 'homes-images', true, 2097152, ARRAY['image/jpeg', 'image/png', 'image/webp'])
ON CONFLICT (id) DO NOTHING;

DROP POLICY IF EXISTS "public read homes-images" ON storage.objects;
CREATE POLICY "public read homes-images" ON storage.objects
  FOR SELECT TO anon, authenticated
  USING (bucket_id = 'homes-images');

DROP POLICY IF EXISTS "service role write homes-images" ON storage.objects;
CREATE POLICY "service role write homes-images" ON storage.objects
  FOR ALL TO service_role
  USING (bucket_id = 'homes-images')
  WITH CHECK (bucket_id = 'homes-images');

-- 12. Add indexes
CREATE INDEX IF NOT EXISTS idx_homes2_state_county_city ON homes2 (state, county, city);
CREATE INDEX IF NOT EXISTS idx_homes3_state_county_city ON homes3 ("State", county, city);
CREATE INDEX IF NOT EXISTS homes2_city_search_idx ON homes2 ((lower(city)) text_pattern_ops);
CREATE INDEX IF NOT EXISTS homes2_county_search_idx ON homes2 ((lower(county)) text_pattern_ops);
CREATE INDEX IF NOT EXISTS homes2_address_search_idx ON homes2 ((lower("Full_Address")) text_pattern_ops);
CREATE INDEX IF NOT EXISTS homes3_city_search_idx ON homes3 ((lower(city)) text_pattern_ops);
CREATE INDEX IF NOT EXISTS homes3_county_search_idx ON homes3 ((lower(county)) text_pattern_ops);
CREATE INDEX IF NOT EXISTS homes3_address_search_idx ON homes3 ((lower("Full_Address")) text_pattern_ops);

-- 13. get_all_locations()
CREATE OR REPLACE FUNCTION get_all_locations()
RETURNS TABLE (state text, county_name text, city text)
LANGUAGE sql SECURITY DEFINER STABLE SET search_path = public
AS $$
  SELECT state, county_name, city FROM locations_cache ORDER BY state, county_name, city;
$$;
GRANT EXECUTE ON FUNCTION get_all_locations() TO anon, authenticated;

-- 14. get_total_homes_count()
CREATE OR REPLACE FUNCTION get_total_homes_count()
RETURNS bigint
LANGUAGE sql SECURITY DEFINER STABLE SET search_path = public
AS $$
  SELECT
    (SELECT count(*) FROM homes WHERE image_url IS NOT NULL) +
    (SELECT count(*) FROM homes2 WHERE "streetviewurl1" IS NOT NULL) +
    (SELECT count(*) FROM homes3 WHERE "streetviewurl1" IS NOT NULL);
$$;
GRANT EXECUTE ON FUNCTION get_total_homes_count() TO anon, authenticated;

-- 15. get_ranked_locations()
CREATE OR REPLACE FUNCTION get_ranked_locations()
RETURNS TABLE (state text, county_name text, city text, listing_count bigint)
LANGUAGE sql SECURITY DEFINER STABLE SET search_path = public
AS $$
  SELECT cache.state, cache.county_name, cache.city, cache.listing_count
  FROM locations_cache AS cache
  WHERE cache.state <> '' AND cache.city <> ''
  ORDER BY cache.listing_count DESC, cache.state, cache.county_name, cache.city;
$$;
GRANT EXECUTE ON FUNCTION get_ranked_locations() TO anon, authenticated;

-- 16. count_homes_for_location()
CREATE OR REPLACE FUNCTION count_homes_for_location(
  p_state text DEFAULT NULL, p_county_name text DEFAULT NULL, p_city text DEFAULT NULL
)
RETURNS TABLE (source text, total_count bigint)
LANGUAGE plpgsql SECURITY DEFINER STABLE SET search_path = public
AS $$
BEGIN
  RETURN QUERY
  SELECT 'homes1'::text, count(*)::bigint
  FROM homes h
  INNER JOIN discovered_cities dc ON dc.name = h.county AND dc.active = true
  WHERE (p_state IS NULL OR dc.state = p_state)
    AND (p_county_name IS NULL OR dc.county = p_county_name)
    AND (p_city IS NULL OR h.county ILIKE p_city);

  RETURN QUERY
  SELECT 'homes2'::text, count(*)::bigint
  FROM homes2 h2
  WHERE (p_state IS NULL OR h2.state = p_state)
    AND (p_county_name IS NULL OR h2.county = p_county_name)
    AND (p_city IS NULL OR h2.city ILIKE p_city)
    AND h2."streetviewurl1" IS NOT NULL;

  RETURN QUERY
  SELECT 'homes3'::text, count(*)::bigint
  FROM homes3 h3
  WHERE (p_state IS NULL OR h3."State" = p_state)
    AND (p_county_name IS NULL OR h3.county = p_county_name)
    AND (p_city IS NULL OR h3.city ILIKE p_city)
    AND h3."streetviewurl1" IS NOT NULL;
END;
$$;
GRANT EXECUTE ON FUNCTION count_homes_for_location(text, text, text) TO anon, authenticated;

-- 17. search_homes() — final version with state abbreviation fix
CREATE OR REPLACE FUNCTION search_homes(
  p_term text, p_limit int DEFAULT 12
)
RETURNS TABLE (
  id text, date date, content text, county text, state text, county_name text,
  image_url text, image_url2 text, image_url3 text, listing_url text, created_at timestamptz, source text
)
LANGUAGE plpgsql SECURITY DEFINER STABLE SET search_path = public
AS $$
DECLARE
  v_input text := lower(trim(p_term));
  v_city text := lower(trim(split_part(trim(p_term), ',', 1)));
  v_state text := lower(trim(split_part(trim(p_term), ',', 2)));
  v_state_code text;
  v_limit int := greatest(1, least(coalesce(p_limit, 12), 50));
BEGIN
  IF v_input = '' THEN RETURN; END IF;

  v_state_code := CASE v_state
    WHEN 'alabama' THEN 'al' WHEN 'alaska' THEN 'ak' WHEN 'arizona' THEN 'az' WHEN 'arkansas' THEN 'ar'
    WHEN 'california' THEN 'ca' WHEN 'colorado' THEN 'co' WHEN 'connecticut' THEN 'ct' WHEN 'delaware' THEN 'de'
    WHEN 'florida' THEN 'fl' WHEN 'georgia' THEN 'ga' WHEN 'hawaii' THEN 'hi' WHEN 'idaho' THEN 'id'
    WHEN 'illinois' THEN 'il' WHEN 'indiana' THEN 'in' WHEN 'iowa' THEN 'ia' WHEN 'kansas' THEN 'ks'
    WHEN 'kentucky' THEN 'ky' WHEN 'louisiana' THEN 'la' WHEN 'maine' THEN 'me' WHEN 'maryland' THEN 'md'
    WHEN 'massachusetts' THEN 'ma' WHEN 'michigan' THEN 'mi' WHEN 'minnesota' THEN 'mn' WHEN 'mississippi' THEN 'ms'
    WHEN 'missouri' THEN 'mo' WHEN 'montana' THEN 'mt' WHEN 'nebraska' THEN 'ne' WHEN 'nevada' THEN 'nv'
    WHEN 'new hampshire' THEN 'nh' WHEN 'new jersey' THEN 'nj' WHEN 'new mexico' THEN 'nm' WHEN 'new york' THEN 'ny'
    WHEN 'north carolina' THEN 'nc' WHEN 'north dakota' THEN 'nd' WHEN 'ohio' THEN 'oh' WHEN 'oklahoma' THEN 'ok'
    WHEN 'oregon' THEN 'or' WHEN 'pennsylvania' THEN 'pa' WHEN 'rhode island' THEN 'ri' WHEN 'south carolina' THEN 'sc'
    WHEN 'south dakota' THEN 'sd' WHEN 'tennessee' THEN 'tn' WHEN 'texas' THEN 'tx' WHEN 'utah' THEN 'ut'
    WHEN 'vermont' THEN 'vt' WHEN 'virginia' THEN 'va' WHEN 'washington' THEN 'wa' WHEN 'west virginia' THEN 'wv'
    WHEN 'wisconsin' THEN 'wi' WHEN 'wyoming' THEN 'wy'
    ELSE v_state
  END;

  IF v_state = '' AND v_input IN (
    'alabama','alaska','arizona','arkansas','california','colorado','connecticut','delaware','florida','georgia','hawaii','idaho','illinois','indiana','iowa','kansas','kentucky','louisiana','maine','maryland','massachusetts','michigan','minnesota','mississippi','missouri','montana','nebraska','nevada','new hampshire','new jersey','new mexico','new york','north carolina','north dakota','ohio','oklahoma','oregon','pennsylvania','rhode island','south carolina','south dakota','tennessee','texas','utah','vermont','virginia','washington','west virginia','wisconsin','wyoming'
  ) THEN
    v_city := '';
    v_state_code := CASE v_input
      WHEN 'alabama' THEN 'al' WHEN 'alaska' THEN 'ak' WHEN 'arizona' THEN 'az' WHEN 'arkansas' THEN 'ar'
      WHEN 'california' THEN 'ca' WHEN 'colorado' THEN 'co' WHEN 'connecticut' THEN 'ct' WHEN 'delaware' THEN 'de'
      WHEN 'florida' THEN 'fl' WHEN 'georgia' THEN 'ga' WHEN 'hawaii' THEN 'hi' WHEN 'idaho' THEN 'id'
      WHEN 'illinois' THEN 'il' WHEN 'indiana' THEN 'in' WHEN 'iowa' THEN 'ia' WHEN 'kansas' THEN 'ks'
      WHEN 'kentucky' THEN 'ky' WHEN 'louisiana' THEN 'la' WHEN 'maine' THEN 'me' WHEN 'maryland' THEN 'md'
      WHEN 'massachusetts' THEN 'ma' WHEN 'michigan' THEN 'mi' WHEN 'minnesota' THEN 'mn' WHEN 'mississippi' THEN 'ms'
      WHEN 'missouri' THEN 'mo' WHEN 'montana' THEN 'mt' WHEN 'nebraska' THEN 'ne' WHEN 'nevada' THEN 'nv'
      WHEN 'new hampshire' THEN 'nh' WHEN 'new jersey' THEN 'nj' WHEN 'new mexico' THEN 'nm' WHEN 'new york' THEN 'ny'
      WHEN 'north carolina' THEN 'nc' WHEN 'north dakota' THEN 'nd' WHEN 'ohio' THEN 'oh' WHEN 'oklahoma' THEN 'ok'
      WHEN 'oregon' THEN 'or' WHEN 'pennsylvania' THEN 'pa' WHEN 'rhode island' THEN 'ri' WHEN 'south carolina' THEN 'sc'
      WHEN 'south dakota' THEN 'sd' WHEN 'tennessee' THEN 'tn' WHEN 'texas' THEN 'tx' WHEN 'utah' THEN 'ut'
      WHEN 'vermont' THEN 'vt' WHEN 'virginia' THEN 'va' WHEN 'washington' THEN 'wa' WHEN 'west virginia' THEN 'wv'
      WHEN 'wisconsin' THEN 'wi' WHEN 'wyoming' THEN 'wy'
    END;
  END IF;

  IF v_state = '' AND v_state_code = '' AND length(v_input) = 2 AND v_input IN (
    'al','ak','az','ar','ca','co','ct','de','fl','ga','hi','id','il','in','ia','ks','ky','la','me','md','ma','mi','mn','ms','mo','mt','ne','nv','nh','nj','nm','ny','nc','nd','oh','ok','or','pa','ri','sc','sd','tn','tx','ut','vt','va','wa','wv','wi','wy'
  ) THEN
    v_city := '';
    v_state_code := v_input;
  END IF;

  RETURN QUERY
  SELECT h.id::text, h.date, h.content, h.county,
    COALESCE(dc.state, '')::text, COALESCE(dc.county, '')::text,
    h.image_url, h.image_url2, h.image_url3, h.listing_url, h.created_at, 'homes1'::text
  FROM homes h
  LEFT JOIN discovered_cities dc ON dc.name = h.county AND dc.active = true
  WHERE (v_state_code IS NULL OR v_state_code = '' OR lower(COALESCE(dc.state, '')) = v_state_code)
    AND (v_state <> '' OR v_city = '' OR lower(h.county) LIKE v_city || '%')
    AND (v_state <> '' OR v_city = '' OR to_tsvector('english', h.content) @@ plainto_tsquery('english', v_city) OR lower(h.county) LIKE v_city || '%')
  ORDER BY h.date DESC NULLS LAST LIMIT v_limit;

  RETURN QUERY
  SELECT h2.id::text, NULL::date,
    COALESCE(h2."Property_Type", 'Residential') || ' property at ' || COALESCE(h2."Full_Address", 'Unknown address') ||
      '. Located in ' || COALESCE(h2.city, 'Unknown') || ', ' || COALESCE(h2.state, 'Unknown') || ' (' || COALESCE(h2.county, 'Unknown') || ').',
    COALESCE(h2.city, 'Unknown'), COALESCE(h2.state, 'Unknown'), COALESCE(h2.county, 'Unknown'),
    h2."streetviewurl1", h2."streetviewurl2", h2."streetviewurl3", NULL::text, h2."DateUpdate", 'homes2'::text
  FROM homes2 h2
  WHERE (v_state_code IS NULL OR v_state_code = '' OR lower(h2.state) = v_state_code)
    AND ((v_state <> '' AND lower(h2.city) LIKE v_city || '%') OR (v_state = '' AND (lower(h2.city) LIKE v_city || '%' OR lower(h2.county) LIKE v_city || '%')))
  LIMIT v_limit;

  RETURN QUERY
  SELECT h3.id::text, NULL::date,
    'Property at ' || COALESCE(h3."Full_Address", 'Unknown address') ||
      '. Located in ' || COALESCE(h3.city, 'Unknown') || ', ' || COALESCE(h3."State", 'Unknown') || ' (' || COALESCE(h3.county, 'Unknown') || ' County).',
    COALESCE(h3.city, 'Unknown'), COALESCE(h3."State", 'Unknown'), COALESCE(h3.county, 'Unknown'),
    h3."streetviewurl1", h3."streetviewurl2", h3."streetviewurl3", NULL::text, h3."DateUpdate", 'homes3'::text
  FROM homes3 h3
  WHERE (v_state_code IS NULL OR v_state_code = '' OR lower(h3."State") = v_state_code)
    AND ((v_state <> '' AND lower(h3.city) LIKE v_city || '%') OR (v_state = '' AND (lower(h3.city) LIKE v_city || '%' OR lower(h3.county) LIKE v_city || '%')))
  LIMIT v_limit;
END;
$$;
GRANT EXECUTE ON FUNCTION search_homes(text, int) TO anon, authenticated;

-- 18. get_random_home2()
CREATE OR REPLACE FUNCTION get_random_home2(
  p_state text DEFAULT NULL, p_county_name text DEFAULT NULL, p_city text DEFAULT NULL
)
RETURNS TABLE (
  id text, date date, content text, county text, state text, county_name text,
  image_url text, image_url2 text, image_url3 text, listing_url text, created_at timestamptz
)
LANGUAGE plpgsql SECURITY DEFINER STABLE SET search_path = public
AS $$
DECLARE
  v_count bigint; v_offset bigint; v_row RECORD;
  v_filter text := ' WHERE "streetviewurl1" IS NOT NULL';
BEGIN
  IF p_state IS NOT NULL THEN v_filter := v_filter || format(' AND state = %L', p_state); END IF;
  IF p_city IS NOT NULL THEN v_filter := v_filter || format(' AND lower(city) = lower(%L)', p_city); END IF;
  EXECUTE 'SELECT count(*) FROM homes2' || v_filter INTO v_count;

  IF v_count = 0 AND p_city IS NULL AND p_county_name IS NOT NULL THEN
    v_filter := ' WHERE "streetviewurl1" IS NOT NULL' || format(' AND state = %L AND county = %L', p_state, p_county_name);
    EXECUTE 'SELECT count(*) FROM homes2' || v_filter INTO v_count;
  END IF;
  IF v_count = 0 AND p_state IS NOT NULL THEN
    v_filter := format(' WHERE "streetviewurl1" IS NOT NULL AND state = %L', p_state);
    EXECUTE 'SELECT count(*) FROM homes2' || v_filter INTO v_count;
  END IF;
  IF v_count = 0 THEN RETURN; END IF;
  v_offset := floor(random() * v_count);
  EXECUTE 'SELECT * FROM homes2' || v_filter || format(' OFFSET %s LIMIT 1', v_offset) INTO v_row;
  IF v_row IS NULL THEN RETURN; END IF;

  RETURN QUERY SELECT
    v_row.id::text, NULL::date,
    COALESCE(v_row."Property_Type", 'Residential') || ' property at ' || COALESCE(v_row."Full_Address", 'Unknown address') ||
      CASE WHEN v_row."Lot_Size" IS NOT NULL AND v_row."Lot_Size" != '' THEN ' on a ' || v_row."Lot_Size" || ' sq ft lot' ELSE '' END ||
      '. Appraised at $' || TO_CHAR(COALESCE(v_row."Appraised_Total_Value", 0), 'FM999,999,999') ||
      CASE WHEN v_row."Appraised_Building_Value" IS NOT NULL AND v_row."Appraised_Building_Value" > 0 THEN ' (building: $' || TO_CHAR(v_row."Appraised_Building_Value", 'FM999,999,999') || ')' ELSE '' END ||
      '. Property class: ' || COALESCE(v_row."Land_Use", 'Unknown') || '. Assessment year: ' || COALESCE(v_row."Appraisal_Year"::text, 'Unknown') ||
      '. Located in ' || COALESCE(v_row.city, 'Unknown') || ', ' || COALESCE(v_row.state, 'Unknown') || ' (' || COALESCE(v_row.county, 'Unknown') || ').',
    COALESCE(v_row.city, 'Unknown'), COALESCE(v_row.state, 'Unknown'), COALESCE(v_row.county, 'Unknown'),
    v_row."streetviewurl1", v_row."streetviewurl2", v_row."streetviewurl3", NULL::text, v_row."DateUpdate";
END;
$$;
GRANT EXECUTE ON FUNCTION get_random_home2(text, text, text) TO anon, authenticated;

-- 19. get_random_home3() — adapted for new schema (no Lot_Size, Appraised_Total_Value, Property_Type, Land_Use)
CREATE OR REPLACE FUNCTION get_random_home3(
  p_state text DEFAULT NULL, p_county_name text DEFAULT NULL, p_city text DEFAULT NULL
)
RETURNS TABLE (
  id text, date date, content text, county text, state text, county_name text,
  image_url text, image_url2 text, image_url3 text, listing_url text, created_at timestamptz
)
LANGUAGE plpgsql SECURITY DEFINER STABLE SET search_path = public
AS $$
DECLARE
  v_count bigint; v_offset bigint; v_row RECORD;
  v_filter text := ' WHERE "streetviewurl1" IS NOT NULL';
BEGIN
  IF p_state IS NOT NULL THEN v_filter := v_filter || format(' AND "State" = %L', p_state); END IF;
  IF p_city IS NOT NULL THEN v_filter := v_filter || format(' AND lower(city) = lower(%L)', p_city); END IF;
  EXECUTE 'SELECT count(*) FROM homes3' || v_filter INTO v_count;

  IF v_count = 0 AND p_city IS NULL AND p_county_name IS NOT NULL THEN
    v_filter := ' WHERE "streetviewurl1" IS NOT NULL' || format(' AND "State" = %L AND county = %L', p_state, p_county_name);
    EXECUTE 'SELECT count(*) FROM homes3' || v_filter INTO v_count;
  END IF;
  IF v_count = 0 AND p_state IS NOT NULL THEN
    v_filter := format(' WHERE "streetviewurl1" IS NOT NULL AND "State" = %L', p_state);
    EXECUTE 'SELECT count(*) FROM homes3' || v_filter INTO v_count;
  END IF;
  IF v_count = 0 THEN RETURN; END IF;
  v_offset := floor(random() * v_count);
  EXECUTE 'SELECT * FROM homes3' || v_filter || format(' OFFSET %s LIMIT 1', v_offset) INTO v_row;
  IF v_row IS NULL THEN RETURN; END IF;

  RETURN QUERY SELECT
    v_row.id::text, NULL::date,
    'Property at ' || COALESCE(v_row."Full_Address", 'Unknown address') ||
      CASE WHEN v_row."OWN_TYPE" IS NOT NULL THEN '. Ownership: ' || v_row."OWN_TYPE" ELSE '' END ||
      '. Parcel year: ' || COALESCE(v_row."ParcelYear"::text, 'Unknown') ||
      '. Located in ' || COALESCE(v_row.city, 'Unknown') || ', ' || COALESCE(v_row."State", 'Unknown') || ' (' || COALESCE(v_row.county, 'Unknown') || ' County).',
    COALESCE(v_row.city, 'Unknown'), COALESCE(v_row."State", 'Unknown'), COALESCE(v_row.county, 'Unknown'),
    v_row."streetviewurl1", v_row."streetviewurl2", v_row."streetviewurl3", NULL::text, v_row."DateUpdate";
END;
$$;
GRANT EXECUTE ON FUNCTION get_random_home3(text, text, text) TO anon, authenticated;

-- 20. get_random_home1_for_city() — with image filter
CREATE OR REPLACE FUNCTION get_random_home1_for_city(
  p_state text DEFAULT NULL, p_county_name text DEFAULT NULL, p_city text DEFAULT NULL
)
RETURNS TABLE (
  id text, date date, content text, county text, state text, county_name text,
  image_url text, image_url2 text, image_url3 text, listing_url text, created_at timestamptz, source text
)
LANGUAGE plpgsql SECURITY DEFINER STABLE SET search_path = public
AS $$
DECLARE
  v_count bigint; v_offset bigint;
BEGIN
  SELECT count(*) INTO v_count
  FROM homes h
  INNER JOIN discovered_cities dc ON dc.name = h.county AND dc.active = true
  WHERE (p_state IS NULL OR dc.state = p_state)
    AND (p_county_name IS NULL OR dc.county = p_county_name)
    AND (p_city IS NULL OR h.county ILIKE p_city)
    AND h.image_url IS NOT NULL;

  IF v_count = 0 THEN RETURN; END IF;
  v_offset := floor(random() * v_count);

  RETURN QUERY
  SELECT h.id::text, h.date, h.content, h.county,
    COALESCE(dc.state, '') AS state, COALESCE(dc.county, '') AS county_name,
    h.image_url, h.image_url2, h.image_url3, h.listing_url, h.created_at, 'homes1'::text
  FROM homes h
  INNER JOIN discovered_cities dc ON dc.name = h.county AND dc.active = true
  WHERE (p_state IS NULL OR dc.state = p_state)
    AND (p_county_name IS NULL OR dc.county = p_county_name)
    AND (p_city IS NULL OR h.county ILIKE p_city)
    AND h.image_url IS NOT NULL
  ORDER BY h.date DESC OFFSET v_offset LIMIT 1;
END;
$$;
GRANT EXECUTE ON FUNCTION get_random_home1_for_city(text, text, text) TO anon, authenticated;

-- 21. get_nearest_home() — pure SQL version (adapted for new homes3 schema)
CREATE OR REPLACE FUNCTION get_nearest_home(
  p_lat double precision, p_lon double precision
)
RETURNS TABLE (
  id text, date date, content text, county text, state text, county_name text,
  image_url text, image_url2 text, image_url3 text, listing_url text, created_at timestamptz, source text
)
LANGUAGE sql SECURITY DEFINER STABLE SET search_path = public
AS $$
  WITH nearest_city AS (
    SELECT city_key, st_code
    FROM (
      SELECT city_key, st_code, sum(cnt) AS total_cnt, avg(lat) AS avg_lat, avg(lon) AS avg_lon
      FROM (
        SELECT lower(h2.city) AS city_key, h2.state AS st_code,
          avg(h2."Latitude") AS lat, avg(h2."Longitude") AS lon, count(*) AS cnt
        FROM homes2 h2
        WHERE h2."streetviewurl1" IS NOT NULL AND h2.city IS NOT NULL AND h2."Latitude" IS NOT NULL
        GROUP BY lower(h2.city), h2.state
        UNION ALL
        SELECT lower(h3.city) AS city_key, h3."State" AS st_code,
          avg(h3."Latitude") AS lat, avg(h3."Longitude") AS lon, count(*) AS cnt
        FROM homes3 h3
        WHERE h3."streetviewurl1" IS NOT NULL AND h3.city IS NOT NULL AND h3."Latitude" IS NOT NULL
        GROUP BY lower(h3.city), h3."State"
      ) raw
      GROUP BY city_key, st_code
      HAVING sum(cnt) >= 10
    ) agg
    ORDER BY POWER(avg_lat - p_lat, 2) + POWER(avg_lon - p_lon, 2) ASC
    LIMIT 1
  ),
  matching_homes AS (
    SELECT
      h2.id::text, NULL::date,
      COALESCE(h2."Property_Type", 'Residential') || ' property at ' ||
        COALESCE(h2."Full_Address", 'Unknown address') ||
        CASE WHEN h2."Lot_Size" IS NOT NULL AND h2."Lot_Size" != '' THEN ' on a ' || h2."Lot_Size" || ' sq ft lot' ELSE '' END ||
        '. Appraised at $' || TO_CHAR(COALESCE(h2."Appraised_Total_Value", 0), 'FM999,999,999') ||
        '. Property class: ' || COALESCE(h2."Land_Use", 'Unknown') ||
        '. Located in ' || COALESCE(h2.city, 'Unknown') || ', ' || COALESCE(h2.state, 'Unknown') ||
        ' (' || COALESCE(h2.county, 'Unknown') || ').'
        AS content,
      COALESCE(h2.city, 'Unknown') AS county,
      COALESCE(h2.state, 'Unknown') AS state,
      COALESCE(h2.county, 'Unknown') AS county_name,
      h2."streetviewurl1" AS image_url, h2."streetviewurl2" AS image_url2, h2."streetviewurl3" AS image_url3,
      NULL::text AS listing_url, h2."DateUpdate" AS created_at, 'homes2'::text AS source
    FROM homes2 h2
    CROSS JOIN nearest_city nc
    WHERE h2."streetviewurl1" IS NOT NULL AND lower(h2.city) = nc.city_key AND h2.state = nc.st_code
    UNION ALL
    SELECT
      h3.id::text, NULL::date,
      'Property at ' || COALESCE(h3."Full_Address", 'Unknown address') ||
        '. Located in ' || COALESCE(h3.city, 'Unknown') || ', ' || COALESCE(h3."State", 'Unknown') ||
        ' (' || COALESCE(h3.county, 'Unknown') || ' County).'
        AS content,
      COALESCE(h3.city, 'Unknown') AS county,
      COALESCE(h3."State", 'Unknown') AS state,
      COALESCE(h3.county, 'Unknown') AS county_name,
      h3."streetviewurl1" AS image_url, h3."streetviewurl2" AS image_url2, h3."streetviewurl3" AS image_url3,
      NULL::text AS listing_url, h3."DateUpdate" AS created_at, 'homes3'::text AS source
    FROM homes3 h3
    CROSS JOIN nearest_city nc
    WHERE h3."streetviewurl1" IS NOT NULL AND lower(h3.city) = nc.city_key AND h3."State" = nc.st_code
  )
  SELECT * FROM matching_homes ORDER BY random() LIMIT 1;
$$;
GRANT EXECUTE ON FUNCTION get_nearest_home(double precision, double precision) TO anon, authenticated;

-- 22. Enable pgcron
CREATE EXTENSION IF NOT EXISTS pg_cron;

NOTIFY pgrst, 'reload schema';
