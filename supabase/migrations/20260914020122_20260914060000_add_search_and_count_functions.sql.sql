/*
# Add unified search and exact count functions

## Summary
1. `search_homes(term, limit)` — searches all three tables (homes, homes2, 
   homes3) by city, state, county, address, and content. Returns normalized 
   rows with source label.
2. `count_homes_for_location(state, county_name, city)` — counts exact 
   matching rows across all three tables for the "available homes" badge.

## Security
- Both functions are SECURITY DEFINER, read-only.
- EXECUTE granted to anon + authenticated.
- No tables or rows modified.
*/

-- =========================================================
-- search_homes: unified search across all 3 tables
-- =========================================================
CREATE OR REPLACE FUNCTION search_homes(
  p_term text,
  p_limit int DEFAULT 12
)
RETURNS TABLE (
  id text,
  date date,
  content text,
  county text,
  state text,
  county_name text,
  image_url text,
  image_url2 text,
  image_url3 text,
  listing_url text,
  created_at timestamptz,
  source text
)
LANGUAGE plpgsql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
DECLARE
  v_term text := '%' || trim(p_term) || '%';
  v_results RECORD;
BEGIN
  IF trim(p_term) = '' THEN RETURN; END IF;

  -- Search homes (homes1)
  RETURN QUERY
  SELECT
    h.id::text,
    h.date,
    h.content,
    h.county,
    COALESCE(dc.state, '') AS state,
    COALESCE(dc.county, '') AS county_name,
    h.image_url,
    h.image_url2,
    h.image_url3,
    h.listing_url,
    h.created_at,
    'homes1'::text AS source
  FROM homes h
  LEFT JOIN discovered_cities dc ON dc.name = h.county AND dc.active = true
  WHERE h.content ILIKE v_term
     OR h.county ILIKE v_term
     OR COALESCE(dc.state, '') ILIKE v_term
     OR COALESCE(dc.county, '') ILIKE v_term
  ORDER BY h.date DESC NULLS LAST
  LIMIT p_limit;

  -- Search homes2
  RETURN QUERY
  SELECT
    h2.id::text,
    NULL::date,
    COALESCE(h2."Property_Type", 'Residential') || ' property at ' ||
      COALESCE(h2."Full_Address", 'Unknown address') ||
      '. Located in ' || COALESCE(h2.city, 'Unknown') || ', ' || COALESCE(h2.state, 'Unknown') ||
      ' (' || COALESCE(h2.county, 'Unknown') || ').',
    COALESCE(h2.city, 'Unknown'),
    COALESCE(h2.state, 'Unknown'),
    COALESCE(h2.county, 'Unknown'),
    h2."streetviewurl1",
    h2."streetviewurl2",
    h2."streetviewurl3",
    NULL::text,
    h2."DateUpdate",
    'homes2'::text AS source
  FROM homes2 h2
  WHERE h2."Full_Address" ILIKE v_term
     OR h2.city ILIKE v_term
     OR h2.state ILIKE v_term
     OR h2.county ILIKE v_term
     OR h2."Owner_Name" ILIKE v_term
     OR h2."Parcel_ID" ILIKE v_term
     OR COALESCE(h2."Property_Type", '') ILIKE v_term
  LIMIT p_limit;

  -- Search homes3
  RETURN QUERY
  SELECT
    h3.id::text,
    NULL::date,
    'Property at ' || COALESCE(h3."Full_Address", 'Unknown address') ||
      '. Located in ' || COALESCE(h3.city, 'Unknown') || ', ' || COALESCE(h3."State", 'Unknown') ||
      ' (' || COALESCE(h3.county, 'Unknown') || ' County).',
    COALESCE(h3.city, 'Unknown'),
    COALESCE(h3."State", 'Unknown'),
    COALESCE(h3.county, 'Unknown'),
    h3."streetviewurl1",
    h3."streetviewurl2",
    h3."streetviewurl3",
    NULL::text,
    h3."DateUpdate",
    'homes3'::text AS source
  FROM homes3 h3
  WHERE h3."Full_Address" ILIKE v_term
     OR h3.city ILIKE v_term
     OR h3."State" ILIKE v_term
     OR h3.county ILIKE v_term
     OR h3."OWNERNAME" ILIKE v_term
     OR h3."Parcel_ID" ILIKE v_term
     OR COALESCE(h3."Property_Type", '') ILIKE v_term
  LIMIT p_limit;
END;
$$;

GRANT EXECUTE ON FUNCTION search_homes(text, int) TO anon, authenticated;

-- =========================================================
-- count_homes_for_location: exact count across all 3 tables
-- =========================================================
CREATE OR REPLACE FUNCTION count_homes_for_location(
  p_state text DEFAULT NULL,
  p_county_name text DEFAULT NULL,
  p_city text DEFAULT NULL
)
RETURNS TABLE (
  source text,
  total_count bigint
)
LANGUAGE plpgsql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
BEGIN
  -- homes1 count
  RETURN QUERY
  SELECT 'homes1'::text AS source, count(*)::bigint
  FROM homes h
  INNER JOIN discovered_cities dc ON dc.name = h.county AND dc.active = true
  WHERE (p_state IS NULL OR dc.state = p_state)
    AND (p_county_name IS NULL OR dc.county = p_county_name)
    AND (p_city IS NULL OR h.county ILIKE p_city);

  -- homes2 count
  RETURN QUERY
  SELECT 'homes2'::text AS source, count(*)::bigint
  FROM homes2 h2
  WHERE (p_state IS NULL OR h2.state = p_state)
    AND (p_county_name IS NULL OR h2.county = p_county_name)
    AND (p_city IS NULL OR h2.city ILIKE p_city)
    AND h2."streetviewurl1" IS NOT NULL;

  -- homes3 count
  RETURN QUERY
  SELECT 'homes3'::text AS source, count(*)::bigint
  FROM homes3 h3
  WHERE (p_state IS NULL OR h3."State" = p_state)
    AND (p_county_name IS NULL OR h3.county = p_county_name)
    AND (p_city IS NULL OR h3.city ILIKE p_city)
    AND h3."streetviewurl1" IS NOT NULL;
END;
$$;

GRANT EXECUTE ON FUNCTION count_homes_for_location(text, text, text) TO anon, authenticated;

NOTIFY pgrst, 'reload schema';
