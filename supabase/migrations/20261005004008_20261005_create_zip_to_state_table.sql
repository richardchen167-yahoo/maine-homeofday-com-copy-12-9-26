/*
# Create zip_to_state lookup table

1. New Tables
- `zip_to_state` — maps 5-digit ZIP codes to 2-letter state abbreviations
  - `zip_code` (text, 5 digits, primary key)
  - `state` (text, 2-letter state code, e.g. "IL", "NY")
- Used for instant, free state resolution when a user searches by ZIP code
- Data source: public domain ZIP code data (derived from the IL state table's 
  Zip_Code column and a comprehensive national dataset)

2. Security
- RLS enabled, public read access (anon + authenticated)
- No write access from frontend — data is static reference data
*/

CREATE TABLE IF NOT EXISTS zip_to_state (
  zip_code text PRIMARY KEY,
  state text NOT NULL
);

ALTER TABLE zip_to_state ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "public_read_zip_to_state" ON zip_to_state;
CREATE POLICY "public_read_zip_to_state"
  ON zip_to_state FOR SELECT TO anon, authenticated USING (true);

GRANT SELECT ON zip_to_state TO anon, authenticated;
