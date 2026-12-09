/*
# MI lat/lon btree index
# Creates btree index on latitude, longitude columns of MI table
*/
CREATE INDEX IF NOT EXISTS idx_mi_lat_lon ON "MI" USING btree ("latitude", "longitude");