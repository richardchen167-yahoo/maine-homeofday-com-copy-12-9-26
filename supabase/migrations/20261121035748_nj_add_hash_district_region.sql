/*
# Add hash column to NJ state table (new schema requirement)

1. Modified tables
- "NJ": adds "hash" text NOT NULL DEFAULT '' (new schema requires a non-null
  hash column; the imported CSV did not include it). Uses DEFAULT so no mass
  UPDATE of 939K rows is needed. Also adds optional "district" and "region"
  text columns per the new schema layout.
2. Notes
- No data is dropped or modified; existing rows keep their values.
Idempotent: IF NOT EXISTS guards.
*/

ALTER TABLE "NJ" ADD COLUMN IF NOT EXISTS "hash" text NOT NULL DEFAULT '';
ALTER TABLE "NJ" ADD COLUMN IF NOT EXISTS "district" text;
ALTER TABLE "NJ" ADD COLUMN IF NOT EXISTS "region" text;
