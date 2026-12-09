/*
# Fix search_homes ambiguous column v3

## Problem
The unqualified `state` column reference in the locations_cache subquery
inside the LATERAL JOIN collides with the PL/pgSQL output variable `state`
from RETURNS TABLE. Every column reference must be table-qualified.

## Fix
Qualify ALL locations_cache column references with the table alias.
*/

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
BEGIN
  RETURN QUERY
  WITH location_matches AS (
    SELECT
      lc.state AS loc_state,
      lc.county_name AS loc_county,
      lc.city AS loc_city,
      CASE
        WHEN lower(lc.city) = lower(p_term) THEN 0
        WHEN lower(lc.county_name) = lower(p_term) THEN 1
        WHEN lower(lc.city) LIKE lower(p_term) || '%' THEN 2
        WHEN lower(lc.county_name) LIKE lower(p_term) || '%' THEN 3
        ELSE 4
      END AS rank
    FROM locations_cache lc
    WHERE (p_state IS NULL OR lc.state = p_state)
      AND (lc.city ILIKE '%' || p_term || '%'
       OR lc.county_name ILIKE '%' || p_term || '%'
       OR lc.state ILIKE '%' || p_term || '%')
    ORDER BY rank
    LIMIT p_limit
  ),
  street_matches AS (
    SELECT
      a."OID_"::text AS h_id,
      to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD') AS h_date,
      (
        COALESCE(a."AddNo_Full"::text, '') || ' ' ||
        COALESCE(a."StNam_Full", '') || ', ' ||
        COALESCE(a."Post_City", '') || ', ' ||
        COALESCE(a."State", '') || ' ' ||
        COALESCE(a."Zip_Code"::text, '')
      ) AS h_content,
      COALESCE(a."Post_City", '') AS h_county,
      COALESCE(a."State", '') AS h_state,
      COALESCE(a."County", '') AS h_county_name,
      a."streetview1" AS h_image_url,
      a."streetview2" AS h_image_url2,
      a."streetview3" AS h_image_url3,
      NULL::text AS h_listing_url,
      to_char(now(), 'YYYY-MM-DD"T"HH24:MI:SS') AS h_created_at,
      'homes1'::text AS h_source,
      5 AS rank
    FROM "OH" a
    WHERE (p_state IS NULL OR trim(a."State") = p_state)
      AND a."StNam_Full" ILIKE '%' || p_term || '%'
    LIMIT p_limit
  )
  SELECT
    sm.h_id, sm.h_date, sm.h_content, sm.h_county, sm.h_state, sm.h_county_name,
    sm.h_image_url, sm.h_image_url2, sm.h_image_url3, sm.h_listing_url,
    sm.h_created_at, sm.h_source
  FROM street_matches sm
  UNION ALL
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
  ORDER BY (
    CASE
      WHEN lower(a."Post_City") = lower(p_term) THEN 0
      WHEN lower(a."County") = lower(p_term) THEN 1
      WHEN lower(a."Post_City") LIKE lower(p_term) || '%' THEN 2
      WHEN lower(a."County") LIKE lower(p_term) || '%' THEN 3
      ELSE 4
    END
  )
  LIMIT p_limit;
END;
$$;
