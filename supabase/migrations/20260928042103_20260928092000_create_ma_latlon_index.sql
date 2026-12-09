/*
# Create lat/lon btree index for Massachusetts

1. Purpose
- Add a btree index on latitude/longitude for the proximity bounding-box pre-filter used by search_homes().
- Trigram GIN indexes are skipped due to disk space constraints on this project.

2. Modified tables
- `MA`: add btree index on ("Latitude", "Longitude").

3. Security
- No tables, columns, grants, or RLS policies are changed.
*/

CREATE INDEX IF NOT EXISTS idx_ma_lat_lon
  ON public."MA" USING btree ("Latitude", "Longitude");