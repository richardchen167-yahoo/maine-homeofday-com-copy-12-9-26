/*
# Dynamic State Table Support for All 50 States

## Problem
The refresh_locations_cache, get_random_home, and search_homes functions
had hardcoded INSERT/SELECT statements for only 22 specific state tables
(AL, AR, AZ, DE, GA, IA, ID, IL, IN, KS, KY, LA, MA, MD, ME, MO, MT, NC,
ND, NE, NJ, NM). When a new state table is uploaded (e.g. "OH" for Ohio),
nothing would pick it up — the functions needed manual code changes.

## Solution
Rewrite all three functions to dynamically discover any 2-letter state
table at runtime by querying information_schema. This means:
- When you upload a table named "OH", it's automatically included in
  location counts, random home selection, and search results.
- No code changes needed when adding new states.

## Changes

### 1. refresh_locations_cache()
- Replaced 22 hardcoded INSERT blocks for state tables with a single
  dynamic loop that discovers all 2-letter uppercase table names in the
  public schema and inserts their data into locations_cache.
- The homes1/homes2/homes3/homes4 blocks remain unchanged.

### 2. get_random_home()
- Replaced the hardcoded state-table section with dynamic SQL that:
  a) Discovers all 2-letter state tables
  b) For each table matching the requested p_state, counts matching rows
  c) Returns a random row from any matching table
- The homes1 section remains unchanged.

### 3. search_homes()
- Added a dynamic loop that searches all 2-letter state tables for the
  search term, in addition to the existing homes1-4 queries.

## Important Notes
1. All state tables must have these columns: "State", "County",
   "Inc_Muni", "Latitude", "Longitude", "streetview1", "streetview2",
   "streetview3", "Full_Address", "DateUpdate", "id"
2. State tables are identified by matching ^[A-Z]{2}$ in information_schema
3. The functions are SECURITY DEFINER so they can access all tables
   regardless of RLS
4. No data is lost — only function definitions change
*/

-- ─── 1. refresh_locations_cache (dynamic) ───────────────────────────────────

CREATE OR REPLACE FUNCTION public.refresh_locations_cache()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_state_code text;
  v_table_name text;
  v_sql text;
BEGIN
  DELETE FROM locations_cache;

  -- homes1 (curated city data)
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

  -- homes2
  INSERT INTO locations_cache (state, county_name, city, listing_count)
  SELECT COALESCE(h2."State", 'AK'), COALESCE(h2."County", 'Unknown'), COALESCE(h2."Inc_Muni", 'Unknown'), count(*)::bigint
  FROM homes2 h2 WHERE h2."streetviewurl1" IS NOT NULL
  GROUP BY 1, 2, 3
  ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count;

  -- homes3
  INSERT INTO locations_cache (state, county_name, city, listing_count)
  SELECT COALESCE(h3."State", 'UT'), COALESCE(h3."County", 'Unknown'), COALESCE(h3."Inc_Muni", 'Unknown'), count(*)::bigint
  FROM homes3 h3 WHERE h3."streetviewurl1" IS NOT NULL
  GROUP BY 1, 2, 3
  ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count;

  -- homes4
  INSERT INTO locations_cache (state, county_name, city, listing_count)
  SELECT
    COALESCE(h4."STATE", h4."State", 'US'),
    COALESCE(h4."County", 'Unknown'),
    COALESCE(h4."CITY", h4."Inc_Muni", 'Unknown'),
    count(*)::bigint
  FROM homes4 h4 WHERE h4."streetviewurl1" IS NOT NULL
  GROUP BY 1, 2, 3
  ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count;

  -- ─── Dynamic state tables (all 2-letter uppercase table names) ──────────
  -- Instead of hardcoding each state, discover them at runtime
  FOR v_table_name IN
    SELECT table_name FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name ~ '^[A-Z]{2}$'
    ORDER BY table_name
  LOOP
    v_state_code := v_table_name;
    v_sql := format(
      'INSERT INTO locations_cache (state, county_name, city, listing_count)
       SELECT COALESCE(t."State", %L), COALESCE(t."County", ''Unknown''), COALESCE(t."Inc_Muni", ''Unknown''), count(*)::bigint
       FROM %I t WHERE t."streetview1" IS NOT NULL
       GROUP BY 1, 2, 3
       ON CONFLICT (state, county_name, city) DO UPDATE SET listing_count = locations_cache.listing_count + EXCLUDED.listing_count',
      v_state_code, v_table_name
    );
    EXECUTE v_sql;
  END LOOP;
END;
$function$;


-- ─── 2. get_random_home (dynamic state table support) ────────────────────────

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
  -- Discover all 2-letter state tables and query the matching one(s)
  FOR v_table_name IN
    SELECT table_name FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name ~ '^[A-Z]{2}$'
    ORDER BY table_name
  LOOP
    -- If p_state is specified, only query the matching state table
    IF p_state IS NOT NULL AND v_table_name != UPPER(p_state) THEN
      CONTINUE;
    END IF;

    v_sql := format(
      'SELECT count(*) FROM %I t WHERE t."streetview1" IS NOT NULL
       AND (CAST(%L AS text) IS NULL OR t."County" = %L)
       AND (CAST(%L AS text) IS NULL OR t."Inc_Muni" ILIKE %L)',
      v_table_name, p_county_name, p_county_name, p_city, p_city
    );
    EXECUTE v_sql INTO v_count;
    v_total_count := v_total_count + COALESCE(v_count, 0);
  END LOOP;

  IF v_total_count = 0 THEN
    -- Fallback: return any home from any source
    RETURN QUERY
    SELECT h.id::text, h.date::date, h.content, h.county, 'US'::text, h.county,
      h.image_url, h.image_url2, h.image_url3, h.listing_url, h.created_at,
      'homes1'::text, NULL::double precision, NULL::double precision
    FROM homes1 h
    WHERE h.image_url IS NOT NULL
    ORDER BY random() LIMIT 1;
    RETURN;
  END IF;

  -- Pick a random row across all matching state tables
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
       AND (CAST(%L AS text) IS NULL OR t."County" = %L)
       AND (CAST(%L AS text) IS NULL OR t."Inc_Muni" ILIKE %L)',
      v_table_name, p_county_name, p_county_name, p_city, p_city
    );
    EXECUTE v_sql INTO v_count;

    v_accumulated := v_accumulated + COALESCE(v_count, 0);
    IF v_accumulated > v_pick THEN
      v_offset := v_pick - (v_accumulated - COALESCE(v_count, 0));
      IF v_offset < 0 THEN v_offset := 0; END IF;

      v_sql := format(
        'SELECT t."id"::text, NULL::date,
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
        AND (CAST(%L AS text) IS NULL OR t."County" = %L)
        AND (CAST(%L AS text) IS NULL OR t."Inc_Muni" ILIKE %L)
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


-- ─── 3. search_homes (dynamic state table support) ──────────────────────────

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
      'SELECT t."id"::text, NULL::date,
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
