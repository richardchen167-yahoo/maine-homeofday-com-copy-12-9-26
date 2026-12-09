/*
# Vermont (VT) table: add new-schema columns hash, district, region

1. Modified Tables
- `public."VT"` (361,719 property rows)
2. New Columns
- `hash` (text, NOT NULL, default '') — duplicate-detection fingerprint per the 11-08-26 schema
- `district` (text, nullable) — school/voting district
- `region` (text, nullable) — region label
3. Notes
- Adding NOT NULL text with a DEFAULT is metadata-only in modern Postgres: no table rewrite,
  no mass UPDATE across 361K rows.
- Idempotent via ADD COLUMN IF NOT EXISTS. Matches the pattern used for WY.
*/

ALTER TABLE "VT" ADD COLUMN IF NOT EXISTS hash text NOT NULL DEFAULT '';
ALTER TABLE "VT" ADD COLUMN IF NOT EXISTS district text;
ALTER TABLE "VT" ADD COLUMN IF NOT EXISTS region text;