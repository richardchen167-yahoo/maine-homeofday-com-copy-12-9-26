/*
# Optimize search_homes for large AR table

## Problem
search_homes uses ILIKE '%term%' on multiple columns of the 1.7M row AR table,
causing full table scans and timeouts.

## Fix
Rewrite search_homes to:
1. First try locations_cache for city/county/state name matches (fast, indexed)
2. Only search the AR table for street name matches, with a LIMIT and no leading
   wildcard on the indexed columns where possible
3. Return combined results with proper ranking

## Security
- SECURITY DEFINER with fixed search_path = public (unchanged)
- Public read access (unchanged)
*/

CREATE OR REPLACE FUNCTION search_homes(
  p_term text,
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
BEGIN
  RETURN QUERY
  WITH location_matches AS (
    SELECT
      lc.state, lc.county_name, lc.city,
      CASE
        WHEN lower(lc.city) = lower(p_term) THEN 0
        WHEN lower(lc.county_name) = lower(p_term) THEN 1
        WHEN lower(lc.city) LIKE lower(p_term) || '%' THEN 2
        WHEN lower(lc.county_name) LIKE lower(p_term) || '%' THEN 3
        ELSE 4
      END AS rank
    FROM locations_cache lc
    WHERE lc.city ILIKE '%' || p_term || '%'
       OR lc.county_name ILIKE '%' || p_term || '%'
       OR lc.state ILIKE '%' || p_term || '%'
    ORDER BY rank
    LIMIT p_limit
  ),
  street_matches AS (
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
      'homes1'::text AS source,
      5 AS rank
    FROM "AR" a
    WHERE a."StNam_Full" ILIKE '%' || p_term || '%'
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
  FROM location_matches lm
  CROSS JOIN LATERAL (
    SELECT *
    FROM "AR" x
    WHERE x."State" = lm.state
      AND x."County" = lm.county_name
      AND x."Post_City" = lm.city
    ORDER BY x."OID_"
    OFFSET floor(random() * (
      SELECT COALESCE(SUM(listing_count), 1)
      FROM locations_cache
      WHERE state = lm.state AND county_name = lm.county_name AND city = lm.city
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
