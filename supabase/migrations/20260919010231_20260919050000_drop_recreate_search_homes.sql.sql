/*
# Fix search_homes: drop and recreate with date cast

## Problem
The existing search_homes function returns h.date (text) into a date
return column, causing a type mismatch. Previous CREATE OR REPLACE
didn't take effect because the function body was different.

## Fix
- DROP the existing function and recreate with h.date::date cast
- Keep the existing dynamic state table logic (v_remaining pattern)
- Fix the date cast in the homes1 query
*/

DROP FUNCTION IF EXISTS public.search_homes(text, integer);

CREATE OR REPLACE FUNCTION public.search_homes(
  p_term text, p_limit integer DEFAULT 12
)
RETURNS TABLE(
  id text, date date, content text, county text, state text,
  county_name text, image_url text, image_url2 text, image_url3 text,
  listing_url text, created_at timestamp with time zone, source text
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
  v_found integer;
BEGIN
  -- 1. Search homes1
  IF v_remaining > 0 THEN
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
      h.county, h.image_url, h.image_url2, h.image_url3, h.listing_url, h.created_at, 'homes1'::text
    FROM homes1 h
    WHERE h.image_url IS NOT NULL
    AND (lower(h.county) LIKE '%' || v_term || '%' OR lower(h.content) LIKE '%' || v_term || '%')
    LIMIT v_remaining;
    GET DIAGNOSTICS v_found = ROW_COUNT;
    v_remaining := v_remaining - v_found;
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
    GET DIAGNOSTICS v_found = ROW_COUNT;
    v_remaining := v_remaining - v_found;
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
    GET DIAGNOSTICS v_found = ROW_COUNT;
    v_remaining := v_remaining - v_found;
  END IF;

  -- 4. Search homes4
  IF v_remaining > 0 THEN
    RETURN QUERY
    SELECT h4.id::text, NULL::date,
      'Property at ' || COALESCE(h4."Full_Address", 'Unknown') ||
      '. Located in ' || COALESCE(h4."Inc_Muni", h4."CITY") || ', ' || COALESCE(h4."State", h4."STATE") || '.',
      COALESCE(h4."Inc_Muni", h4."CITY"),
      COALESCE(h4."State", h4."STATE"),
      COALESCE(h4."County", 'Unknown'),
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
    GET DIAGNOSTICS v_found = ROW_COUNT;
    v_remaining := v_remaining - v_found;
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
        AND column_name = 'streetview1'
      ) INTO v_col_exists;

      IF v_col_exists THEN
        v_sql := format(
          'SELECT t."OID_"::text, NULL::date,
            COALESCE(t."AddNo_Full", t."StNam_Full", ''Property in '' || COALESCE(t."Inc_Muni", ''Unknown''))::text,
            COALESCE(t."Inc_Muni", ''Unknown'')::text,
            COALESCE(t."State", %L)::text,
            COALESCE(t."County", ''Unknown'')::text,
            t."streetview1", t."streetview2", t."streetview3",
            NULL::text, NULL::timestamp with time zone, %L::text
          FROM %I t
          WHERE t."streetview1" IS NOT NULL
          AND (lower(COALESCE(t."Inc_Muni", '''')) LIKE ''%%'' || %L || ''%%'' OR
               lower(COALESCE(t."State", '''')) LIKE ''%%'' || %L || ''%%'' OR
               lower(COALESCE(t."County", '''')) LIKE ''%%'' || %L || ''%%'' OR
               lower(COALESCE(t."AddNo_Full", '''')) LIKE ''%%'' || %L || ''%%'' OR
               lower(COALESCE(t."StNam_Full", '''')) LIKE ''%%'' || %L || ''%%'')
          LIMIT %s',
          v_rec.tbl, v_rec.tbl,
          v_term, v_term, v_term, v_term, v_term,
          v_remaining
        );
        BEGIN
          RETURN QUERY EXECUTE v_sql;
          GET DIAGNOSTICS v_found = ROW_COUNT;
          v_remaining := v_remaining - v_found;
        EXCEPTION WHEN others THEN
          RAISE NOTICE 'Search table % failed: %', v_rec.tbl, SQLERRM;
        END;
      END IF;
    END LOOP;
  END IF;
END;
$function$;
