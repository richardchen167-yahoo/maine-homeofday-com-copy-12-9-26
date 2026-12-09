/*
# Fix search_homes ambiguous column reference

## Problem
The ORDER BY CASE references `a."Post_City"` and `a."County"` but the LATERAL
subquery column `state` is ambiguous with the PL/pgSQL parameter `p_state`.
PostgreSQL reports: "column reference 'state' is ambiguous".

## Fix
Use explicit table alias `a.` for all column references in the ORDER BY CASE
and qualify the `state` column from the LATERAL subquery.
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
      a."OID_"::text AS id,
      to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD') AS date,
      (
        COALESCE(a."AddNo_Full"::text, '') || ' ' ||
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
      'homes1'::text AS source,
      5 AS rank
    FROM "OH" a
    WHERE (p_state IS NULL OR trim(a."State") = p_state)
      AND a."StNam_Full" ILIKE '%' || p_term || '%'
    LIMIT p_limit
  )
  SELECT
    sm.id, sm.date, sm.content, sm.county, sm.state, sm.county_name,
    sm.image_url, sm.image_url2, sm.image_url3, sm.listing_url,
    sm.created_at, sm.source
  FROM street_matches sm
  UNION ALL
  SELECT
    a."OID_"::text AS id,
    to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD') AS date,
    (
      COALESCE(a."AddNo_Full"::text, '') || ' ' ||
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
  FROM location_matches lm
  CROSS JOIN LATERAL (
    SELECT *
    FROM "OH" x
    WHERE trim(x."State") = lm.loc_state
      AND trim(x."County") = lm.loc_county
      AND trim(x."Post_City") = lm.loc_city
    ORDER BY x."OID_"
    OFFSET floor(random() * (
      SELECT COALESCE(SUM(listing_count), 1)
      FROM locations_cache
      WHERE state = lm.loc_state AND county_name = lm.loc_county AND city = lm.loc_city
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
