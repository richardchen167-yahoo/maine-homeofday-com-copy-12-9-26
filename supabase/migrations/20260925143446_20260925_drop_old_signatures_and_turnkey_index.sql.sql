/*
# Drop old hardcoded function signatures + turnkey index creation

## Problem 1
Old function signatures without p_state still exist and hardcode "AR":
- search_homes(text, integer) — queries literal "AR" table
- get_all_locations() — no state filter (returns all states, not wrong but ambiguous)
- get_ranked_locations() — same
- get_total_homes_count() — same

The new state-agnostic versions exist alongside them but PostgreSQL calls
the old signatures when the caller omits p_state. This means search_homes
called without a state still scans the AR table directly.

## Fix 1
DROP the old signatures so only the new state-agnostic versions remain.
The new versions all have p_state DEFAULT NULL, so callers that omit p_state
will now hit the dynamic versions instead.

## Problem 2
The composite index idx_ar_location_oid only exists on the "AR" table.
When a new state table is imported (e.g., "FL", "TX"), it won't have the
index and get_random_home will fall back to full table scans.

## Fix 2
Create a turnkey function ensure_state_index(p_state) that creates the
composite (State, County, Post_City, OID_) index on any state table.
Call it after importing a new state's data.

## Security
- All functions remain SECURITY DEFINER with search_path = public
- State table names validated against information_schema
- No changes to RLS policies
*/

-- ============================================================
-- 1. Drop old hardcoded function signatures
-- ============================================================
DROP FUNCTION IF EXISTS search_homes(text, integer);
DROP FUNCTION IF EXISTS get_all_locations();
DROP FUNCTION IF EXISTS get_ranked_locations();
DROP FUNCTION IF EXISTS get_total_homes_count();

-- ============================================================
-- 2. Turnkey index creation function
-- Creates the composite location+OID index on any state table
-- ============================================================
CREATE OR REPLACE FUNCTION ensure_state_index(p_state text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_state text;
  v_table_exists boolean;
  v_index_name text;
BEGIN
  v_state := upper(trim(p_state));

  SELECT EXISTS (
    SELECT 1 FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name = v_state
  ) INTO v_table_exists;

  IF NOT v_table_exists THEN
    RAISE NOTICE 'No data table found for state %', v_state;
    RETURN;
  END IF;

  v_index_name := 'idx_' || lower(v_state) || '_location_oid';

  EXECUTE format(
    'CREATE INDEX IF NOT EXISTS %I ON %I ("State", "County", "Post_City", "OID_")',
    v_index_name, v_state
  );

  RAISE NOTICE 'Index % ensured on table %', v_index_name, v_state;
END;
$$;

-- ============================================================
-- 3. Ensure the AR index exists (idempotent, already present)
-- ============================================================
SELECT ensure_state_index('AR');
