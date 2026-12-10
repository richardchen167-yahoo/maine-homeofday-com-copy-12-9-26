/*
# Add Montana date lookup index

1. Purpose
- Adds a covering lookup order for same-date listing fallback.
- The app filters by date, county, and city, then advances by listing id.

2. Modified Tables
- `public."MT"`
- No rows or columns are changed.
- Adds an index over `date`, `source_county`, `city`, and `id`.

3. Performance Notes
- The index keeps date-based fallback lookups from scanning the full 1.17 million-row listing table.
- It provides logical ordering for the query, but PostgreSQL does not require rows to be physically adjacent on disk.

4. Safety
- This is a non-destructive index-only change.
- `CONCURRENTLY` avoids blocking normal listing reads while the index is built.
- Run this statement by itself in the Montana project's SQL Editor; PostgreSQL does not allow `CREATE INDEX CONCURRENTLY` inside a transaction.
*/

CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_mt_date_county_city_id
  ON public."MT" ("date", "source_county", "city", "id");
