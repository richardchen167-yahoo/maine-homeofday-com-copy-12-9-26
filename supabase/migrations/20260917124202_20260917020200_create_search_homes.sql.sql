/*
# Create search_homes RPC

Searches across all source tables by city, state, county, address, or content.
Returns results with photo (image_url or streetviewurl1 IS NOT NULL).
*/

CREATE OR REPLACE FUNCTION search_homes(p_term text, p_limit int DEFAULT 12)
RETURNS TABLE (
  id text, date date, content text, county text, state text, county_name text,
  image_url text, image_url2 text, image_url3 text, listing_url text,
  created_at timestamptz, source text
)
LANGUAGE plpgsql SECURITY DEFINER STABLE SET search_path = public AS $$
DECLARE v_term text := lower(trim(p_term));
BEGIN
  -- homes1
  RETURN QUERY SELECT h.id::text, h.date, h.content, h.county,
    CASE
      WHEN h.county IN ('Bridgeport','Bristol','Danbury','Hartford','Meriden','Middletown','New Haven','New London','Norwalk','Stamford','Waterbury') THEN 'CT'
      WHEN h.county = 'Chicago' THEN 'IL'
      WHEN h.county = 'Detroit' THEN 'MI'
      WHEN h.county IN ('Los Angeles','San Francisco') THEN 'CA'
      WHEN h.county = 'New York' THEN 'NY'
      WHEN h.county = 'Norfolk' THEN 'VA'
      WHEN h.county = 'Philadelphia' THEN 'PA'
      WHEN h.county = 'Phoenix' THEN 'AZ'
      WHEN h.county = 'Seattle' THEN 'WA'
      WHEN h.county = 'St. Paul' THEN 'MN'
      ELSE 'US'
    END,
    h.county, h.image_url, h.image_url2, h.image_url3, h.listing_url, h.created_at, 'homes1'::text
  FROM homes1 h
  WHERE h.image_url IS NOT NULL
    AND (lower(h.county) LIKE '%' || v_term || '%' OR lower(h.content) LIKE '%' || v_term || '%')
  LIMIT p_limit;

  -- homes2
  RETURN QUERY SELECT h2.id::text, NULL::date,
    COALESCE(h2."Property_Type", 'Residential') || ' property at ' || COALESCE(h2."Full_Address", 'Unknown') ||
      '. Located in ' || COALESCE(h2."Inc_Muni", 'Unknown') || ', ' || COALESCE(h2."State", 'Unknown') || '.',
    COALESCE(h2."Inc_Muni", 'Unknown'), COALESCE(h2."State", 'Unknown'), COALESCE(h2."County", 'Unknown'),
    h2."streetviewurl1", h2."streetviewurl2", h2."streetviewurl3", NULL::text, h2."DateUpdate", 'homes2'::text
  FROM homes2 h2
  WHERE h2."streetviewurl1" IS NOT NULL
    AND (lower(COALESCE(h2."Inc_Muni", '')) LIKE '%' || v_term || '%' OR
         lower(COALESCE(h2."State", '')) LIKE '%' || v_term || '%' OR
         lower(COALESCE(h2."Full_Address", '')) LIKE '%' || v_term || '%' OR
         lower(COALESCE(h2."County", '')) LIKE '%' || v_term || '%')
  LIMIT p_limit;

  -- homes3
  RETURN QUERY SELECT h3.id::text, NULL::date,
    'Property at ' || COALESCE(h3."Full_Address", 'Unknown') ||
      '. Located in ' || COALESCE(h3."Inc_Muni", 'Unknown') || ', ' || COALESCE(h3."State", 'Unknown') || '.',
    COALESCE(h3."Inc_Muni", 'Unknown'), COALESCE(h3."State", 'Unknown'), COALESCE(h3."County", 'Unknown'),
    h3."streetviewurl1", h3."streetviewurl2", h3."streetviewurl3", NULL::text, h3."DateUpdate", 'homes3'::text
  FROM homes3 h3
  WHERE h3."streetviewurl1" IS NOT NULL
    AND (lower(COALESCE(h3."Inc_Muni", '')) LIKE '%' || v_term || '%' OR
         lower(COALESCE(h3."State", '')) LIKE '%' || v_term || '%' OR
         lower(COALESCE(h3."Full_Address", '')) LIKE '%' || v_term || '%' OR
         lower(COALESCE(h3."County", '')) LIKE '%' || v_term || '%')
  LIMIT p_limit;

  -- homes4
  RETURN QUERY SELECT h4.id::text, NULL::date,
    'Property at ' || COALESCE(h4."Full_Address", 'Unknown') ||
      '. Located in ' || COALESCE(h4."Inc_Muni", h4."CITY") || ', ' || COALESCE(h4."State", h4."STATE") || '.',
    COALESCE(h4."Inc_Muni", h4."CITY"),
    COALESCE(h4."State", h4."STATE"),
    COALESCE(h4."County", 'Unknown'),
    h4."streetviewurl1", h4."streetviewurl2", h4."streetviewurl3", NULL::text, h4."DateUpdate", 'homes4'::text
  FROM homes4 h4
  WHERE h4."streetviewurl1" IS NOT NULL
    AND (lower(COALESCE(h4."Inc_Muni", '')) LIKE '%' || v_term || '%' OR
         lower(COALESCE(h4."CITY", '')) LIKE '%' || v_term || '%' OR
         lower(COALESCE(h4."State", '')) LIKE '%' || v_term || '%' OR
         lower(COALESCE(h4."STATE", '')) LIKE '%' || v_term || '%' OR
         lower(COALESCE(h4."Full_Address", '')) LIKE '%' || v_term || '%' OR
         lower(COALESCE(h4."County", '')) LIKE '%' || v_term || '%')
  LIMIT p_limit;
END;
$$;
GRANT EXECUTE ON FUNCTION search_homes(text, int) TO anon, authenticated;

NOTIFY pgrst, 'reload schema';
