CREATE OR REPLACE FUNCTION search_homes(
  p_term text,
  p_state text DEFAULT NULL,
  p_limit int DEFAULT 12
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
#variable_conflict use_column
BEGIN
  RETURN QUERY
  WITH location_matches AS (
    SELECT
      lc.state AS loc_state,
      lc.county_name AS loc_county,
      lc.city AS loc_city
    FROM locations_cache lc
    WHERE (p_state IS NULL OR lc.state = p_state)
      AND (lc.city ILIKE '%' || p_term || '%'
       OR lc.county_name ILIKE '%' || p_term || '%')
    ORDER BY
      CASE WHEN lower(lc.city) = lower(p_term) THEN 0
           WHEN lower(lc.county_name) = lower(p_term) THEN 1
           WHEN lower(lc.city) LIKE lower(p_term) || '%' THEN 2
           ELSE 3 END
    LIMIT p_limit
  )
  SELECT
    a."OID_"::text,
    to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD'),
    (
      COALESCE(a."AddNo_Full"::text, '') || ' ' ||
      COALESCE(a."StNam_Full", '') || ', ' ||
      COALESCE(a."Post_City", '') || ', ' ||
      COALESCE(a."State", '') || ' ' ||
      COALESCE(a."Zip_Code"::text, '')
    ),
    COALESCE(a."Post_City", ''),
    COALESCE(a."State", ''),
    COALESCE(a."County", ''),
    a."streetview1",
    a."streetview2",
    a."streetview3",
    NULL::text,
    to_char(now(), 'YYYY-MM-DD"T"HH24:MI:SS'),
    'homes1'::text
  FROM location_matches lm
  CROSS JOIN LATERAL (
    SELECT *
    FROM "OH" x
    WHERE trim(x."State") = lm.loc_state
      AND trim(x."County") = lm.loc_county
      AND trim(x."Post_City") = lm.loc_city
    ORDER BY x."OID_"
    OFFSET floor(random() * (
      SELECT COALESCE(SUM(lc2.listing_count), 1)
      FROM locations_cache lc2
      WHERE lc2.state = lm.loc_state AND lc2.county_name = lm.loc_county AND lc2.city = lm.loc_city
    ))::bigint
    LIMIT 1
  ) a
  LIMIT p_limit;
END;
$$;
