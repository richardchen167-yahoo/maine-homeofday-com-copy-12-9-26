
CREATE INDEX IF NOT EXISTS idx_il_lat_lon
  ON "IL" USING btree ("Latitude", "Longitude");
