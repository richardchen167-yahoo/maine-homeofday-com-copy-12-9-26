/*
# Remove final Arkansas hardcode from search_homes

## Problem
The multi-state search function still queried the literal "AR" table for
location matches, so searches on another state's platform would return empty
results or Arkansas data.

## Fix
Build the location-match query dynamically with the validated state table name.
The state table identifier is inserted with format('%I', v_state), while all
user-provided values remain bound parameters.

## Security
- SECURITY DEFINER with fixed search_path = public
- State table names are validated against information_schema
- User search text remains parameterized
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

  -- Location-based matches from cache and the selected state table
  RETURN QUERY EXECUTE format(
    'SELECT
      a."OID_"::text,
      to_char(now() AT TIME ZONE ''America/New_York'', ''YYYY-MM-DD''),
      COALESCE(a."AddNo_Full", '''') || '' '' ||
      COALESCE(a."StNam_Full", '''') || '', '' ||
      COALESCE(a."Post_City", '''') || '', '' ||
      COALESCE(a."State", '''') || '' '' ||
      COALESCE(a."Zip_Code"::text, ''''),
      COALESCE(a."Post_City", ''''),
      COALESCE(a."State", ''''),
      COALESCE(a."County", ''''),
      a."streetview1", a."streetview2", a."streetview3",
      NULL::text,
      to_char(now(), ''YYYY-MM-DD"T"HH24:MI:SS''),
      ''homes1''
    FROM locations_cache lc
    CROSS JOIN LATERAL (
      SELECT * FROM %I x
      WHERE x."State" = lc.state
        AND x."County" = lc.county_name
        AND x."Post_City" = lc.city
      ORDER BY x."OID_"
      LIMIT 1
    ) a
    WHERE lc.state = $1
      AND (lc.city ILIKE ''%%'' || $2 || ''%%''
           OR lc.county_name ILIKE ''%%'' || $2 || ''%%'')
    ORDER BY
      CASE
        WHEN lower(lc.city) = lower($2) THEN 0
        WHEN lower(lc.county_name) = lower($2) THEN 1
        WHEN lower(lc.city) LIKE lower($2) || ''%%'' THEN 2
        WHEN lower(lc.county_name) LIKE lower($2) || ''%%'' THEN 3
        ELSE 4
      END
    LIMIT $3',
    v_state
  ) USING v_state, p_term, p_limit;

  GET DIAGNOSTICS v_count = ROW_COUNT;
  IF v_count > 0 THEN RETURN; END IF;

  -- Street name matches (fallback)
  RETURN QUERY EXECUTE format(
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
      "streetview1", "streetview2", "streetview3",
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
