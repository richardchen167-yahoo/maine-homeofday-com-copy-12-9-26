/*
# Create cached all-source listing totals

1. New Tables
- `home_counts_cache`
- `source` (text primary key): one of homes1, homes2, or homes3.
- `listing_count` (bigint): current row count for that source table.
- `refreshed_at` (timestamptz): time this source count was last refreshed.

2. New Functions
- `refresh_home_counts_cache()`: refreshes all three source counts in one database call.
- `get_total_homes_count()`: returns the sum of the cached homes1, homes2, and homes3 counts.

3. Purpose
- Box1 can show the complete number of listings across every source without scanning large tables on every visit.
- The per-source rows remain available for future quick-reference displays and diagnostics.

4. Security
- Row-level security is enabled on the cache table.
- Visitors can read cached counts but cannot write or alter them.
- Only the SECURITY DEFINER refresh function can update the cache.
*/

CREATE TABLE IF NOT EXISTS home_counts_cache (
  source text PRIMARY KEY,
  listing_count bigint NOT NULL DEFAULT 0,
  refreshed_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE home_counts_cache ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "public_read_home_counts_cache" ON home_counts_cache;
CREATE POLICY "public_read_home_counts_cache"
  ON home_counts_cache FOR SELECT
  TO anon, authenticated
  USING (true);

GRANT SELECT ON home_counts_cache TO anon, authenticated;

CREATE OR REPLACE FUNCTION refresh_home_counts_cache()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
VOLATILE
SET search_path = public
AS $$
BEGIN
  INSERT INTO home_counts_cache (source, listing_count, refreshed_at)
  VALUES
    ('homes1', (SELECT count(*) FROM homes), now()),
    ('homes2', (SELECT count(*) FROM homes2), now()),
    ('homes3', (SELECT count(*) FROM homes3), now())
  ON CONFLICT (source) DO UPDATE SET
    listing_count = EXCLUDED.listing_count,
    refreshed_at = EXCLUDED.refreshed_at;
END;
$$;

REVOKE ALL ON FUNCTION refresh_home_counts_cache() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION refresh_home_counts_cache() TO service_role;

SELECT refresh_home_counts_cache();

CREATE OR REPLACE FUNCTION get_total_homes_count()
RETURNS bigint
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT COALESCE(SUM(listing_count), 0)::bigint
  FROM home_counts_cache;
$$;

GRANT EXECUTE ON FUNCTION get_total_homes_count() TO anon, authenticated;

NOTIFY pgrst, 'reload schema';
