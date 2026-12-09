
CREATE INDEX IF NOT EXISTS idx_il_state_county_city_oid
  ON "IL" ("State", "County", "Post_City", "OID_");
