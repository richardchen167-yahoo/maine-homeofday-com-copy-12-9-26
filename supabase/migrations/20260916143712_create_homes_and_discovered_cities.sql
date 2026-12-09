/*
# Add lowercase columns + create homes table + discovered_cities

1. Adds city/state/county lowercase columns to homes2 and homes3
2. Creates homes (homes1) table for daily featured homes
3. Creates discovered_cities table mapping city names to state/county
4. Populates discovered_cities with 21 known cities
5. Enables RLS with anon read + service_role write policies
*/

ALTER TABLE homes2 ADD COLUMN IF NOT EXISTS city text;
ALTER TABLE homes2 ADD COLUMN IF NOT EXISTS state text;
ALTER TABLE homes2 ADD COLUMN IF NOT EXISTS county text;
UPDATE homes2 SET city = "Inc_Muni", state = "State", county = "County" WHERE city IS NULL;

ALTER TABLE homes3 ADD COLUMN IF NOT EXISTS city text;
ALTER TABLE homes3 ADD COLUMN IF NOT EXISTS county text;
UPDATE homes3 SET city = "Inc_Muni", county = "County" WHERE city IS NULL;

CREATE TABLE IF NOT EXISTS homes (
  id text PRIMARY KEY DEFAULT gen_random_uuid()::text,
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
CREATE POLICY "anon_select_homes" ON homes FOR SELECT TO anon, authenticated USING (true);
DROP POLICY IF EXISTS "service_insert_homes" ON homes;
CREATE POLICY "service_insert_homes" ON homes FOR INSERT TO service_role WITH CHECK (true);
DROP POLICY IF EXISTS "service_update_homes" ON homes;
CREATE POLICY "service_update_homes" ON homes FOR UPDATE TO service_role USING (true) WITH CHECK (true);
DROP POLICY IF EXISTS "service_delete_homes" ON homes;
CREATE POLICY "service_delete_homes" ON homes FOR DELETE TO service_role USING (true);

ALTER TABLE homes DROP CONSTRAINT IF EXISTS homes_date_county_key;
ALTER TABLE homes ADD CONSTRAINT homes_date_county_key UNIQUE (date, county);
CREATE INDEX IF NOT EXISTS homes_county_date_idx ON homes (county, date DESC);
CREATE INDEX IF NOT EXISTS homes_county_photo_idx ON homes (county, image_url) WHERE image_url IS NOT NULL;

CREATE TABLE IF NOT EXISTS discovered_cities (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL,
  state text NOT NULL,
  source text NOT NULL DEFAULT 'manual',
  discovered_at timestamptz NOT NULL DEFAULT now(),
  active boolean NOT NULL DEFAULT true,
  county text,
  UNIQUE(name, state)
);
ALTER TABLE discovered_cities ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "anon_select_discovered_cities" ON discovered_cities;
CREATE POLICY "anon_select_discovered_cities" ON discovered_cities FOR SELECT TO anon, authenticated USING (true);
DROP POLICY IF EXISTS "service_insert_discovered_cities" ON discovered_cities;
CREATE POLICY "service_insert_discovered_cities" ON discovered_cities FOR INSERT TO service_role WITH CHECK (true);
DROP POLICY IF EXISTS "service_update_discovered_cities" ON discovered_cities;
CREATE POLICY "service_update_discovered_cities" ON discovered_cities FOR UPDATE TO service_role USING (true) WITH CHECK (true);
DROP POLICY IF EXISTS "service_delete_discovered_cities" ON discovered_cities;
CREATE POLICY "service_delete_discovered_cities" ON discovered_cities FOR DELETE TO service_role USING (true);

INSERT INTO discovered_cities (name, state, county, source) VALUES
  ('Chicago','IL','Cook','manual'),
  ('Detroit','MI','Wayne','manual'),
  ('New York','NY','New York','manual'),
  ('Philadelphia','PA','Philadelphia','manual'),
  ('Phoenix','AZ','Maricopa','manual'),
  ('San Francisco','CA','San Francisco','manual'),
  ('Seattle','WA','King','manual'),
  ('St. Paul','MN','Ramsey','manual'),
  ('Norfolk','VA','Norfolk City','manual'),
  ('Los Angeles','CA','Los Angeles','manual'),
  ('Bridgeport','CT','Fairfield','manual'),
  ('Hartford','CT','Hartford','manual'),
  ('New Haven','CT','New Haven','manual'),
  ('New London','CT','New London','manual'),
  ('Norwalk','CT','Fairfield','manual'),
  ('Stamford','CT','Fairfield','manual'),
  ('Danbury','CT','Fairfield','manual'),
  ('Bristol','CT','Hartford','manual'),
  ('Meriden','CT','New Haven','manual'),
  ('Middletown','CT','Middlesex','manual'),
  ('Waterbury','CT','New Haven','manual')
ON CONFLICT (name, state) DO UPDATE SET county = EXCLUDED.county, active = true;
