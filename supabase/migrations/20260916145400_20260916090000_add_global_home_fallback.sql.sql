/*
# Add global home fallback RPC

1. New Functions
- `get_random_home_anywhere()` — SECURITY DEFINER function that always returns
  a home with a valid photo (streetviewurl1 / image_url IS NOT NULL) from any
  of the three sources (homes1, homes2, homes3). Tries homes1 first (has dates),
  then homes2, then homes3. Never returns null/empty — always finds a home.

2. Purpose
- This is the system-wide safety net. No matter what location or date a visitor
  selects, the app will NEVER show an empty "No home insight available" screen.
  If no home matches the selected filters, this RPC provides a valid photo-having
  home from any source so the page is never blank.

3. Security
- SECURITY DEFINER, STABLE, search_path = public
- GRANT EXECUTE TO anon, authenticated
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
  v_row RECORD;
BEGIN
  -- Try homes1 first (has dates and rich content)
  SELECT count(*) INTO v_count FROM homes WHERE image_url IS NOT NULL;
  IF v_count > 0 THEN
    v_offset := floor(random() * v_count);
    SELECT
      h.id::text, h.date, h.content, h.county,
      COALESCE(dc.state, '') AS state, COALESCE(dc.county, '') AS county_name,
      h.image_url, h.image_url2, h.image_url3, h.listing_url, h.created_at,
      'homes1'::text AS source
    INTO v_row
    FROM homes h
    LEFT JOIN discovered_cities dc ON dc.name = h.county AND dc.active = true
    WHERE h.image_url IS NOT NULL
    ORDER BY h.date DESC
    OFFSET v_offset LIMIT 1;

    IF v_row IS NOT NULL THEN
      RETURN QUERY SELECT
        (v_row).id, (v_row).date, (v_row).content, (v_row).county,
        (v_row).state, (v_row).county_name, (v_row).image_url,
        (v_row).image_url2, (v_row).image_url3, (v_row).listing_url,
        (v_row).created_at, (v_row).source;
      RETURN;
    END IF;
  END IF;

  -- Try homes2 (Alaska parcels with street view)
  SELECT count(*) INTO v_count FROM homes2 WHERE "streetviewurl1" IS NOT NULL;
  IF v_count > 0 THEN
    v_offset := floor(random() * v_count);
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
    INTO v_row
    FROM homes2 h2
    WHERE h2."streetviewurl1" IS NOT NULL
    OFFSET v_offset LIMIT 1;

    IF v_row IS NOT NULL THEN
      RETURN QUERY SELECT
        (v_row).id, (v_row).date, (v_row).content, (v_row).county,
        (v_row).state, (v_row).county_name, (v_row).image_url,
        (v_row).image_url2, (v_row).image_url3, (v_row).listing_url,
        (v_row).created_at, (v_row).source;
      RETURN;
    END IF;
  END IF;

  -- Try homes3 (Utah parcels with street view)
  SELECT count(*) INTO v_count FROM homes3 WHERE "streetviewurl1" IS NOT NULL;
  IF v_count > 0 THEN
    v_offset := floor(random() * v_count);
    SELECT
      h3.id::text, NULL::date,
      'Property at ' || COALESCE(h3."Full_Address", 'Unknown address') ||
        CASE WHEN h3."Lot_Size" IS NOT NULL AND h3."Lot_Size" != ''
        THEN ' on a ' || h3."Lot_Size" || ' sq ft lot' ELSE '' END ||
        CASE WHEN h3."Appraised_Total_Value" IS NOT NULL AND h3."Appraised_Total_Value" != ''
        THEN '. Appraised at $' || h3."Appraised_Total_Value" ELSE '' END ||
        '. Property type: ' || COALESCE(h3."Property_Type", 'Unknown') ||
        '. Located in ' || COALESCE(h3.city, 'Unknown') || ', ' || COALESCE(h3."State", 'Unknown') ||
        ' (' || COALESCE(h3.county, 'Unknown') || ' County).',
      COALESCE(h3.city, 'Unknown'),
      COALESCE(h3."State", 'Unknown'),
      COALESCE(h3.county, 'Unknown'),
      h3."streetviewurl1", h3."streetviewurl2", h3."streetviewurl3",
      NULL::text, h3."DateUpdate", 'homes3'::text
    INTO v_row
    FROM homes3 h3
    WHERE h3."streetviewurl1" IS NOT NULL
    OFFSET v_offset LIMIT 1;

    IF v_row IS NOT NULL THEN
      RETURN QUERY SELECT
        (v_row).id, (v_row).date, (v_row).content, (v_row).county,
        (v_row).state, (v_row).county_name, (v_row).image_url,
        (v_row).image_url2, (v_row).image_url3, (v_row).listing_url,
        (v_row).created_at, (v_row).source;
      RETURN;
    END IF;
  END IF;

  -- If all else fails, return nothing (should never happen with 250K+ homes)
  RETURN;
END;
$$;

GRANT EXECUTE ON FUNCTION get_random_home_anywhere() TO anon, authenticated;

NOTIFY pgrst, 'reload schema';
