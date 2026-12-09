/*
# Add id column to IN (Indiana) state table — Step 2: Primary key

Sets the id column to NOT NULL and adds a primary key constraint.
The id column was already populated with sequential values via a sequence.
*/

ALTER TABLE "IN" ALTER COLUMN id SET NOT NULL;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.table_constraints
    WHERE table_schema = 'public' AND table_name = 'IN' AND constraint_type = 'PRIMARY KEY'
  ) THEN
    ALTER TABLE "IN" ADD CONSTRAINT "IN_pkey" PRIMARY KEY (id);
  END IF;
END
$$;

NOTIFY pgrst, 'reload schema';
