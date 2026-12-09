/*
# Fix state table id column

## Problem
The get_random_home and search_homes functions referenced t."id" but state
tables use "OID_" as their identifier column, not "id".

## Fix
- Changed all t."id" references to t."OID_"::text in the dynamic state
  table portions of get_random_home and search_homes.
- Also fixed NULL parameter handling in get_random_home: when p_county_name
  or p_city is NULL, the WHERE clause should use IS NULL checks rather
  than = NULL (which always returns NULL/false in SQL).
*/

CREATE OR REPLACE FUNCTION public.get_random_home(
  p_date date DEFAULT NULL::date,
  p_state text DEFAULT NULL::text,
  p_county_name text DEFAULT NULL::text,
  p_city text DEFAULT NULL::text
)
RETURNS TABLE(
  id text, date date, content text, county text, state text,
  county_name text, image_url text, image_url2 text, image_url3 text,
  listing_url text, created_at timestamp with time zone, source text,
  latitude double precision, longitude double precision
)
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_count bigint;
  v_offset bigint;
  v_table_name text;
  v_sql text;
  v_total_count bigint := 0;
  v_accumulated bigint := 0;
  v_pick bigint;
BEGIN
  -- ─── homes1 by date ──────────────────────────────────────────────────────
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
        h.county, h.image_url, h.image_url2, h.image_url3, h.listing_url,
        h.created_at, 'homes1'::text,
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
      LIMIT 1 OFFSET v_offset;
      RETURN;
    END IF;
  END IF;

  -- ─── Dynamic state tables ─────────────────────────────────────────────────
  FOR v_table_name IN
    SELECT table_name FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name ~ '^[A-Z]{2}$'
    ORDER BY table_name
  LOOP
    IF p_state IS NOT NULL AND v_table_name != UPPER(p_state) THEN
      CONTINUE;
    END IF;

    v_sql := format(
      'SELECT count(*) FROM %I t WHERE t."streetview1" IS NOT NULL
       AND (%L IS NULL OR t."County" = %L)
       AND (%L IS NULL OR t."Inc_Muni" ILIKE %L)',
      v_table_name, p_county_name, p_county_name, p_city, p_city
    );
    EXECUTE v_sql INTO v_count;
    v_total_count := v_total_count + COALESCE(v_count, 0);
  END LOOP;

  IF v_total_count = 0 THEN
    RETURN QUERY
    SELECT h.id::text, h.date::date, h.content, h.county, 'US'::text, h.county,
      h.image_url, h.image_url2, h.image_url3, h.listing_url, h.created_at,
      'homes1'::text, NULL::double precision, NULL::double precision
    FROM homes1 h
    WHERE h.image_url IS NOT NULL
    ORDER BY random() LIMIT 1;
    RETURN;
  END IF;

  v_pick := floor(random() * v_total_count);
  v_accumulated := 0;

  FOR v_table_name IN
    SELECT table_name FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name ~ '^[A-Z]{2}$'
    ORDER BY table_name
  LOOP
    IF p_state IS NOT NULL AND v_table_name != UPPER(p_state) THEN
      CONTINUE;
    END IF;

    v_sql := format(
      'SELECT count(*) FROM %I t WHERE t."streetview1" IS NOT NULL
       AND (%L IS NULL OR t."County" = %L)
       AND (%L IS NULL OR t."Inc_Muni" ILIKE %L)',
      v_table_name, p_county_name, p_county_name, p_city, p_city
    );
    EXECUTE v_sql INTO v_count;

    v_accumulated := v_accumulated + COALESCE(v_count, 0);
    IF v_accumulated > v_pick THEN
      v_offset := v_pick - (v_accumulated - COALESCE(v_count, 0));
      IF v_offset < 0 THEN v_offset := 0; END IF;

      v_sql := format(
        'SELECT t."OID_"::text, NULL::date,
          COALESCE(t."Full_Address", t."StNam_Full", ''Property in '' || COALESCE(t."Inc_Muni", ''Unknown'')),
          COALESCE(t."Inc_Muni", ''Unknown'')::text,
          COALESCE(t."State", %L)::text,
          COALESCE(t."County", ''Unknown'')::text,
          t."streetview1", t."streetview2", t."streetview3",
          NULL::text, t."DateUpdate"::timestamp with time zone,
          %L::text,
          t."Latitude"::double precision, t."Longitude"::double precision
        FROM %I t
        WHERE t."streetview1" IS NOT NULL
        AND (%L IS NULL OR t."County" = %L)
        AND (%L IS NULL OR t."Inc_Muni" ILIKE %L)
        LIMIT 1 OFFSET %s',
        v_table_name, v_table_name, v_table_name,
        p_county_name, p_county_name, p_city, p_city, v_offset
      );
      RETURN QUERY EXECUTE v_sql;
      RETURN;
    END IF;
  END LOOP;
END;
$function$;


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
  v_table_name text;
  v_sql text;
BEGIN
  -- homes1
  RETURN QUERY SELECT h.id::text, h.date, h.content, h.county,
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
  LIMIT p_limit;

  -- homes2
  RETURN QUERY SELECT h2.id::text, NULL::date,
    COALESCE(h2."Property_Type", 'Residential') || ' property at ' || COALESCE(h2."Full_Address", 'Unknown') ||
    '. Located in ' || COALESCE(h2."Inc_Muni", 'Unknown') || ', ' || COALESCE(h2."State", 'Unknown') || '.',
    COALESCE(h2."Inc_Muni", 'Unknown'), COALESCE(h2."State", 'Unknown'), COALESCE(h2."County", 'Unknown'),
    h2."streetviewurl1", h2."streetviewurl2", h2."streetviewurl3", NULL::text, h2."DateUpdate", 'homes2'::text
  FROM homes2 h2
  WHERE h2."streetviewurl1" IS NOT NULL
  AND (lower(COALESCE(h2."Inc_Muni", '')) LIKE '%' || v_term || '%' OR
       lower(COALESCE(h2."State", '')) LIKE '%' || v_term || '%' OR
       lower(COALESCE(h2."Full_Address", '')) LIKE '%' || v_term || '%' OR
       lower(COALESCE(h2."County", '')) LIKE '%' || v_term || '%')
  LIMIT p_limit;

  -- homes3
  RETURN QUERY SELECT h3.id::text, NULL::date,
    'Property at ' || COALESCE(h3."Full_Address", 'Unknown') ||
    '. Located in ' || COALESCE(h3."Inc_Muni", 'Unknown') || ', ' || COALESCE(h3."State", 'Unknown') || '.',
    COALESCE(h3."Inc_Muni", 'Unknown'), COALESCE(h3."State", 'Unknown'), COALESCE(h3."County", 'Unknown'),
    h3."streetviewurl1", h3."streetviewurl2", h3."streetviewurl3", NULL::text, h3."DateUpdate", 'homes3'::text
  FROM homes3 h3
  WHERE h3."streetviewurl1" IS NOT NULL
  AND (lower(COALESCE(h3."Inc_Muni", '')) LIKE '%' || v_term || '%' OR
       lower(COALESCE(h3."State", '')) LIKE '%' || v_term || '%' OR
       lower(COALESCE(h3."Full_Address", '')) LIKE '%' || v_term || '%' OR
       lower(COALESCE(h3."County", '')) LIKE '%' || v_term || '%')
  LIMIT p_limit;

  -- homes4
  RETURN QUERY SELECT h4.id::text, NULL::date,
    'Property at ' || COALESCE(h4."Full_Address", 'Unknown') ||
    '. Located in ' || COALESCE(h4."Inc_Muni", h4."CITY") || ', ' || COALESCE(h4."State", h4."STATE") || '.',
    COALESCE(h4."Inc_Muni", h4."CITY"),
    COALESCE(h4."State", h4."STATE"),
    COALESCE(h4."County", 'Unknown'),
    h4."streetviewurl1", h4."streetviewurl2", h4."streetviewurl3", NULL::text, h4."DateUpdate", 'homes4'::text
  FROM homes4 h4
  WHERE h4."streetviewurl1" IS NOT NULL
  AND (lower(COALESCE(h4."Inc_Muni", '')) LIKE '%' || v_term || '%' OR
       lower(COALESCE(h4."CITY", '')) LIKE '%' || v_term || '%' OR
       lower(COALESCE(h4."State", '')) LIKE '%' || v_term || '%' OR
       lower(COALESCE(h4."STATE", '')) LIKE '%' || v_term || '%' OR
       lower(COALESCE(h4."Full_Address", '')) LIKE '%' || v_term || '%' OR
       lower(COALESCE(h4."County", '')) LIKE '%' || v_term || '%')
  LIMIT p_limit;

  -- ─── Dynamic state tables ─────────────────────────────────────────────────
  FOR v_table_name IN
    SELECT table_name FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name ~ '^[A-Z]{2}$'
    ORDER BY table_name
  LOOP
    v_sql := format(
      'SELECT t."OID_"::text, NULL::date,
        COALESCE(t."Full_Address", t."StNam_Full", ''Property in '' || COALESCE(t."Inc_Muni", ''Unknown''))::text,
        COALESCE(t."Inc_Muni", ''Unknown'')::text,
        COALESCE(t."State", %L)::text,
        COALESCE(t."County", ''Unknown'')::text,
        t."streetview1", t."streetview2", t."streetview3",
        NULL::text, t."DateUpdate"::timestamp with time zone,
        %L::text
      FROM %I t
      WHERE t."streetview1" IS NOT NULL
      AND (lower(COALESCE(t."Inc_Muni", '''')) LIKE ''%%'' || %L || ''%%'' OR
           lower(COALESCE(t."State", '''')) LIKE ''%%'' || %L || ''%%'' OR
           lower(COALESCE(t."County", '''')) LIKE ''%%'' || %L || ''%%'' OR
           lower(COALESCE(t."Full_Address", '''')) LIKE ''%%'' || %L || ''%%'' OR
           lower(COALESCE(t."StNam_Full", '''')) LIKE ''%%'' || %L || ''%%'')
      LIMIT %s',
      v_table_name, v_table_name, v_table_name,
      v_term, v_term, v_term, v_term, v_term, p_limit
    );
    RETURN QUERY EXECUTE v_sql;
  END LOOP;
END;
$function$;
