/*
# Fix refresh_locations_cache - handle CA table with Post_City instead of Inc_Muni

## Problem
The CA table (501,000 records) uses "Post_City" for the city column instead of "Inc_Muni" 
which all other state tables have. The dynamic scan assumed "Inc_Muni" exists, causing 
a silent error that skipped the entire CA table.

## Fix
Detect which city column exists (Inc_Muni or Post_City) and use whichever is available.
This makes the function robust against future uploads with slightly different schemas.
*/

CREATE OR REPLACE FUNCTION public.refresh_locations_cache()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_col_exists boolean;
  v_city_col text;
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
  FOR v_rec IN
    SELECT table_name as tbl
    FROM information_schema.tables
    WHERE table_schema = 'public'
      AND table_name ~ '^[A-Z]{2}$'
      AND table_name NOT IN ('film')
  LOOP
    -- Check for streetview1 column
    SELECT EXISTS(
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public'
        AND table_name = v_rec.tbl
        AND column_name = 'streetview1'
    ) INTO v_col_exists;

    IF v_col_exists THEN
      -- Detect which city column to use: Inc_Muni (most tables) or Post_City (CA table)
      v_city_col := 'Inc_Muni';
      SELECT EXISTS(
        SELECT 1 FROM information_schema.columns
        WHERE table_schema = 'public'
          AND table_name = v_rec.tbl
          AND column_name = 'Inc_Muni'
      ) INTO v_col_exists;
      IF NOT v_col_exists THEN
        SELECT EXISTS(
          SELECT 1 FROM information_schema.columns
          WHERE table_schema = 'public'
            AND table_name = v_rec.tbl
            AND column_name = 'Post_City'
        ) INTO v_col_exists;
        IF v_col_exists THEN
          v_city_col := 'Post_City';
        ELSE
          v_city_col := 'County';
        END IF;
      END IF;

      v_sql := 'INSERT INTO locations_cache (state, county_name, city, listing_count) ' ||
               'SELECT COALESCE("State", ' || quote_literal(v_rec.tbl) || '), ' ||
               'COALESCE("County", ' || quote_literal('Unknown') || '), ' ||
               'COALESCE(' || quote_ident(v_city_col) || ', ' || quote_literal('Unknown') || '), ' ||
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
