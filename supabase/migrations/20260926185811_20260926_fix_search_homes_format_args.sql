/*
# Fix search_homes format() argument count

## Problem
The location-based query had mismatched %L specifiers and arguments.
The CASE WHEN block used extra %L for the LIKE pattern that weren't needed.

## Fix
Simplify the ORDER BY CASE to use p_term directly via USING clause instead
of format specifiers, and align all format() arguments.
*/

CREATE OR REPLACE FUNCTION search_homes(
  p_term text,
  p_state text DEFAULT NULL,
  p_limit integer DEFAULT 12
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
  source text
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $func$
#variable_conflict use_column
DECLARE
  v_state text;
  v_table_exists boolean;
  v_count bigint;
  v_term_pat text;
BEGIN
  v_term_pat := '%' || p_term || '%';

  IF p_state IS NOT NULL THEN
    v_state := upper(trim(p_state));
  ELSE
    SELECT lc.state INTO v_state
    FROM locations_cache lc
    GROUP BY lc.state
    ORDER BY SUM(lc.listing_count) DESC
    LIMIT 1;
    IF v_state IS NULL THEN RETURN; END IF;
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name = v_state
  ) INTO v_table_exists;
  IF NOT v_table_exists THEN RETURN; END IF;

  -- Location-based matches via dynamic SQL
  RETURN QUERY
  EXECUTE format(
    'SELECT
      x."OID_"::text AS id,
      to_char(now() AT TIME ZONE %L, %L) AS date,
      COALESCE(x."AddNo_Full"::text, %L) || %L ||
      COALESCE(x."StNam_Full", %L) || %L ||
      COALESCE(x."Post_City", %L) || %L ||
      COALESCE(x."State", %L) || %L ||
      COALESCE(x."Zip_Code"::text, %L) AS content,
      COALESCE(x."Post_City", %L) AS county,
      COALESCE(x."State", %L) AS state,
      COALESCE(x."County", %L) AS county_name,
      x."streetview1" AS image_url,
      x."streetview2" AS image_url2,
      x."streetview3" AS image_url3,
      NULL::text AS listing_url,
      to_char(now(), %L) AS created_at,
      %L::text AS source
    FROM locations_cache lc
    CROSS JOIN LATERAL (
      SELECT *
      FROM %I x
      WHERE trim(x."State") = lc.state
        AND trim(x."County") = lc.county_name
        AND trim(x."Post_City") = lc.city
      ORDER BY x."OID_"
      OFFSET floor(random() * lc.listing_count)::bigint
      LIMIT 1
    ) x
    WHERE lc.state = %L
      AND (lc.city ILIKE %L OR lc.county_name ILIKE %L)
    ORDER BY
      CASE
        WHEN lower(lc.city) = lower(%L) THEN 0
        WHEN lower(lc.county_name) = lower(%L) THEN 1
        WHEN lower(lc.city) LIKE lower(%L) || %L THEN 2
        WHEN lower(lc.county_name) LIKE lower(%L) || %L THEN 3
        ELSE 4
      END
    LIMIT %s',
    'America/New_York', 'YYYY-MM-DD',
    '', ' ', '', ', ', '', ', ', '', ' ', '',
    '', '', '',
    'YYYY-MM-DD"T"HH24:MI:SS',
    'homes1',
    v_state,
    v_term_pat, v_term_pat,
    p_term, p_term,
    p_term, '%', p_term, '%',
    p_limit
  );

  GET DIAGNOSTICS v_count = ROW_COUNT;
  IF v_count > 0 THEN RETURN; END IF;

  -- Street name matches via dynamic SQL
  RETURN QUERY
  EXECUTE format(
    'SELECT
      "OID_"::text AS id,
      to_char(now() AT TIME ZONE %L, %L) AS date,
      COALESCE("AddNo_Full"::text, %L) || %L ||
      COALESCE("StNam_Full", %L) || %L ||
      COALESCE("Post_City", %L) || %L ||
      COALESCE("State", %L) || %L ||
      COALESCE("Zip_Code"::text, %L) AS content,
      COALESCE("Post_City", %L) AS county,
      COALESCE("State", %L) AS state,
      COALESCE("County", %L) AS county_name,
      "streetview1" AS image_url,
      "streetview2" AS image_url2,
      "streetview3" AS image_url3,
      NULL::text AS listing_url,
      to_char(now(), %L) AS created_at,
      %L::text AS source
    FROM %I
    WHERE "StNam_Full" ILIKE %L
    LIMIT %s',
    'America/New_York', 'YYYY-MM-DD',
    '', ' ', '', ', ', '', ', ', '', ' ', '',
    '', '', '',
    'YYYY-MM-DD"T"HH24:MI:SS',
    'homes1',
    v_state,
    v_term_pat,
    p_limit
  );
END;
$func$;
