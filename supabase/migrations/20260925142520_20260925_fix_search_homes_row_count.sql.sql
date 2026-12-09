/*
# Fix search_homes ROW_COUNT check

## Problem
search_homes used FOUND_ROWS() which doesn't exist in PL/pgSQL.
Replace with GET DIAGNOSTICS ... = ROW_COUNT.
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
AS $$
DECLARE
  v_state text;
  v_table_exists boolean;
  v_count integer;
BEGIN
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

  -- Location-based matches from cache (fast)
  RETURN QUERY
  SELECT
    a."OID_"::text AS id,
    to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD') AS date,
    (
      COALESCE(a."AddNo_Full", '') || ' ' ||
      COALESCE(a."StNam_Full", '') || ', ' ||
      COALESCE(a."Post_City", '') || ', ' ||
      COALESCE(a."State", '') || ' ' ||
      COALESCE(a."Zip_Code"::text, '')
    ) AS content,
    COALESCE(a."Post_City", '') AS county,
    COALESCE(a."State", '') AS state,
    COALESCE(a."County", '') AS county_name,
    a."streetview1" AS image_url,
    a."streetview2" AS image_url2,
    a."streetview3" AS image_url3,
    NULL::text AS listing_url,
    to_char(now(), 'YYYY-MM-DD"T"HH24:MI:SS') AS created_at,
    'homes1'::text AS source
  FROM locations_cache lc
  CROSS JOIN LATERAL (
    SELECT * FROM "AR" x
    WHERE x."State" = lc.state
      AND x."County" = lc.county_name
      AND x."Post_City" = lc.city
    ORDER BY x."OID_"
    OFFSET floor(random() * lc.listing_count)::bigint
    LIMIT 1
  ) a
  WHERE lc.state = v_state
    AND (lc.city ILIKE '%' || p_term || '%'
         OR lc.county_name ILIKE '%' || p_term || '%')
  ORDER BY
    CASE
      WHEN lower(lc.city) = lower(p_term) THEN 0
      WHEN lower(lc.county_name) = lower(p_term) THEN 1
      WHEN lower(lc.city) LIKE lower(p_term) || '%' THEN 2
      WHEN lower(lc.county_name) LIKE lower(p_term) || '%' THEN 3
      ELSE 4
    END
  LIMIT p_limit;

  GET DIAGNOSTICS v_count = ROW_COUNT;
  IF v_count > 0 THEN RETURN; END IF;

  -- Street name matches (fallback)
  RETURN QUERY
  EXECUTE format(
    'SELECT
      "OID_"::text,
      to_char(now() AT TIME ZONE ''America/New_York'', ''YYYY-MM-DD''),
      COALESCE("AddNo_Full", '''') || '' '' ||
      COALESCE("StNam_Full", '''') || '', '' ||
      COALESCE("Post_City", '''') || '', '' ||
      COALESCE("State", '''') || '' '' ||
      COALESCE("Zip_Code"::text, ''''),
      COALESCE("Post_City", ''''),
      COALESCE("State", ''''),
      COALESCE("County", ''''),
      "streetview1",
      "streetview2",
      "streetview3",
      NULL::text,
      to_char(now(), ''YYYY-MM-DD"T"HH24:MI:SS''),
      ''homes1''
    FROM %I
    WHERE "StNam_Full" ILIKE $1
    LIMIT $2',
    v_state
  ) USING '%' || p_term || '%', p_limit;
END;
$$;
