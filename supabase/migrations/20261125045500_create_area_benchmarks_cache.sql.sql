/*
# Create area_benchmarks cache table (school district comparison averages)

1. Purpose
- The Overview panel compares student-teacher ratios at four levels
  (city/district, county, state, nationwide). The Urban Institute Education
  Data API does not provide state or national averages directly, so the
  `area-public-data` edge function computes them from school-level records.
- Computing state averages requires paging through every school in a state,
  and computing national averages requires paging through every state, which
  is far too slow to do on every property view. This table caches the
  computed averages so each is computed at most once.

2. New Tables
- `area_benchmarks`
  - `id` (uuid, primary key, default gen_random_uuid())
  - `scope` (text, not null): either 'state' or 'nation'
  - `state_code` (text, not null, default ''): two-letter state code for
    scope='state' rows; empty string for scope='nation' rows (NOT NULL so the
    unique index below works with upserts)
  - `level` (text, not null): 'Elementary', 'Middle', or 'High'
  - `avg_student_teacher_ratio` (numeric, not null): mean of per-school
    enrollment / teachers_fte across the scope
  - `school_count` (integer, not null): number of schools in the average
  - `updated_at` (timestamptz, not null, default now())

3. Indexes
- Unique index on (scope, state_code, level) so edge-function upserts
  (merge-duplicates) update existing rows instead of duplicating them.

4. Security
- RLS enabled. Data is public reference data (no user information), so anon
  and authenticated get SELECT via a USING (true) policy.
- No INSERT/UPDATE/DELETE for anon or authenticated: only the
  `area-public-data` edge function writes, using the service role key, which
  bypasses RLS (service_role granted the verbs it needs).

5. Notes
- Migration is idempotent (IF NOT EXISTS / DROP POLICY IF EXISTS) and safe to
  re-run.
*/

CREATE TABLE IF NOT EXISTS area_benchmarks (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  scope text NOT NULL CHECK (scope IN ('state', 'nation')),
  state_code text NOT NULL DEFAULT '',
  level text NOT NULL CHECK (level IN ('Elementary', 'Middle', 'High')),
  avg_student_teacher_ratio numeric NOT NULL,
  school_count integer NOT NULL DEFAULT 0,
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX IF NOT EXISTS area_benchmarks_scope_state_level_idx
  ON area_benchmarks (scope, state_code, level);

ALTER TABLE area_benchmarks ENABLE ROW LEVEL SECURITY;

GRANT SELECT ON area_benchmarks TO anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON area_benchmarks TO service_role;

DROP POLICY IF EXISTS "Public read access to area benchmarks" ON area_benchmarks;
CREATE POLICY "Public read access to area benchmarks"
ON area_benchmarks FOR SELECT
TO anon, authenticated
USING (true);
