/*
# Debug get_random_home - raise exceptions instead of swallowing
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
  v_space text := chr(32);
  v_comma_space text := chr(44) || chr(32);
BEGIN
  -- Skip homes1 date check for now, go straight to state tables

  IF p_state IS NOT NULL THEN
    v_state_upper := upper(p_state);
    SELECT EXISTS(
      SELECT 1 FROM information_schema.tables
      WHERE table_schema = 'public' AND table_name = v_state_upper
    ) INTO v_state_table_exists;

    IF NOT v_state_table_exists THEN
      RAISE EXCEPTION 'Table % does not exist', v_state_upper;
    END IF;

    SELECT EXISTS(
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = v_state_upper
        AND column_name = 'streetview1'
    ) INTO v_col_exists;

    IF NOT v_col_exists THEN
      RAISE EXCEPTION 'Table % has no streetview1 column', v_state_upper;
    END IF;

    v_sql := 'SELECT count(*) FROM ' || quote_ident(v_state_upper) || ' WHERE "streetview1" IS NOT NULL';
    EXECUTE v_sql INTO v_count;

    IF v_count = 0 THEN
      RAISE EXCEPTION 'Table % has 0 records with streetview1', v_state_upper;
    END IF;

    v_offset := floor(random() * v_count);

    v_sql := 'SELECT "OID_"::text, NULL::date, ' ||
             'COALESCE("AddNo_Full", ' || quote_literal('') || ') || ' || quote_literal(v_space) || ' || COALESCE("StNam_Full", ' || quote_literal('') || ') || ' || quote_literal(v_comma_space) || ' || COALESCE("Inc_Muni", ' || quote_literal('Unknown') || ') || ' || quote_literal(v_comma_space) || ' || COALESCE("State", ' || quote_literal('US') || ') || ' || quote_literal(v_space) || ' || COALESCE("Zip_Code"::text, ' || quote_literal('') || '), ' ||
             'COALESCE("County", ' || quote_literal('Unknown') || '), ' ||
             'COALESCE("State", ' || quote_literal('US') || '), ' ||
             'COALESCE("County", ' || quote_literal('Unknown') || '), ' ||
             'COALESCE("Inc_Muni", ' || quote_literal('Unknown') || '), ' ||
             '"streetview1", "streetview2", "streetview3", ' ||
             'NULL::text, NULL::timestamptz, ' ||
             quote_literal(v_state_upper) || ', ' ||
             '"Latitude", "Longitude" ' ||
             'FROM ' || quote_ident(v_state_upper) || ' ' ||
             'WHERE "streetview1" IS NOT NULL ' ||
             'OFFSET ' || v_offset || ' LIMIT 1';

    RAISE NOTICE 'SQL: %', v_sql;
    RETURN QUERY EXECUTE v_sql;
    RETURN;
  END IF;

  -- Fallback to homes1
  RETURN QUERY
  SELECT h.id::text, h.date::date, h.content, h.county, 'US'::text, h.county,
    h.image_url, h.image_url2, h.image_url3, h.listing_url, h.created_at, 'homes1'::text,
    NULL::double precision, NULL::double precision
  FROM homes1 h WHERE h.image_url IS NOT NULL
  ORDER BY random() LIMIT 1;
END;
$function$;
