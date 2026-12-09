/*
# Bring the WY table up to the 11-15-26 new schema

1. Modified Table
   - "WY" (261,845 rows, primary key on id, RLS already enabled):
     - Adds `hash` text NOT NULL DEFAULT '' (new-schema unique row hash;
       defaulted so the existing rows load without a mass update).
     - Adds `district` text and `region` text (nullable, new-schema columns).
2. Data Safety
   - ADD COLUMN only — no drops, no type changes, no row rewrites.
3. Security
   - No policy changes; the table already has RLS with a public read policy.
*/
ALTER TABLE "WY" ADD COLUMN IF NOT EXISTS hash text NOT NULL DEFAULT '';
ALTER TABLE "WY" ADD COLUMN IF NOT EXISTS district text;
ALTER TABLE "WY" ADD COLUMN IF NOT EXISTS region text;