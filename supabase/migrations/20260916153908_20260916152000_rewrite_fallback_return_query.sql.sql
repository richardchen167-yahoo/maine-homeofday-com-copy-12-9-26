/*
# Rewrite get_random_home_anywhere to use RETURN QUERY directly

The INTO v_row + RETURN QUERY SELECT (v_row).* pattern fails silently because
the output column names (image_url, state, etc.) clash with PL/pgSQL variables.
Use RETURN QUERY SELECT directly, which is simpler and avoids the name clash.
*/

CREATE OR REPLACE FUNCTION get_random_home_anywhere()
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
  v_count bigint;
  v_offset bigint;
BEGIN
  -- Try homes1 first (has dates and rich content)
  SELECT count(*) INTO v_count FROM homes h WHERE h.image_url IS NOT NULL;
  IF v_count > 0 THEN
    v_offset := floor(random() * v_count);
    RETURN QUERY
    SELECT
      h.id::text, h.date, h.content, h.county,
      COALESCE(dc.state, '') AS state, COALESCE(dc.county, '') AS county_name,
      h.image_url, h.image_url2, h.image_url3, h.listing_url, h.created_at,
      'homes1'::text AS source
    FROM homes h
    LEFT JOIN discovered_cities dc ON dc.name = h.county AND dc.active = true
    WHERE h.image_url IS NOT NULL
    ORDER BY h.date DESC
    OFFSET v_offset LIMIT 1;
    IF FOUND THEN RETURN; END IF;
  END IF;

  -- Try homes2 (Alaska parcels with street view)
  SELECT count(*) INTO v_count FROM homes2 h2 WHERE h2."streetviewurl1" IS NOT NULL;
  IF v_count > 0 THEN
    v_offset := floor(random() * v_count);
    RETURN QUERY
    SELECT
      h2.id::text, NULL::date,
      COALESCE(h2."Property_Type", 'Residential') || ' property at ' ||
        COALESCE(h2."Full_Address", 'Unknown address') ||
        CASE WHEN h2."Lot_Size" IS NOT NULL AND h2."Lot_Size" != ''
        THEN ' on a ' || h2."Lot_Size" || ' sq ft lot' ELSE '' END ||
        '. Appraised at $' || TO_CHAR(COALESCE(h2."Appraised_Total_Value", 0), 'FM999,999,999') ||
        '. Property class: ' || COALESCE(h2."Land_Use", 'Unknown') ||
        '. Located in ' || COALESCE(h2.city, 'Unknown') || ', ' || COALESCE(h2.state, 'Unknown') ||
        ' (' || COALESCE(h2.county, 'Unknown') || ').',
      COALESCE(h2.city, 'Unknown'),
      COALESCE(h2.state, 'Unknown'),
      COALESCE(h2.county, 'Unknown'),
      h2."streetviewurl1", h2."streetviewurl2", h2."streetviewurl3",
      NULL::text, h2."DateUpdate", 'homes2'::text
    FROM homes2 h2
    WHERE h2."streetviewurl1" IS NOT NULL
    OFFSET v_offset LIMIT 1;
    IF FOUND THEN RETURN; END IF;
  END IF;

  -- Try homes3 (Utah parcels with street view)
  SELECT count(*) INTO v_count FROM homes3 h3 WHERE h3."streetviewurl1" IS NOT NULL;
  IF v_count > 0 THEN
    v_offset := floor(random() * v_count);
    RETURN QUERY
    SELECT
      h3.id::text, NULL::date,
      'Property at ' || COALESCE(h3."Full_Address", 'Unknown address') ||
        CASE WHEN h3."OWN_TYPE" IS NOT NULL THEN '. Ownership: ' || h3."OWN_TYPE" ELSE '' END ||
        '. Parcel year: ' || COALESCE(h3."ParcelYear"::text, 'Unknown') ||
        '. Located in ' || COALESCE(h3.city, 'Unknown') || ', ' || COALESCE(h3."State", 'Unknown') ||
        ' (' || COALESCE(h3.county, 'Unknown') || ' County).',
      COALESCE(h3.city, 'Unknown'),
      COALESCE(h3."State", 'Unknown'),
      COALESCE(h3.county, 'Unknown'),
      h3."streetviewurl1", h3."streetviewurl2", h3."streetviewurl3",
      NULL::text, h3."DateUpdate", 'homes3'::text
    FROM homes3 h3
    WHERE h3."streetviewurl1" IS NOT NULL
    OFFSET v_offset LIMIT 1;
    IF FOUND THEN RETURN; END IF;
  END IF;

  RETURN;
END;
$$;

GRANT EXECUTE ON FUNCTION get_random_home_anywhere() TO anon, authenticated;

NOTIFY pgrst, 'reload schema';
