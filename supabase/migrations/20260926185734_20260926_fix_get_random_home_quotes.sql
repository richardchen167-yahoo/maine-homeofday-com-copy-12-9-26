/*
# Fix get_random_home quote escaping using %L format specifiers

## Problem
Inside format(), '' is interpreted as a single escaped quote, not two
literal quotes. This breaks COALESCE(col, '') in the generated SQL.

## Fix
Use %L format specifiers to inject empty strings and separators as
quoted literals, avoiding manual quote escaping entirely.
*/

CREATE OR REPLACE FUNCTION get_random_home(
  p_date text DEFAULT NULL,
  p_state text DEFAULT NULL,
  p_county_name text DEFAULT NULL,
  p_city text DEFAULT NULL
)
RETURNS TABLE (
  id text,
  date text,
  content text,
  county text,
  state text,
  county_name text,
  image_url text,
  image_url2 text,
  image_url3 text,
  listing_url text,
  created_at text,
  source text,
  latitude double precision,
  longitude double precision
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $func$
DECLARE
  v_state text;
  v_county text;
  v_city text;
  v_min_oid bigint;
  v_max_oid bigint;
  v_target_oid bigint;
  v_table_exists boolean;
  v_date text;
BEGIN
  v_date := COALESCE(p_date, to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD'));

  IF p_state IS NOT NULL THEN
    v_state := upper(trim(p_state));
  ELSE
    SELECT lc.state INTO v_state
    FROM locations_cache lc
    ORDER BY lc.listing_count * random() DESC
    LIMIT 1;
    IF v_state IS NULL THEN RETURN; END IF;
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name = v_state
  ) INTO v_table_exists;
  IF NOT v_table_exists THEN RETURN; END IF;

  IF p_county_name IS NULL OR p_city IS NULL THEN
    SELECT lc.county_name, lc.city INTO v_county, v_city
    FROM locations_cache lc
    WHERE lc.state = v_state
    ORDER BY lc.listing_count * random() DESC
    LIMIT 1;
    IF v_county IS NULL THEN RETURN; END IF;
  ELSE
    v_county := p_county_name;
    v_city := p_city;
  END IF;

  EXECUTE format(
    'SELECT MIN("OID_"), MAX("OID_") FROM %I WHERE trim("State") = %L AND trim("County") = %L AND trim("Post_City") = %L',
    v_state, v_state, v_county, v_city
  ) INTO v_min_oid, v_max_oid;

  IF v_min_oid IS NULL OR v_max_oid IS NULL THEN RETURN; END IF;

  v_target_oid := v_min_oid + floor(random() * (v_max_oid - v_min_oid + 1))::bigint;

  RETURN QUERY
  EXECUTE format(
    'SELECT
      "OID_"::text,
      %L,
      COALESCE("AddNo_Full"::text, %L) || %L ||
      COALESCE("StNam_Full", %L) || %L ||
      COALESCE("Post_City", %L) || %L ||
      COALESCE("State", %L) || %L ||
      COALESCE("Zip_Code"::text, %L),
      COALESCE("Post_City", %L),
      COALESCE("State", %L),
      COALESCE("County", %L),
      "streetview1",
      "streetview2",
      "streetview3",
      NULL::text,
      to_char(now(), %L),
      %L,
      "Latitude",
      "Longitude"
    FROM %I
    WHERE trim("State") = %L AND trim("County") = %L AND trim("Post_City") = %L AND "OID_" >= %s
    ORDER BY "OID_"
    LIMIT 1',
    v_date,
    '', ' ', '', ', ', '', ', ', '', ' ', '',
    '', '', '',
    'YYYY-MM-DD"T"HH24:MI:SS',
    'homes1',
    v_state,
    v_state, v_county, v_city, v_target_oid
  );
END;
$func$;
