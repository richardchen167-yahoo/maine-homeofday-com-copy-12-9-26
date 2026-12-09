/*
# NC State Setup: Create NC state data table

1. Purpose
- Create the "NC" table to hold North Carolina parcel/listing data.
- Table name is the 2-letter state code, as required by the state-agnostic platform.

2. New Table
- "NC" with columns: OID_, State, County, Post_City, AddNo_Full, StNam_Full, Zip_Code, Latitude, Longitude.

3. Security
- RLS enabled. Public read (anon + authenticated). Service role write.
*/

CREATE TABLE IF NOT EXISTS "NC" (
  "OID_" bigint PRIMARY KEY,
  "State" text,
  "County" text,
  "Post_City" text,
  "AddNo_Full" text,
  "StNam_Full" text,
  "Zip_Code" text,
  "Latitude" double precision,
  "Longitude" double precision
);

ALTER TABLE "NC" ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "anon_read_NC" ON "NC";
CREATE POLICY "anon_read_NC" ON "NC"
  FOR SELECT TO anon, authenticated USING (true);

DROP POLICY IF EXISTS "service_insert_NC" ON "NC";
CREATE POLICY "service_insert_NC" ON "NC"
  FOR INSERT TO service_role WITH CHECK (true);

DROP POLICY IF EXISTS "service_update_NC" ON "NC";
CREATE POLICY "service_update_NC" ON "NC"
  FOR UPDATE TO service_role USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS "service_delete_NC" ON "NC";
CREATE POLICY "service_delete_NC" ON "NC"
  FOR DELETE TO service_role USING (true);