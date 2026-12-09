/*
# Rebuild all infrastructure for new database schema (part 1: tables + cache functions)

Creates locations_cache and home_counts_cache tables, plus refresh functions
that aggregate across all 5 data source categories:
1. homes1 (512 rows, date/content/county/image_url, city in 'county' column)
2. homes2 (62875 rows, Alaska, Inc_Muni/State/County/streetviewurl1)
3. homes3 (97356 rows, Utah, Inc_Muni/State/County/streetviewurl1)
4. homes4 (49756 rows, CO+UT+others, Inc_Muni/State for CO+UT, CITY/STATE for others)
5. State tables (AL,AR,AZ,DE,GA,IA,ID,IN,KS,KY,LA,MA,MD,ME,MO,MT,NC,ND,NE,NJ,NM)
*/

-- locations_cache table
CREATE TABLE IF NOT EXISTS locations_cache (
  state text NOT NULL DEFAULT '',
  county_name text NOT NULL DEFAULT '',
  city text NOT NULL DEFAULT '',
  listing_count bigint NOT NULL DEFAULT 0,
  PRIMARY KEY (state, county_name, city)
);
ALTER TABLE locations_cache ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "anon_read_locations_cache" ON locations_cache;
CREATE POLICY "anon_read_locations_cache" ON locations_cache FOR SELECT
  TO anon, authenticated USING (true);

-- home_counts_cache table
CREATE TABLE IF NOT EXISTS home_counts_cache (
  id int PRIMARY KEY DEFAULT 1,
  total_count bigint NOT NULL DEFAULT 0,
  updated_at timestamptz DEFAULT now()
);
ALTER TABLE home_counts_cache ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "anon_read_home_counts_cache" ON home_counts_cache;
CREATE POLICY "anon_read_home_counts_cache" ON home_counts_cache FOR SELECT
  TO anon, authenticated USING (true);

-- refresh_locations_cache
CREATE OR REPLACE FUNCTION refresh_locations_cache()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  DELETE FROM locations_cache;

  -- homes1: city is in 'county' column, state derived from city name
  INSERT INTO locations_cache (state, county_name, city, listing_count)
  SELECT
    CASE
      WHEN h.county IN ('Bridgeport','Bristol','Danbury','Hartford','Meriden','Middletown','New Haven','New London','Norwalk','Stamford','Waterbury') THEN 'CT'
      WHEN h.county = 'Chicago' THEN 'IL'
      WHEN h.county = 'Detroit' THEN 'MI'
      WHEN h.county IN ('Los Angeles','San Francisco') THEN 'CA'
      WHEN h.county = 'New York' THEN 'NY'
      WHEN h.county = 'Norfolk' THEN 'VA'
      WHEN h.county = 'Philadelphia' THEN 'PA'
      WHEN h.county = 'Phoenix' THEN 'AZ'
      WHEN h.county = 'Seattle' THEN 'WA'
      WHEN h.county = 'St. Paul' THEN 'MN'
      ELSE 'US'
    END,
    COALESCE(h.county, 'Unknown'),
    COALESCE(h.county, 'Unknown'),
    count(*)::bigint
  FROM homes1 h WHERE h.image_url IS NOT NULL
  GROUP BY 1, 2, 3
  ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count;

  -- homes2: Alaska
  INSERT INTO locations_cache (state, county_name, city, listing_count)
  SELECT COALESCE(h2."State", 'AK'), COALESCE(h2."County", 'Unknown'), COALESCE(h2."Inc_Muni", 'Unknown'), count(*)::bigint
  FROM homes2 h2 WHERE h2."streetviewurl1" IS NOT NULL
  GROUP BY 1, 2, 3
  ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count;

  -- homes3: Utah
  INSERT INTO locations_cache (state, county_name, city, listing_count)
  SELECT COALESCE(h3."State", 'UT'), COALESCE(h3."County", 'Unknown'), COALESCE(h3."Inc_Muni", 'Unknown'), count(*)::bigint
  FROM homes3 h3 WHERE h3."streetviewurl1" IS NOT NULL
  GROUP BY 1, 2, 3
  ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count;

  -- homes4 Part A: CO+UT (State, County, Inc_Muni)
  INSERT INTO locations_cache (state, county_name, city, listing_count)
  SELECT COALESCE(h4."State", 'CO'), COALESCE(h4."County", 'Unknown'), COALESCE(h4."Inc_Muni", 'Unknown'), count(*)::bigint
  FROM homes4 h4 WHERE h4."streetviewurl1" IS NOT NULL AND h4."State" IS NOT NULL
  GROUP BY 1, 2, 3
  ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count;

  -- homes4 Part B: other states (STATE, County, CITY)
  INSERT INTO locations_cache (state, county_name, city, listing_count)
  SELECT COALESCE(h4."STATE", 'US'), COALESCE(h4."County", 'Unknown'), COALESCE(h4."CITY", 'Unknown'), count(*)::bigint
  FROM homes4 h4 WHERE h4."streetviewurl1" IS NOT NULL AND h4."State" IS NULL AND h4."STATE" IS NOT NULL
  GROUP BY 1, 2, 3
  ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count;

  -- State tables
  INSERT INTO locations_cache (state, county_name, city, listing_count)
  SELECT t."State", COALESCE(t."County", 'Unknown'), COALESCE(t."Inc_Muni", 'Unknown'), count(*)::bigint
  FROM "AL" t WHERE t."streetview1" IS NOT NULL GROUP BY 1, 2, 3
  ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count;
  INSERT INTO locations_cache (state, county_name, city, listing_count)
  SELECT t."State", COALESCE(t."County", 'Unknown'), COALESCE(t."Inc_Muni", 'Unknown'), count(*)::bigint
  FROM "AR" t WHERE t."streetview1" IS NOT NULL GROUP BY 1, 2, 3
  ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count;
  INSERT INTO locations_cache (state, county_name, city, listing_count)
  SELECT t."State", COALESCE(t."County", 'Unknown'), COALESCE(t."Inc_Muni", 'Unknown'), count(*)::bigint
  FROM "AZ" t WHERE t."streetview1" IS NOT NULL GROUP BY 1, 2, 3
  ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count;
  INSERT INTO locations_cache (state, county_name, city, listing_count)
  SELECT t."State", COALESCE(t."County", 'Unknown'), COALESCE(t."Inc_Muni", 'Unknown'), count(*)::bigint
  FROM "DE" t WHERE t."streetview1" IS NOT NULL GROUP BY 1, 2, 3
  ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count;
  INSERT INTO locations_cache (state, county_name, city, listing_count)
  SELECT t."State", COALESCE(t."County", 'Unknown'), COALESCE(t."Inc_Muni", 'Unknown'), count(*)::bigint
  FROM "GA" t WHERE t."streetview1" IS NOT NULL GROUP BY 1, 2, 3
  ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count;
  INSERT INTO locations_cache (state, county_name, city, listing_count)
  SELECT t."State", COALESCE(t."County", 'Unknown'), COALESCE(t."Inc_Muni", 'Unknown'), count(*)::bigint
  FROM "IA" t WHERE t."streetview1" IS NOT NULL GROUP BY 1, 2, 3
  ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count;
  INSERT INTO locations_cache (state, county_name, city, listing_count)
  SELECT t."State", COALESCE(t."County", 'Unknown'), COALESCE(t."Inc_Muni", 'Unknown'), count(*)::bigint
  FROM "ID" t WHERE t."streetview1" IS NOT NULL GROUP BY 1, 2, 3
  ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count;
  INSERT INTO locations_cache (state, county_name, city, listing_count)
  SELECT t."State", COALESCE(t."County", 'Unknown'), COALESCE(t."Inc_Muni", 'Unknown'), count(*)::bigint
  FROM "IN" t WHERE t."streetview1" IS NOT NULL GROUP BY 1, 2, 3
  ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count;
  INSERT INTO locations_cache (state, county_name, city, listing_count)
  SELECT t."State", COALESCE(t."County", 'Unknown'), COALESCE(t."Inc_Muni", 'Unknown'), count(*)::bigint
  FROM "KS" t WHERE t."streetview1" IS NOT NULL GROUP BY 1, 2, 3
  ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count;
  INSERT INTO locations_cache (state, county_name, city, listing_count)
  SELECT t."State", COALESCE(t."County", 'Unknown'), COALESCE(t."Inc_Muni", 'Unknown'), count(*)::bigint
  FROM "KY" t WHERE t."streetview1" IS NOT NULL GROUP BY 1, 2, 3
  ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count;
  INSERT INTO locations_cache (state, county_name, city, listing_count)
  SELECT t."State", COALESCE(t."County", 'Unknown'), COALESCE(t."Inc_Muni", 'Unknown'), count(*)::bigint
  FROM "LA" t WHERE t."streetview1" IS NOT NULL GROUP BY 1, 2, 3
  ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count;
  INSERT INTO locations_cache (state, county_name, city, listing_count)
  SELECT t."State", COALESCE(t."County", 'Unknown'), COALESCE(t."Inc_Muni", 'Unknown'), count(*)::bigint
  FROM "MA" t WHERE t."streetview1" IS NOT NULL GROUP BY 1, 2, 3
  ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count;
  INSERT INTO locations_cache (state, county_name, city, listing_count)
  SELECT t."State", COALESCE(t."County", 'Unknown'), COALESCE(t."Inc_Muni", 'Unknown'), count(*)::bigint
  FROM "MD" t WHERE t."streetview1" IS NOT NULL GROUP BY 1, 2, 3
  ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count;
  INSERT INTO locations_cache (state, county_name, city, listing_count)
  SELECT t."State", COALESCE(t."County", 'Unknown'), COALESCE(t."Inc_Muni", 'Unknown'), count(*)::bigint
  FROM "ME" t WHERE t."streetview1" IS NOT NULL GROUP BY 1, 2, 3
  ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count;
  INSERT INTO locations_cache (state, county_name, city, listing_count)
  SELECT t."State", COALESCE(t."County", 'Unknown'), COALESCE(t."Inc_Muni", 'Unknown'), count(*)::bigint
  FROM "MO" t WHERE t."streetview1" IS NOT NULL GROUP BY 1, 2, 3
  ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count;
  INSERT INTO locations_cache (state, county_name, city, listing_count)
  SELECT t."State", COALESCE(t."County", 'Unknown'), COALESCE(t."Inc_Muni", 'Unknown'), count(*)::bigint
  FROM "MT" t WHERE t."streetview1" IS NOT NULL GROUP BY 1, 2, 3
  ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count;
  INSERT INTO locations_cache (state, county_name, city, listing_count)
  SELECT t."State", COALESCE(t."County", 'Unknown'), COALESCE(t."Inc_Muni", 'Unknown'), count(*)::bigint
  FROM "NC" t WHERE t."streetview1" IS NOT NULL GROUP BY 1, 2, 3
  ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count;
  INSERT INTO locations_cache (state, county_name, city, listing_count)
  SELECT t."State", COALESCE(t."County", 'Unknown'), COALESCE(t."Inc_Muni", 'Unknown'), count(*)::bigint
  FROM "ND" t WHERE t."streetview1" IS NOT NULL GROUP BY 1, 2, 3
  ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count;
  INSERT INTO locations_cache (state, county_name, city, listing_count)
  SELECT t."State", COALESCE(t."County", 'Unknown'), COALESCE(t."Inc_Muni", 'Unknown'), count(*)::bigint
  FROM "NE" t WHERE t."streetview1" IS NOT NULL GROUP BY 1, 2, 3
  ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count;
  INSERT INTO locations_cache (state, county_name, city, listing_count)
  SELECT t."State", COALESCE(t."County", 'Unknown'), COALESCE(t."Inc_Muni", 'Unknown'), count(*)::bigint
  FROM "NJ" t WHERE t."streetview1" IS NOT NULL GROUP BY 1, 2, 3
  ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count;
  INSERT INTO locations_cache (state, county_name, city, listing_count)
  SELECT t."State", COALESCE(t."County", 'Unknown'), COALESCE(t."Inc_Muni", 'Unknown'), count(*)::bigint
  FROM "NM" t WHERE t."streetview1" IS NOT NULL GROUP BY 1, 2, 3
  ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count;
END;
$$;

-- refresh_home_counts_cache
CREATE OR REPLACE FUNCTION refresh_home_counts_cache()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE v_total bigint;
BEGIN
  SELECT (
    (SELECT count(*) FROM homes1 WHERE image_url IS NOT NULL) +
    (SELECT count(*) FROM homes2 WHERE "streetviewurl1" IS NOT NULL) +
    (SELECT count(*) FROM homes3 WHERE "streetviewurl1" IS NOT NULL) +
    (SELECT count(*) FROM homes4 WHERE "streetviewurl1" IS NOT NULL) +
    (SELECT count(*) FROM "AL" WHERE "streetview1" IS NOT NULL) +
    (SELECT count(*) FROM "AR" WHERE "streetview1" IS NOT NULL) +
    (SELECT count(*) FROM "AZ" WHERE "streetview1" IS NOT NULL) +
    (SELECT count(*) FROM "DE" WHERE "streetview1" IS NOT NULL) +
    (SELECT count(*) FROM "GA" WHERE "streetview1" IS NOT NULL) +
    (SELECT count(*) FROM "IA" WHERE "streetview1" IS NOT NULL) +
    (SELECT count(*) FROM "ID" WHERE "streetview1" IS NOT NULL) +
    (SELECT count(*) FROM "IN" WHERE "streetview1" IS NOT NULL) +
    (SELECT count(*) FROM "KS" WHERE "streetview1" IS NOT NULL) +
    (SELECT count(*) FROM "KY" WHERE "streetview1" IS NOT NULL) +
    (SELECT count(*) FROM "LA" WHERE "streetview1" IS NOT NULL) +
    (SELECT count(*) FROM "MA" WHERE "streetview1" IS NOT NULL) +
    (SELECT count(*) FROM "MD" WHERE "streetview1" IS NOT NULL) +
    (SELECT count(*) FROM "ME" WHERE "streetview1" IS NOT NULL) +
    (SELECT count(*) FROM "MO" WHERE "streetview1" IS NOT NULL) +
    (SELECT count(*) FROM "MT" WHERE "streetview1" IS NOT NULL) +
    (SELECT count(*) FROM "NC" WHERE "streetview1" IS NOT NULL) +
    (SELECT count(*) FROM "ND" WHERE "streetview1" IS NOT NULL) +
    (SELECT count(*) FROM "NE" WHERE "streetview1" IS NOT NULL) +
    (SELECT count(*) FROM "NJ" WHERE "streetview1" IS NOT NULL) +
    (SELECT count(*) FROM "NM" WHERE "streetview1" IS NOT NULL)
  ) INTO v_total;

  INSERT INTO home_counts_cache (id, total_count, updated_at)
  VALUES (1, v_total, now())
  ON CONFLICT (id) DO UPDATE SET total_count = EXCLUDED.total_count, updated_at = now();
END;
$$;

-- Populate caches now
SELECT refresh_locations_cache();
SELECT refresh_home_counts_cache();

NOTIFY pgrst, 'reload schema';
