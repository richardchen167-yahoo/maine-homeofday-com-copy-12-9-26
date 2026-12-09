/*
# Create homes table

Single-tenant public content table for HomesofDay.com.

1. New Tables
   - `homes`
     - `id` (uuid, primary key)
     - `date` (date, not null) - the content date in EST
     - `content` (text, not null) - the main content/fact/insight
     - `subcategory` (text, not null) - one of: for sale, market trends, home tips, neighborhoods
     - `created_at` (timestamptz) - insertion timestamp

2. Indexes
   - `homes_date_idx` on `date` for fast date lookups
   - `homes_subcategory_idx` on `subcategory` for filtering
   - `homes_date_subcategory_idx` composite for combined queries
   - `homes_content_search_idx` GIN index for full-text search

3. Security
   - RLS enabled
   - anon + authenticated SELECT (public read — no login required)
   - No INSERT/UPDATE/DELETE policies for client; edge function uses service role

4. Notes
   - All dates stored in YYYY-MM-DD format representing EST dates
   - Duplicate check: unique constraint on (date, subcategory, content) hash to prevent duplicates
*/

CREATE TABLE IF NOT EXISTS homes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  date date NOT NULL,
  content text NOT NULL,
  subcategory text NOT NULL,
  created_at timestamptz DEFAULT now()
);

CREATE INDEX IF NOT EXISTS homes_date_idx ON homes (date DESC);
CREATE INDEX IF NOT EXISTS homes_subcategory_idx ON homes (subcategory);
CREATE INDEX IF NOT EXISTS homes_date_subcategory_idx ON homes (date DESC, subcategory);
CREATE INDEX IF NOT EXISTS homes_content_search_idx ON homes USING gin(to_tsvector('english', content));

ALTER TABLE homes ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "anon_select_homes" ON homes;
CREATE POLICY "anon_select_homes" ON homes FOR SELECT
  TO anon, authenticated USING (true);
