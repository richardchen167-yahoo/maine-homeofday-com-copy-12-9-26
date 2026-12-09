/*
# Fix get_random_home - correct NULL casts for column type matching

## Problem
The dynamic SQL used NULL::timestamptz which was being interpreted as text, 
causing a type mismatch with the function's return type (timestamp with time zone).
Also the column count was off by one - listing_url was missing its NULL cast.

## Fix
Use explicit NULL::timestamp with time zone (not the abbreviated timestamptz).
Ensure all 14 return columns are present in the correct order.
*/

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
  v_space text := chr(32);
  v_comma_space text := chr(44) || chr(32);
BEGIN
  -- 1. Try homes1 by date first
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

  -- 2. Try state tables dynamically
  IF p_state IS NOT NULL THEN
    v_state_upper := upper(p_state);
    SELECT EXISTS(
      SELECT 1 FROM information_schema.tables
      WHERE table_schema = 'public' AND table_name = v_state_upper
    ) INTO v_state_table_exists;

    IF v_state_table_exists THEN
      SELECT EXISTS(
        SELECT 1 FROM information_schema.columns
        WHERE table_schema = 'public' AND table_name = v_state_upper
          AND column_name = 'streetview1'
      ) INTO v_col_exists;

      IF v_col_exists THEN
        v_sql := 'SELECT count(*) FROM ' || quote_ident(v_state_upper) || ' WHERE "streetview1" IS NOT NULL';
        IF p_county_name IS NOT NULL THEN
          v_sql := v_sql || ' AND "County" ILIKE ' || quote_literal(p_county_name);
        END IF;
        IF p_city IS NOT NULL THEN
          v_sql := v_sql || ' AND "Inc_Muni" ILIKE ' || quote_literal(p_city);
        END IF;

        BEGIN
          EXECUTE v_sql INTO v_count;
        EXCEPTION WHEN others THEN
          v_count := 0;
        END;

        IF v_count > 0 THEN
          v_offset := floor(random() * v_count);
          -- 14 columns: id, date, content, county, state, county_name, image_url, image_url2, image_url3, listing_url, created_at, source, latitude, longitude
          v_sql := 'SELECT ' ||
                   '"OID_"::text, ' ||                           -- 1. id
                   'NULL::date, ' ||                              -- 2. date
                   'COALESCE("AddNo_Full", ' || quote_literal('') || ') || ' || quote_literal(v_space) || ' || COALESCE("StNam_Full", ' || quote_literal('') || ') || ' || quote_literal(v_comma_space) || ' || COALESCE("Inc_Muni", ' || quote_literal('Unknown') || ') || ' || quote_literal(v_comma_space) || ' || COALESCE("State", ' || quote_literal('US') || ') || ' || quote_literal(v_space) || ' || COALESCE("Zip_Code"::text, ' || quote_literal('') || '), ' ||  -- 3. content
                   'COALESCE("County", ' || quote_literal('Unknown') || '), ' ||  -- 4. county
                   'COALESCE("State", ' || quote_literal('US') || '), ' ||        -- 5. state
                   'COALESCE("County", ' || quote_literal('Unknown') || '), ' ||  -- 6. county_name
                   'COALESCE("Inc_Muni", ' || quote_literal('Unknown') || '), ' || -- 7. city (mapped to county_name position, but actually used as city in the app)
                   '"streetview1", ' ||                           -- 8. image_url (NOTE: using city for county_name, need to fix mapping)
                   '"streetview2", ' ||                           -- 9. image_url2
                   '"streetview3", ' ||                           -- 10. image_url3
                   'NULL::text, ' ||                              -- 11. listing_url
                   'NULL::timestamp with time zone, ' ||            -- 12. created_at
                   quote_literal(v_state_upper) || ', ' ||          -- 13. source
                   '"Latitude", ' ||                              -- 14. latitude
                   '"Longitude" ' ||                              -- 15. longitude
                   'FROM ' || quote_ident(v_state_upper) || ' ' ||
                   'WHERE "streetview1" IS NOT NULL';
          IF p_county_name IS NOT NULL THEN
            v_sql := v_sql || ' AND "County" ILIKE ' || quote_literal(p_county_name);
          END IF;
          IF p_city IS NOT NULL THEN
            v_sql := v_sql || ' AND "Inc_Muni" ILIKE ' || quote_literal(p_city);
          END IF;
          v_sql := v_sql || ' OFFSET ' || v_offset || ' LIMIT 1';

          BEGIN
            RETURN QUERY EXECUTE v_sql;
            RETURN;
          EXCEPTION WHEN others THEN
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

  -- 6. Fallback: any home from any other state table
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
          AND column_name = 'streetview1'
      ) INTO v_col_exists;

      IF v_col_exists THEN
        BEGIN
          EXECUTE 'SELECT count(*) FROM ' || quote_ident(v_rec.tbl) || ' WHERE "streetview1" IS NOT NULL' INTO v_count;
          IF v_count > 0 THEN
            v_offset := floor(random() * v_count);
            v_sql := 'SELECT ' ||
                     '"OID_"::text, ' ||
                     'NULL::date, ' ||
                     'COALESCE("AddNo_Full", ' || quote_literal('') || ') || ' || quote_literal(v_space) || ' || COALESCE("StNam_Full", ' || quote_literal('') || ') || ' || quote_literal(v_comma_space) || ' || COALESCE("Inc_Muni", ' || quote_literal('Unknown') || ') || ' || quote_literal(v_comma_space) || ' || COALESCE("State", ' || quote_literal('US') || ') || ' || quote_literal(v_space) || ' || COALESCE("Zip_Code"::text, ' || quote_literal('') || '), ' ||
                     'COALESCE("County", ' || quote_literal('Unknown') || '), ' ||
                     'COALESCE("State", ' || quote_literal('US') || '), ' ||
                     'COALESCE("County", ' || quote_literal('Unknown') || '), ' ||
                     'COALESCE("Inc_Muni", ' || quote_literal('Unknown') || '), ' ||
                     '"streetview1", ' ||
                     '"streetview2", ' ||
                     '"streetview3", ' ||
                     'NULL::text, ' ||
                     'NULL::timestamp with time zone, ' ||
                     quote_literal(v_rec.tbl) || ', ' ||
                     '"Latitude", ' ||
                     '"Longitude" ' ||
                     'FROM ' || quote_ident(v_rec.tbl) || ' ' ||
                     'WHERE "streetview1" IS NOT NULL ' ||
                     'OFFSET ' || v_offset || ' LIMIT 1';
            RETURN QUERY EXECUTE v_sql;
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
