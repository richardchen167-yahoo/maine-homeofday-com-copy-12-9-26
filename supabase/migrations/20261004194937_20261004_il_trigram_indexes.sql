
CREATE INDEX IF NOT EXISTS idx_il_stnam_trgm
  ON "IL" USING gin ("StNam_Full" gin_trgm_ops);

CREATE INDEX IF NOT EXISTS idx_il_postcity_trgm
  ON "IL" USING gin ("Post_City" gin_trgm_ops);

CREATE INDEX IF NOT EXISTS idx_il_county_trgm
  ON "IL" USING gin ("County" gin_trgm_ops);
