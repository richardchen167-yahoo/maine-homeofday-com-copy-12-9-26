/*
# NC: Create composite index on state data table

Creates the (State, County, Post_City, OID_) index needed for fast random home selection.
*/

CREATE INDEX IF NOT EXISTS idx_nc_location_oid
  ON "NC" ("State", "County", "Post_City", "OID_");

NOTIFY pgrst, 'reload schema';