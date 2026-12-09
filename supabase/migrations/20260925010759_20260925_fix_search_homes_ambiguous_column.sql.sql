/*
# Fix search_homes ambiguous column reference

## Problem
The previous search_homes rewrite had an ambiguous "state" column reference
in the ORDER BY clause — PostgreSQL couldn't tell if it referred to the
PL/pgSQL output column or the table column.

## Fix
Simplify search_homes to use two separate queries combined with UNION ALL:
1. Location matches from locations_cache (fast, indexed) — for each match,
   pick a random home from that location using the OID_ range technique
2. Street name matches from AR table (limited, no leading wildcard optimization
   possible but capped at p_limit)
Both subqueries use table-qualified column names to avoid ambiguity.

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
  -- Location-based matches (fast, from locations_cache)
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
  WHERE lc.city ILIKE '%' || p_term || '%'
     OR lc.county_name ILIKE '%' || p_term || '%'
     OR lc.state ILIKE '%' || p_term || '%'
  ORDER BY
    CASE
      WHEN lower(lc.city) = lower(p_term) THEN 0
      WHEN lower(lc.county_name) = lower(p_term) THEN 1
      WHEN lower(lc.city) LIKE lower(p_term) || '%' THEN 2
      WHEN lower(lc.county_name) LIKE lower(p_term) || '%' THEN 3
      ELSE 4
    END
  LIMIT p_limit;

  -- If we already have enough results, skip the expensive street search
  IF FOUND THEN
    RETURN;
  END IF;

  -- Street name matches (fallback, limited)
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
  FROM "AR" a
  WHERE a."StNam_Full" ILIKE '%' || p_term || '%'
  LIMIT p_limit;
END;
$$;
