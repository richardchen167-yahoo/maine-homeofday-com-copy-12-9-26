/*
# Fix get_random_home1_for_city to require non-null image_url

1. Changes
- Modifies `get_random_home1_for_city` function to add `AND h.image_url IS NOT NULL` to both the count query and the select query.
- This ensures the random fallback for homes1 only returns listings with verified images.
2. Security
- No RLS or policy changes.
3. Notes
- homes2 and homes3 random functions already filter for streetviewurl1 IS NOT NULL.
- homes1 fetches via the client already filter .not('image_url', 'is', null) in the Supabase JS query.
*/

CREATE OR REPLACE FUNCTION get_random_home1_for_city(
  p_state text DEFAULT NULL,
  p_county_name text DEFAULT NULL,
  p_city text DEFAULT NULL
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
AS $$
DECLARE
  v_count bigint;
  v_offset bigint;
BEGIN
  SELECT count(*)
  INTO v_count
  FROM homes h
  INNER JOIN discovered_cities dc ON dc.name = h.county AND dc.active = true
  WHERE (p_state IS NULL OR dc.state = p_state)
  AND (p_county_name IS NULL OR dc.county = p_county_name)
  AND (p_city IS NULL OR h.county ILIKE p_city)
  AND h.image_url IS NOT NULL;

  IF v_count = 0 THEN RETURN; END IF;

  v_offset := floor(random() * v_count);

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
  INNER JOIN discovered_cities dc ON dc.name = h.county AND dc.active = true
  WHERE (p_state IS NULL OR dc.state = p_state)
  AND (p_county_name IS NULL OR dc.county = p_county_name)
  AND (p_city IS NULL OR h.county ILIKE p_city)
  AND h.image_url IS NOT NULL
  ORDER BY h.date DESC
  OFFSET v_offset
  LIMIT 1;
END;
$$;
