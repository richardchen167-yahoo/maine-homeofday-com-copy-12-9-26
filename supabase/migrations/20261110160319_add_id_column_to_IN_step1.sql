/*
# Add id column to IN (Indiana) state table — Step 1: Column only

Adds a bigint "id" column to the "IN" table without populating it.
The column will be populated in a separate step.

Also enables RLS and grants public read access.
*/

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'IN' AND column_name = 'id'
  ) THEN
    ALTER TABLE "IN" ADD COLUMN id bigint;
  END IF;
END
$$;

ALTER TABLE "IN" ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "anon_read_IN" ON "IN";
CREATE POLICY "anon_read_IN" ON "IN"
  FOR SELECT TO anon, authenticated USING (true);
GRANT SELECT ON "IN" TO anon, authenticated;

NOTIFY pgrst, 'reload schema';
