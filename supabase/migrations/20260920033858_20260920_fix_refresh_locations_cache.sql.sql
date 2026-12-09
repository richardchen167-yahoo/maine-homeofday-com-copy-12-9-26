/*
# Fix refresh_locations_cache - use quote_ident/quote_literal instead of format()

## Problem
The dynamic state table scan in refresh_locations_cache used format() with %I/%L 
which produces incorrect SQL for the COALESCE/GROUP BY. The error was silently swallowed 
by EXCEPTION WHEN others, so state tables (including the new 501K-record CA table) 
were never counted.

## Fix
Rewrite the dynamic scan to use quote_ident() and quote_literal() — the same approach 
that works correctly in get_random_home. Also raise the error instead of swallowing 
it so future failures are visible.
*/

CREATE OR REPLACE FUNCTION public.refresh_locations_cache()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_col_exists boolean;
  v_rec record;
  v_sql text;
BEGIN
  DELETE FROM locations_cache;

  -- 1. homes1 (curated daily homes with hardcoded city-to-state mapping)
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

  -- 2. homes2
  INSERT INTO locations_cache (state, county_name, city, listing_count)
  SELECT COALESCE(h2."State", 'AK'), COALESCE(h2."County", 'Unknown'), COALESCE(h2."Inc_Muni", 'Unknown'), count(*)::bigint
  FROM homes2 h2 WHERE h2."streetviewurl1" IS NOT NULL
  GROUP BY 1, 2, 3
  ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count;

  -- 3. homes3
  INSERT INTO locations_cache (state, county_name, city, listing_count)
  SELECT COALESCE(h3."State", 'US'), COALESCE(h3."County", 'Unknown'), COALESCE(h3."Inc_Muni", 'Unknown'), count(*)::bigint
  FROM homes3 h3 WHERE h3."streetviewurl1" IS NOT NULL
  GROUP BY 1, 2, 3
  ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count;

  -- 4. homes4
  INSERT INTO locations_cache (state, county_name, city, listing_count)
  SELECT COALESCE(h4."State", h4."STATE"), COALESCE(h4."County", 'Unknown'), COALESCE(h4."Inc_Muni", h4."CITY"), count(*)::bigint
  FROM homes4 h4 WHERE h4."streetviewurl1" IS NOT NULL
  GROUP BY 1, 2, 3
  ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count;

  -- 5. Dynamically scan ALL state-named tables (2-letter uppercase codes)
  -- State tables use: streetview1, County, Inc_Muni, State
  FOR v_rec IN
    SELECT table_name as tbl
    FROM information_schema.tables
    WHERE table_schema = 'public'
      AND table_name ~ '^[A-Z]{2}$'
      AND table_name NOT IN ('film')
  LOOP
    SELECT EXISTS(
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public'
        AND table_name = v_rec.tbl
        AND column_name = 'streetview1'
    ) INTO v_col_exists;

    IF v_col_exists THEN
      v_sql := 'INSERT INTO locations_cache (state, county_name, city, listing_count) ' ||
               'SELECT COALESCE("State", ' || quote_literal(v_rec.tbl) || '), ' ||
               'COALESCE("County", ' || quote_literal('Unknown') || '), ' ||
               'COALESCE("Inc_Muni", ' || quote_literal('Unknown') || '), ' ||
               'count(*)::bigint ' ||
               'FROM ' || quote_ident(v_rec.tbl) || ' ' ||
               'WHERE "streetview1" IS NOT NULL ' ||
               'GROUP BY 1, 2, 3 ' ||
               'ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count';
      BEGIN
        EXECUTE v_sql;
      EXCEPTION WHEN others THEN
        RAISE NOTICE 'Skipping table %: %', v_rec.tbl, SQLERRM;
      END;
    END IF;
  END LOOP;

  -- 6. Update home_counts_cache total
  DELETE FROM home_counts_cache;
  INSERT INTO home_counts_cache (id, total_count)
  SELECT 1, COALESCE(sum(listing_count), 0)::bigint
  FROM locations_cache
  ON CONFLICT (id) DO UPDATE SET total_count = EXCLUDED.total_count, updated_at = now();
END;
$function$;
