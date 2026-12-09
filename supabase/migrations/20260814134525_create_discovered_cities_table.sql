/*
# Create discovered_cities table

1. New Tables
   - `discovered_cities`
     - `id` (uuid, primary key)
     - `name` (text, city name as displayed, e.g. "Milford")
     - `state` (text, 2-letter state code, e.g. "CT")
     - `source` (text, which data source found it, e.g. "ct-cama")
     - `discovered_at` (timestamptz, when first discovered)
     - `active` (boolean, whether to include in daily runs)

2. Security
   - RLS enabled. Anon + authenticated can read. Only service role can write (edge functions use service role).

3. Notes
   - Edge functions auto-discover new cities from state datasets and register them here.
   - The frontend reads this table to know which cities exist (for state initials display).
*/

CREATE TABLE IF NOT EXISTS discovered_cities (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL,
  state text NOT NULL,
  source text NOT NULL DEFAULT 'ct-cama',
  discovered_at timestamptz NOT NULL DEFAULT now(),
  active boolean NOT NULL DEFAULT true,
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
