/*
# Fix search_homes using dollar-quoted format strings

## Problem
format() processes '' as a single escaped quote, not an empty string.
This breaks all COALESCE(col, '') calls in the generated SQL.

## Fix
Use dollar-quoting ($sql$...$sql$) for the format string argument.
Inside dollar quotes, '' is preserved as two literal single quotes,
which is valid SQL for an empty string. format() still processes %I.
$1, $2 etc. are left intact for EXECUTE ... USING.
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
  v_date text;
  v_ts text;
BEGIN
  v_term_pat := '%' || p_term || '%';
  v_date := to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD');
  v_ts := to_char(now(), 'YYYY-MM-DD"T"HH24:MI:SS');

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
    $sql$SELECT
      x."OID_"::text,
      $1,
      COALESCE(x."AddNo_Full"::text, '') || ' ' ||
      COALESCE(x."StNam_Full", '') || ', ' ||
      COALESCE(x."Post_City", '') || ', ' ||
      COALESCE(x."State", '') || ' ' ||
      COALESCE(x."Zip_Code"::text, ''),
      COALESCE(x."Post_City", ''),
      COALESCE(x."State", ''),
      COALESCE(x."County", ''),
      x."streetview1",
      x."streetview2",
      x."streetview3",
      NULL::text,
      $2,
      $3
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
    WHERE lc.state = $4
      AND (lc.city ILIKE $5 OR lc.county_name ILIKE $5)
    ORDER BY
      CASE
        WHEN lower(lc.city) = lower($6) THEN 0
        WHEN lower(lc.county_name) = lower($6) THEN 1
        WHEN lower(lc.city) LIKE lower($6) || '%' THEN 2
        WHEN lower(lc.county_name) LIKE lower($6) || '%' THEN 3
        ELSE 4
      END
    LIMIT $7$sql$,
    v_state
  ) USING v_date, v_ts, 'homes1', v_state, v_term_pat, p_term, p_limit;

  GET DIAGNOSTICS v_count = ROW_COUNT;
  IF v_count > 0 THEN RETURN; END IF;

  -- Street name matches via dynamic SQL
  RETURN QUERY
  EXECUTE format(
    $sql$SELECT
      "OID_"::text,
      $1,
      COALESCE("AddNo_Full"::text, '') || ' ' ||
      COALESCE("StNam_Full", '') || ', ' ||
      COALESCE("Post_City", '') || ', ' ||
      COALESCE("State", '') || ' ' ||
      COALESCE("Zip_Code"::text, ''),
      COALESCE("Post_City", ''),
      COALESCE("State", ''),
      COALESCE("County", ''),
      "streetview1",
      "streetview2",
      "streetview3",
      NULL::text,
      $2,
      $3
    FROM %I
    WHERE "StNam_Full" ILIKE $4
    LIMIT $5$sql$,
    v_state
  ) USING v_date, v_ts, 'homes1', v_term_pat, p_limit;
END;
$func$;
