/*
# Fix search_homes - handle Post_City fallback for CA table
*/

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
  v_city_col text;
  v_rec record;
  v_sql text;
  v_remaining integer := p_limit;
  v_found integer;
  v_space text := chr(32);
  v_comma_space text := chr(44) || chr(32);
  v_like_term text := '%' || v_term || '%';
BEGIN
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
      AND (lower(h.county) LIKE v_like_term OR lower(h.content) LIKE v_like_term)
    LIMIT v_remaining;
    GET DIAGNOSTICS v_found = ROW_COUNT;
    v_remaining := v_remaining - v_found;
  END IF;

  IF v_remaining > 0 THEN
    RETURN QUERY
    SELECT h2.id::text, NULL::date,
      COALESCE(h2."Property_Type", 'Residential') || ' property at ' || COALESCE(h2."Full_Address", 'Unknown') || '. Located in ' || COALESCE(h2."Inc_Muni", 'Unknown') || ', ' || COALESCE(h2."State", 'Unknown') || '.',
      COALESCE(h2."Inc_Muni", 'Unknown'), COALESCE(h2."State", 'US'), COALESCE(h2."County", 'Unknown'),
      h2."streetviewurl1", h2."streetviewurl2", h2."streetviewurl3",
      NULL::text, h2."DateUpdate"::timestamp with time zone, 'homes2'::text
    FROM homes2 h2
    WHERE h2."streetviewurl1" IS NOT NULL
      AND (lower(COALESCE(h2."Inc_Muni", '')) LIKE v_like_term OR lower(COALESCE(h2."State", '')) LIKE v_like_term OR lower(COALESCE(h2."Full_Address", '')) LIKE v_like_term OR lower(COALESCE(h2."County", '')) LIKE v_like_term)
    LIMIT v_remaining;
    GET DIAGNOSTICS v_found = ROW_COUNT;
    v_remaining := v_remaining - v_found;
  END IF;

  IF v_remaining > 0 THEN
    RETURN QUERY
    SELECT h3.id::text, NULL::date,
      'Property at ' || COALESCE(h3."Full_Address", 'Unknown') || '. Located in ' || COALESCE(h3."Inc_Muni", 'Unknown') || ', ' || COALESCE(h3."State", 'Unknown') || '.',
      COALESCE(h3."Inc_Muni", 'Unknown'), COALESCE(h3."State", 'US'), COALESCE(h3."County", 'Unknown'),
      h3."streetviewurl1", h3."streetviewurl2", h3."streetviewurl3",
      NULL::text, h3."DateUpdate"::timestamp with time zone, 'homes3'::text
    FROM homes3 h3
    WHERE h3."streetviewurl1" IS NOT NULL
      AND (lower(COALESCE(h3."Inc_Muni", '')) LIKE v_like_term OR lower(COALESCE(h3."State", '')) LIKE v_like_term OR lower(COALESCE(h3."Full_Address", '')) LIKE v_like_term OR lower(COALESCE(h3."County", '')) LIKE v_like_term)
    LIMIT v_remaining;
    GET DIAGNOSTICS v_found = ROW_COUNT;
    v_remaining := v_remaining - v_found;
  END IF;

  IF v_remaining > 0 THEN
    RETURN QUERY
    SELECT h4.id::text, NULL::date,
      'Property at ' || COALESCE(h4."Full_Address", 'Unknown') || '. Located in ' || COALESCE(h4."Inc_Muni", h4."CITY") || ', ' || COALESCE(h4."State", h4."STATE") || '.',
      COALESCE(h4."Inc_Muni", h4."CITY"), COALESCE(h4."State", h4."STATE"), COALESCE(h4."County", 'Unknown'),
      h4."streetviewurl1", h4."streetviewurl2", h4."streetviewurl3",
      NULL::text, h4."DateUpdate"::timestamp with time zone, 'homes4'::text
    FROM homes4 h4
    WHERE h4."streetviewurl1" IS NOT NULL
      AND (lower(COALESCE(h4."Inc_Muni", '')) LIKE v_like_term OR lower(COALESCE(h4."CITY", '')) LIKE v_like_term OR lower(COALESCE(h4."State", '')) LIKE v_like_term OR lower(COALESCE(h4."STATE", '')) LIKE v_like_term OR lower(COALESCE(h4."Full_Address", '')) LIKE v_like_term OR lower(COALESCE(h4."County", '')) LIKE v_like_term)
    LIMIT v_remaining;
    GET DIAGNOSTICS v_found = ROW_COUNT;
    v_remaining := v_remaining - v_found;
  END IF;

  IF v_remaining > 0 THEN
    FOR v_rec IN
      SELECT table_name as tbl
      FROM information_schema.tables
      WHERE table_schema = 'public'
        AND table_name ~ '^[A-Z]{2}$'
        AND table_name NOT IN ('film')
    LOOP
      EXIT WHEN v_remaining <= 0;
      SELECT EXISTS(SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = v_rec.tbl AND column_name = 'streetview1') INTO v_col_exists;
      IF v_col_exists THEN
        -- Detect city column
        v_city_col := 'Inc_Muni';
        SELECT EXISTS(SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = v_rec.tbl AND column_name = 'Inc_Muni') INTO v_col_exists;
        IF NOT v_col_exists THEN
          SELECT EXISTS(SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = v_rec.tbl AND column_name = 'Post_City') INTO v_col_exists;
          IF v_col_exists THEN v_city_col := 'Post_City'; ELSE v_city_col := 'County'; END IF;
        END IF;

        v_sql := 'SELECT "OID_"::text, NULL::date, COALESCE("AddNo_Full", ' || quote_literal('') || ') || ' || quote_literal(v_space) || ' || COALESCE("StNam_Full", ' || quote_literal('') || ') || ' || quote_literal(v_comma_space) || ' || COALESCE(' || quote_ident(v_city_col) || ', ' || quote_literal('Unknown') || ') || ' || quote_literal(v_comma_space) || ' || COALESCE("State", ' || quote_literal('US') || ') || ' || quote_literal(v_space) || ' || COALESCE("Zip_Code"::text, ' || quote_literal('') || '), COALESCE("County", ' || quote_literal('Unknown') || '), COALESCE("State", ' || quote_literal('US') || '), COALESCE("County", ' || quote_literal('Unknown') || '), "streetview1", "streetview2", "streetview3", NULL::text, NULL::timestamp with time zone, ' || quote_literal(v_rec.tbl) || ' FROM ' || quote_ident(v_rec.tbl) || ' WHERE "streetview1" IS NOT NULL AND (lower(COALESCE(' || quote_ident(v_city_col) || ', ' || quote_literal('') || ')) LIKE ' || quote_literal(v_like_term) || ' OR lower(COALESCE("State", ' || quote_literal('') || ')) LIKE ' || quote_literal(v_like_term) || ' OR lower(COALESCE("County", ' || quote_literal('') || ')) LIKE ' || quote_literal(v_like_term) || ' OR lower(COALESCE("StNam_Full", ' || quote_literal('') || ')) LIKE ' || quote_literal(v_like_term) || ') LIMIT ' || v_remaining;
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
