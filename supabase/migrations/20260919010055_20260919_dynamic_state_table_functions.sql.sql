/*
# Dynamic state table scanning for all 50 states

## Problem
The app has 22 state-named tables (AL, AR, AZ, DE, GA, IA, ID, IL, IN, KS, KY, LA, MA, MD, ME, MO, MT, NC, ND, NE, NJ, NM) containing address records with street view URLs, lat/lon, county, city, state, and zip data. However, the database functions (refresh_locations_cache, get_random_home, search_homes, count_homes_for_location) only read from homes1-homes4 and had hardcoded city-to-state mappings. The 211,000 IL records (and all other state table records) were invisible to the app.

## Solution
Rewrite all four database functions to dynamically detect any table whose name matches a 2-letter US state abbreviation pattern (2 uppercase letters, matching the format of existing tables like "IL", "AL", etc.). The functions now:
1. Scan information_schema for tables matching ^[A-Z]{2}$ in the public schema
2. Use EXECUTE with dynamic SQL to query each state table
3. Include results from state tables alongside homes1-homes4
4. Work automatically for any future state table uploads (e.g., if you upload a "TX" table, it's automatically included)

## Functions modified
- refresh_locations_cache: Now scans all state tables + homes1-homes4 for location counts
- get_random_home: Now queries state tables when p_state matches a table name
- search_homes: Now searches across all state tables
- count_homes_for_location: Now includes state table counts via locations_cache

## Security
- All functions remain SECURITY DEFINER with search_path = 'public'
- No RLS changes needed (functions already bypass RLS via SECURITY DEFINER)
- Dynamic SQL only queries tables that exist in information_schema, preventing injection

## Important notes
1. State tables must have these columns: "State", "County", "Inc_Muni", "Latitude", "Longitude", "streetviewurl1", "streetviewurl2", "streetviewurl3", "Full_Address", "Zip_Code", "DateUpdate"
2. Tables are detected by name pattern: exactly 2 uppercase letters (e.g., "IL", "TX", "CA")
3. The existing homes1-homes4 tables continue to work as before
4. Non-state 2-letter tables (like "film") are excluded because they lack the required columns
*/

CREATE OR REPLACE FUNCTION public.refresh_locations_cache()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_state_code text;
  v_table_exists boolean;
  v_col_exists boolean;
  v_rec record;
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
    SELECT table_name as tbl, table_name as state_code
    FROM information_schema.tables
    WHERE table_schema = 'public'
      AND table_name ~ '^[A-Z]{2}$'
      AND table_name NOT IN ('film')
  LOOP
    -- Verify the table has the required columns before querying
    SELECT EXISTS(
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public'
        AND table_name = v_rec.tbl
        AND column_name = 'streetviewurl1'
    ) INTO v_col_exists;

    IF v_col_exists THEN
      BEGIN
        EXECUTE format(
          'INSERT INTO locations_cache (state, county_name, city, listing_count)
           SELECT COALESCE(%I, %L), COALESCE(%I, %L), COALESCE(%I, %L), count(*)::bigint
           FROM %I
           WHERE %I IS NOT NULL
           GROUP BY 1, 2, 3
           ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count',
          'State', v_rec.state_code,
          'County', 'Unknown',
          'Inc_Muni', 'Unknown',
          v_rec.tbl,
          'streetviewurl1'
        );
      EXCEPTION WHEN others THEN
        -- Skip tables that error (missing columns, etc.)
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


CREATE OR REPLACE FUNCTION public.get_random_home(
  p_date date DEFAULT NULL,
  p_state text DEFAULT NULL,
  p_county_name text DEFAULT NULL,
  p_city text DEFAULT NULL
)
RETURNS TABLE(
  id text, date date, content text, county text,
  state text, county_name text,
  image_url text, image_url2 text, image_url3 text,
  listing_url text, created_at timestamp with time zone,
  source text, latitude double precision, longitude double precision
)
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_count bigint;
  v_offset bigint;
  v_state_table_exists boolean;
  v_col_exists boolean;
  v_sql text;
  v_state_upper text;
  v_rec record;
BEGIN
  -- 1. Try homes1 by date first (curated daily homes)
  IF p_date IS NOT NULL THEN
    SELECT count(*) INTO v_count FROM homes1 h
    WHERE h.image_url IS NOT NULL AND h.date::date = p_date
      AND (p_city IS NULL OR h.county ILIKE p_city)
      AND (p_state IS NULL OR (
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
        END = p_state
      ));

    IF v_count > 0 THEN
      v_offset := floor(random() * v_count);
      RETURN QUERY
      SELECT h.id::text, h.date::date, h.content, h.county,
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
        h.county, h.image_url, h.image_url2, h.image_url3,
        h.listing_url, h.created_at, 'homes1'::text,
        NULL::double precision, NULL::double precision
      FROM homes1 h
      WHERE h.image_url IS NOT NULL AND h.date::date = p_date
        AND (p_city IS NULL OR h.county ILIKE p_city)
        AND (p_state IS NULL OR (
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
          END = p_state
        ))
      OFFSET v_offset LIMIT 1;
      RETURN;
    END IF;
  END IF;

  -- 2. Try state tables dynamically (when p_state is provided and matches a table name)
  IF p_state IS NOT NULL THEN
    v_state_upper := upper(p_state);
    SELECT EXISTS(
      SELECT 1 FROM information_schema.tables
      WHERE table_schema = 'public' AND table_name = v_state_upper
    ) INTO v_state_table_exists;

    IF v_state_table_exists THEN
      -- Verify the table has streetviewurl1 column
      SELECT EXISTS(
        SELECT 1 FROM information_schema.columns
        WHERE table_schema = 'public' AND table_name = v_state_upper
          AND column_name = 'streetviewurl1'
      ) INTO v_col_exists;

      IF v_col_exists THEN
        v_sql := format(
          'SELECT count(*) FROM %I WHERE %I IS NOT NULL',
          v_state_upper, 'streetviewurl1'
        );
        IF p_county_name IS NOT NULL THEN
          v_sql := v_sql || format(' AND %I ILIKE %L', 'County', p_county_name);
        END IF;
        IF p_city IS NOT NULL THEN
          v_sql := v_sql || format(' AND %I ILIKE %L', 'Inc_Muni', p_city);
        END IF;

        BEGIN
          EXECUTE v_sql INTO v_count;
        EXCEPTION WHEN others THEN
          v_count := 0;
        END;

        IF v_count > 0 THEN
          v_offset := floor(random() * v_count);
          v_sql := format(
            'SELECT %I::text, NULL::date, %I, %I, %I, %I, %I, %I, %I, NULL::text, %I, %L, %I, %I FROM %I WHERE %I IS NOT NULL',
            'OID_', 'Full_Address', 'County', 'State', 'County', 'Inc_Muni',
            'streetviewurl1', 'streetviewurl2', 'streetviewurl3',
            'DateUpdate', v_state_upper,
            'Latitude', 'Longitude', v_state_upper, 'streetviewurl1'
          );
          IF p_county_name IS NOT NULL THEN
            v_sql := v_sql || format(' AND %I ILIKE %L', 'County', p_county_name);
          END IF;
          IF p_city IS NOT NULL THEN
            v_sql := v_sql || format(' AND %I ILIKE %L', 'Inc_Muni', p_city);
          END IF;
          v_sql := v_sql || format(' OFFSET %s LIMIT 1', v_offset);

          BEGIN
            RETURN QUERY EXECUTE v_sql;
            RETURN;
          EXCEPTION WHEN others THEN
            -- Fall through to homes2/homes3/homes4
            RAISE NOTICE 'State table query failed: %', SQLERRM;
          END;
        END IF;
      END IF;
    END IF;
  END IF;

  -- 3. Try homes2
  SELECT count(*) INTO v_count FROM homes2 h2
  WHERE h2."streetviewurl1" IS NOT NULL
    AND (p_state IS NULL OR h2."State" = p_state)
    AND (p_county_name IS NULL OR h2."County" ILIKE p_county_name)
    AND (p_city IS NULL OR h2."Inc_Muni" ILIKE p_city);

  IF v_count > 0 THEN
    v_offset := floor(random() * v_count);
    RETURN QUERY
    SELECT h2.id::text, NULL::date,
      COALESCE(h2."Property_Type", 'Residential') || ' property at ' || COALESCE(h2."Full_Address", 'Unknown') ||
      '. Located in ' || COALESCE(h2."Inc_Muni", 'Unknown') || ', ' || COALESCE(h2."State", 'Unknown') || '.',
      COALESCE(h2."Inc_Muni", 'Unknown'), COALESCE(h2."State", 'US'), COALESCE(h2."County", 'Unknown'),
      h2."streetviewurl1", h2."streetviewurl2", h2."streetviewurl3",
      NULL::text, h2."DateUpdate", 'homes2'::text,
      h2."Latitude", h2."Longitude"
    FROM homes2 h2
    WHERE h2."streetviewurl1" IS NOT NULL
      AND (p_state IS NULL OR h2."State" = p_state)
      AND (p_county_name IS NULL OR h2."County" ILIKE p_county_name)
      AND (p_city IS NULL OR h2."Inc_Muni" ILIKE p_city)
    OFFSET v_offset LIMIT 1;
    RETURN;
  END IF;

  -- 4. Try homes3
  SELECT count(*) INTO v_count FROM homes3 h3
  WHERE h3."streetviewurl1" IS NOT NULL
    AND (p_state IS NULL OR h3."State" = p_state)
    AND (p_county_name IS NULL OR h3."County" ILIKE p_county_name)
    AND (p_city IS NULL OR h3."Inc_Muni" ILIKE p_city);

  IF v_count > 0 THEN
    v_offset := floor(random() * v_count);
    RETURN QUERY
    SELECT h3.id::text, NULL::date,
      'Property at ' || COALESCE(h3."Full_Address", 'Unknown') ||
      '. Located in ' || COALESCE(h3."Inc_Muni", 'Unknown') || ', ' || COALESCE(h3."State", 'Unknown') || '.',
      COALESCE(h3."Inc_Muni", 'Unknown'), COALESCE(h3."State", 'US'), COALESCE(h3."County", 'Unknown'),
      h3."streetviewurl1", h3."streetviewurl2", h3."streetviewurl3",
      NULL::text, h3."DateUpdate", 'homes3'::text,
      h3."Latitude", h3."Longitude"
    FROM homes3 h3
    WHERE h3."streetviewurl1" IS NOT NULL
      AND (p_state IS NULL OR h3."State" = p_state)
      AND (p_county_name IS NULL OR h3."County" ILIKE p_county_name)
      AND (p_city IS NULL OR h3."Inc_Muni" ILIKE p_city)
    OFFSET v_offset LIMIT 1;
    RETURN;
  END IF;

  -- 5. Try homes4
  SELECT count(*) INTO v_count FROM homes4 h4
  WHERE h4."streetviewurl1" IS NOT NULL
    AND (p_state IS NULL OR COALESCE(h4."State", h4."STATE") = p_state)
    AND (p_county_name IS NULL OR h4."County" ILIKE p_county_name)
    AND (p_city IS NULL OR COALESCE(h4."Inc_Muni", h4."CITY") ILIKE p_city);

  IF v_count > 0 THEN
    v_offset := floor(random() * v_count);
    RETURN QUERY
    SELECT h4.id::text, NULL::date,
      'Property at ' || COALESCE(h4."Full_Address", 'Unknown') ||
      '. Located in ' || COALESCE(h4."Inc_Muni", h4."CITY") || ', ' || COALESCE(h4."State", h4."STATE") || '.',
      COALESCE(h4."Inc_Muni", h4."CITY"), COALESCE(h4."State", h4."STATE"), COALESCE(h4."County", 'Unknown'),
      h4."streetviewurl1", h4."streetviewurl2", h4."streetviewurl3",
      NULL::text, h4."DateUpdate", 'homes4'::text,
      h4."Latitude", h4."Longitude"
    FROM homes4 h4
    WHERE h4."streetviewurl1" IS NOT NULL
      AND (p_state IS NULL OR COALESCE(h4."State", h4."STATE") = p_state)
      AND (p_county_name IS NULL OR h4."County" ILIKE p_county_name)
      AND (p_city IS NULL OR COALESCE(h4."Inc_Muni", h4."CITY") ILIKE p_city)
    OFFSET v_offset LIMIT 1;
    RETURN;
  END IF;

  -- 6. Fallback: any home from any state table
  IF p_state IS NOT NULL THEN
    FOR v_rec IN
      SELECT table_name as tbl
      FROM information_schema.tables
      WHERE table_schema = 'public'
        AND table_name ~ '^[A-Z]{2}$'
        AND table_name NOT IN ('film')
        AND table_name <> v_state_upper
    LOOP
      SELECT EXISTS(
        SELECT 1 FROM information_schema.columns
        WHERE table_schema = 'public' AND table_name = v_rec.tbl
          AND column_name = 'streetviewurl1'
      ) INTO v_col_exists;

      IF v_col_exists THEN
        BEGIN
          EXECUTE format(
            'SELECT count(*) FROM %I WHERE %I IS NOT NULL',
            v_rec.tbl, 'streetviewurl1'
          ) INTO v_count;
          IF v_count > 0 THEN
            v_offset := floor(random() * v_count);
            RETURN QUERY EXECUTE format(
              'SELECT %I::text, NULL::date, %I, %I, %I, %I, %I, %I, %I, NULL::text, %I, %L, %I, %I FROM %I WHERE %I IS NOT NULL OFFSET %s LIMIT 1',
              'OID_', 'Full_Address', 'County', 'State', 'County', 'Inc_Muni',
              'streetviewurl1', 'streetviewurl2', 'streetviewurl3',
              'DateUpdate', v_rec.tbl,
              'Latitude', 'Longitude', v_rec.tbl, 'streetviewurl1', v_offset
            );
            RETURN;
          END IF;
        EXCEPTION WHEN others THEN
          RAISE NOTICE 'Fallback table % failed: %', v_rec.tbl, SQLERRM;
        END;
      END IF;
    END LOOP;
  END IF;
END;
$function$;


CREATE OR REPLACE FUNCTION public.search_homes(
  p_term text,
  p_limit integer DEFAULT 12
)
RETURNS TABLE(
  id text, date date, content text, county text,
  state text, county_name text,
  image_url text, image_url2 text, image_url3 text,
  listing_url text, created_at timestamp with time zone,
  source text
)
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_term text := lower(trim(p_term));
  v_col_exists boolean;
  v_rec record;
  v_sql text;
  v_remaining integer := p_limit;
BEGIN
  -- 1. Search homes1
  IF v_remaining > 0 THEN
    RETURN QUERY
    SELECT h.id::text, h.date, h.content, h.county,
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
      h.county, h.image_url, h.image_url2, h.image_url3, h.listing_url, h.created_at, 'homes1'::text
    FROM homes1 h
    WHERE h.image_url IS NOT NULL
      AND (lower(h.county) LIKE '%' || v_term || '%' OR lower(h.content) LIKE '%' || v_term || '%')
    LIMIT v_remaining;
    GET DIAGNOSTICS v_remaining = ROW_COUNT;
    v_remaining := p_limit - v_remaining;
  END IF;

  -- 2. Search homes2
  IF v_remaining > 0 THEN
    RETURN QUERY
    SELECT h2.id::text, NULL::date,
      COALESCE(h2."Property_Type", 'Residential') || ' property at ' || COALESCE(h2."Full_Address", 'Unknown') ||
      '. Located in ' || COALESCE(h2."Inc_Muni", 'Unknown') || ', ' || COALESCE(h2."State", 'Unknown') || '.',
      COALESCE(h2."Inc_Muni", 'Unknown'), COALESCE(h2."State", 'US'), COALESCE(h2."County", 'Unknown'),
      h2."streetviewurl1", h2."streetviewurl2", h2."streetviewurl3",
      NULL::text, h2."DateUpdate", 'homes2'::text
    FROM homes2 h2
    WHERE h2."streetviewurl1" IS NOT NULL
      AND (lower(COALESCE(h2."Inc_Muni", '')) LIKE '%' || v_term || '%' OR
           lower(COALESCE(h2."State", '')) LIKE '%' || v_term || '%' OR
           lower(COALESCE(h2."Full_Address", '')) LIKE '%' || v_term || '%' OR
           lower(COALESCE(h2."County", '')) LIKE '%' || v_term || '%')
    LIMIT v_remaining;
    GET DIAGNOSTICS v_remaining = ROW_COUNT;
    v_remaining := p_limit - v_remaining;
  END IF;

  -- 3. Search homes3
  IF v_remaining > 0 THEN
    RETURN QUERY
    SELECT h3.id::text, NULL::date,
      'Property at ' || COALESCE(h3."Full_Address", 'Unknown') ||
      '. Located in ' || COALESCE(h3."Inc_Muni", 'Unknown') || ', ' || COALESCE(h3."State", 'Unknown') || '.',
      COALESCE(h3."Inc_Muni", 'Unknown'), COALESCE(h3."State", 'US'), COALESCE(h3."County", 'Unknown'),
      h3."streetviewurl1", h3."streetviewurl2", h3."streetviewurl3",
      NULL::text, h3."DateUpdate", 'homes3'::text
    FROM homes3 h3
    WHERE h3."streetviewurl1" IS NOT NULL
      AND (lower(COALESCE(h3."Inc_Muni", '')) LIKE '%' || v_term || '%' OR
           lower(COALESCE(h3."State", '')) LIKE '%' || v_term || '%' OR
           lower(COALESCE(h3."Full_Address", '')) LIKE '%' || v_term || '%' OR
           lower(COALESCE(h3."County", '')) LIKE '%' || v_term || '%')
    LIMIT v_remaining;
    GET DIAGNOSTICS v_remaining = ROW_COUNT;
    v_remaining := p_limit - v_remaining;
  END IF;

  -- 4. Search homes4
  IF v_remaining > 0 THEN
    RETURN QUERY
    SELECT h4.id::text, NULL::date,
      'Property at ' || COALESCE(h4."Full_Address", 'Unknown') ||
      '. Located in ' || COALESCE(h4."Inc_Muni", h4."CITY") || ', ' || COALESCE(h4."State", h4."STATE") || '.',
      COALESCE(h4."Inc_Muni", h4."CITY"), COALESCE(h4."State", h4."STATE"), COALESCE(h4."County", 'Unknown'),
      h4."streetviewurl1", h4."streetviewurl2", h4."streetviewurl3",
      NULL::text, h4."DateUpdate", 'homes4'::text
    FROM homes4 h4
    WHERE h4."streetviewurl1" IS NOT NULL
      AND (lower(COALESCE(h4."Inc_Muni", '')) LIKE '%' || v_term || '%' OR
           lower(COALESCE(h4."CITY", '')) LIKE '%' || v_term || '%' OR
           lower(COALESCE(h4."State", '')) LIKE '%' || v_term || '%' OR
           lower(COALESCE(h4."STATE", '')) LIKE '%' || v_term || '%' OR
           lower(COALESCE(h4."Full_Address", '')) LIKE '%' || v_term || '%' OR
           lower(COALESCE(h4."County", '')) LIKE '%' || v_term || '%')
    LIMIT v_remaining;
    GET DIAGNOSTICS v_remaining = ROW_COUNT;
    v_remaining := p_limit - v_remaining;
  END IF;

  -- 5. Search ALL state-named tables dynamically
  IF v_remaining > 0 THEN
    FOR v_rec IN
      SELECT table_name as tbl
      FROM information_schema.tables
      WHERE table_schema = 'public'
        AND table_name ~ '^[A-Z]{2}$'
        AND table_name NOT IN ('film')
    LOOP
      EXIT WHEN v_remaining <= 0;

      SELECT EXISTS(
        SELECT 1 FROM information_schema.columns
        WHERE table_schema = 'public' AND table_name = v_rec.tbl
          AND column_name = 'streetviewurl1'
      ) INTO v_col_exists;

      IF v_col_exists THEN
        v_sql := format(
          'SELECT %I::text, NULL::date, %I, %I, %I, %I, %I, %I, %I, NULL::text, %I, %L
           FROM %I
           WHERE %I IS NOT NULL
             AND (lower(COALESCE(%I, %L)) LIKE %L OR lower(COALESCE(%I, %L)) LIKE %L OR
                  lower(COALESCE(%I, %L)) LIKE %L OR lower(COALESCE(%I, %L)) LIKE %L)
           LIMIT %s',
          'OID_', 'Full_Address', 'County', 'State', 'County', 'Inc_Muni',
          'streetviewurl1', 'streetviewurl2', 'streetviewurl3',
          'DateUpdate', v_rec.tbl,
          v_rec.tbl, 'streetviewurl1',
          'Inc_Muni', '', '%' || v_term || '%',
          'State', '', '%' || v_term || '%',
          'Full_Address', '', '%' || v_term || '%',
          'County', '', '%' || v_term || '%',
          v_remaining
        );
        BEGIN
          RETURN QUERY EXECUTE v_sql;
          GET DIAGNOSTICS v_remaining = ROW_COUNT;
          v_remaining := p_limit - (p_limit - v_remaining) - v_remaining;
        EXCEPTION WHEN others THEN
          RAISE NOTICE 'Search table % failed: %', v_rec.tbl, SQLERRM;
        END;
      END IF;
    END LOOP;
  END IF;
END;
$function$;


CREATE OR REPLACE FUNCTION public.count_homes_for_location(
  p_state text DEFAULT NULL,
  p_county_name text DEFAULT NULL,
  p_city text DEFAULT NULL
)
RETURNS TABLE(source text, total_count bigint)
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  RETURN QUERY
  SELECT 'all'::text, COALESCE(sum(listing_count), 0)::bigint
  FROM locations_cache
  WHERE (p_state IS NULL OR state = p_state)
    AND (p_county_name IS NULL OR county_name = p_county_name)
    AND (p_city IS NULL OR city ILIKE p_city);
END;
$function$;
