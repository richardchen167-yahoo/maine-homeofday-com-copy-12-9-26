/*
# Create core RPC functions (part 1)

1. get_all_locations: returns all distinct state/county/city from locations_cache
2. get_total_homes_count: total count across all 3 sources
3. get_ranked_locations: locations sorted by listing count
4. count_homes_for_location: per-source counts for a given location filter
5. get_random_home2: random Alaska home
6. get_random_home3: random Utah home
*/

CREATE OR REPLACE FUNCTION get_all_locations()
RETURNS TABLE (state text, county_name text, city text)
LANGUAGE sql SECURITY DEFINER STABLE SET search_path = public AS $$
  SELECT state, county_name, city FROM locations_cache ORDER BY state, county_name, city;
$$;
GRANT EXECUTE ON FUNCTION get_all_locations() TO anon, authenticated;

CREATE OR REPLACE FUNCTION get_total_homes_count()
RETURNS bigint
LANGUAGE sql SECURITY DEFINER STABLE SET search_path = public AS $$
  SELECT (SELECT count(*) FROM homes WHERE image_url IS NOT NULL) +
    (SELECT count(*) FROM homes2 WHERE "streetviewurl1" IS NOT NULL) +
    (SELECT count(*) FROM homes3 WHERE "streetviewurl1" IS NOT NULL);
$$;
GRANT EXECUTE ON FUNCTION get_total_homes_count() TO anon, authenticated;

CREATE OR REPLACE FUNCTION get_ranked_locations()
RETURNS TABLE (state text, county_name text, city text, listing_count bigint)
LANGUAGE sql SECURITY DEFINER STABLE SET search_path = public AS $$
  SELECT state, county_name, city, listing_count FROM locations_cache
  WHERE state <> '' AND city <> '' ORDER BY listing_count DESC, state, county_name, city;
$$;
GRANT EXECUTE ON FUNCTION get_ranked_locations() TO anon, authenticated;

CREATE OR REPLACE FUNCTION count_homes_for_location(p_state text DEFAULT NULL, p_county_name text DEFAULT NULL, p_city text DEFAULT NULL)
RETURNS TABLE (source text, total_count bigint)
LANGUAGE plpgsql SECURITY DEFINER STABLE SET search_path = public AS $$
BEGIN
  RETURN QUERY SELECT 'homes1'::text, count(*)::bigint FROM homes h
    INNER JOIN discovered_cities dc ON dc.name = h.county AND dc.active = true
    WHERE (p_state IS NULL OR dc.state = p_state)
      AND (p_county_name IS NULL OR dc.county = p_county_name)
      AND (p_city IS NULL OR h.county ILIKE p_city);
  RETURN QUERY SELECT 'homes2'::text, count(*)::bigint FROM homes2 h2
    WHERE (p_state IS NULL OR h2.state = p_state)
      AND (p_county_name IS NULL OR h2.county = p_county_name)
      AND (p_city IS NULL OR h2.city ILIKE p_city)
      AND h2."streetviewurl1" IS NOT NULL;
  RETURN QUERY SELECT 'homes3'::text, count(*)::bigint FROM homes3 h3
    WHERE (p_state IS NULL OR h3."State" = p_state)
      AND (p_county_name IS NULL OR h3.county = p_county_name)
      AND (p_city IS NULL OR h3.city ILIKE p_city)
      AND h3."streetviewurl1" IS NOT NULL;
END;
$$;
GRANT EXECUTE ON FUNCTION count_homes_for_location(text, text, text) TO anon, authenticated;

CREATE OR REPLACE FUNCTION get_random_home2(p_state text DEFAULT NULL, p_county_name text DEFAULT NULL, p_city text DEFAULT NULL)
RETURNS TABLE (id text, date date, content text, county text, state text, county_name text,
  image_url text, image_url2 text, image_url3 text, listing_url text, created_at timestamptz)
LANGUAGE plpgsql SECURITY DEFINER STABLE SET search_path = public AS $$
DECLARE v_count bigint; v_offset bigint; v_row RECORD;
  v_filter text := ' WHERE "streetviewurl1" IS NOT NULL AND "Property_Type" = ''Residential''';
BEGIN
  IF p_state IS NOT NULL THEN v_filter := v_filter || format(' AND state = %L', p_state); END IF;
  IF p_city IS NOT NULL THEN v_filter := v_filter || format(' AND lower(city) = lower(%L)', p_city); END IF;
  EXECUTE 'SELECT count(*) FROM homes2' || v_filter INTO v_count;
  IF v_count = 0 AND p_city IS NULL AND p_county_name IS NOT NULL THEN
    v_filter := ' WHERE "streetviewurl1" IS NOT NULL AND "Property_Type" = ''Residential'' AND state = %L AND county = %L';
    EXECUTE format('SELECT count(*) FROM homes2' || v_filter, p_state, p_county_name) INTO v_count;
  END IF;
  IF v_count = 0 AND p_state IS NOT NULL THEN
    v_filter := format(' WHERE "streetviewurl1" IS NOT NULL AND "Property_Type" = ''Residential'' AND state = %L', p_state);
    EXECUTE 'SELECT count(*) FROM homes2' || v_filter INTO v_count;
  END IF;
  IF v_count = 0 THEN RETURN; END IF;
  v_offset := floor(random() * v_count);
  EXECUTE 'SELECT * FROM homes2' || v_filter || format(' OFFSET %s LIMIT 1', v_offset) INTO v_row;
  IF v_row IS NULL THEN RETURN; END IF;
  RETURN QUERY SELECT v_row.id::text, NULL::date,
    COALESCE(v_row."Property_Type", 'Residential') || ' property at ' || COALESCE(v_row."Full_Address", 'Unknown address') ||
      CASE WHEN v_row."Lot_Size" IS NOT NULL AND v_row."Lot_Size" != '' THEN ' on a ' || v_row."Lot_Size" || ' sq ft lot' ELSE '' END ||
      '. Appraised at $' || TO_CHAR(COALESCE(v_row."Appraised_Total_Value", 0), 'FM999,999,999') ||
      CASE WHEN v_row."Appraised_Building_Value" IS NOT NULL AND v_row."Appraised_Building_Value" > 0
        THEN ' (building: $' || TO_CHAR(v_row."Appraised_Building_Value", 'FM999,999,999') || ')' ELSE '' END ||
      '. Property class: ' || COALESCE(v_row."Land_Use", 'Unknown') ||
      '. Assessment year: ' || COALESCE(v_row."Appraisal_Year"::text, 'Unknown') ||
      '. Located in ' || COALESCE(v_row.city, 'Unknown') || ', ' || COALESCE(v_row.state, 'Unknown') ||
      ' (' || COALESCE(v_row.county, 'Unknown') || ').',
    COALESCE(v_row.city, 'Unknown'), COALESCE(v_row.state, 'Unknown'), COALESCE(v_row.county, 'Unknown'),
    v_row."streetviewurl1", v_row."streetviewurl2", v_row."streetviewurl3", NULL::text, v_row."DateUpdate";
END;
$$;
GRANT EXECUTE ON FUNCTION get_random_home2(text, text, text) TO anon, authenticated;

CREATE OR REPLACE FUNCTION get_random_home3(p_state text DEFAULT NULL, p_county_name text DEFAULT NULL, p_city text DEFAULT NULL)
RETURNS TABLE (id text, date date, content text, county text, state text, county_name text,
  image_url text, image_url2 text, image_url3 text, listing_url text, created_at timestamptz)
LANGUAGE plpgsql SECURITY DEFINER STABLE SET search_path = public AS $$
DECLARE v_count bigint; v_offset bigint; v_row RECORD;
  v_filter text := ' WHERE "streetviewurl1" IS NOT NULL';
BEGIN
  IF p_state IS NOT NULL THEN v_filter := v_filter || format(' AND "State" = %L', p_state); END IF;
  IF p_city IS NOT NULL THEN v_filter := v_filter || format(' AND lower(city) = lower(%L)', p_city); END IF;
  EXECUTE 'SELECT count(*) FROM homes3' || v_filter INTO v_count;
  IF v_count = 0 AND p_city IS NULL AND p_county_name IS NOT NULL THEN
    v_filter := format(' WHERE "streetviewurl1" IS NOT NULL AND "State" = %L AND county = %L', p_state, p_county_name);
    EXECUTE 'SELECT count(*) FROM homes3' || v_filter INTO v_count;
  END IF;
  IF v_count = 0 AND p_state IS NOT NULL THEN
    v_filter := format(' WHERE "streetviewurl1" IS NOT NULL AND "State" = %L', p_state);
    EXECUTE 'SELECT count(*) FROM homes3' || v_filter INTO v_count;
  END IF;
  IF v_count = 0 THEN RETURN; END IF;
  v_offset := floor(random() * v_count);
  EXECUTE 'SELECT * FROM homes3' || v_filter || format(' OFFSET %s LIMIT 1', v_offset) INTO v_row;
  IF v_row IS NULL THEN RETURN; END IF;
  RETURN QUERY SELECT v_row.id::text, NULL::date,
    'Property at ' || COALESCE(v_row."Full_Address", 'Unknown address') ||
      CASE WHEN v_row."OWN_TYPE" IS NOT NULL THEN '. Ownership: ' || v_row."OWN_TYPE" ELSE '' END ||
      '. Parcel year: ' || COALESCE(v_row."ParcelYear"::text, 'Unknown') ||
      '. Located in ' || COALESCE(v_row.city, 'Unknown') || ', ' || COALESCE(v_row."State", 'Unknown') ||
      ' (' || COALESCE(v_row.county, 'Unknown') || ' County).',
    COALESCE(v_row.city, 'Unknown'), COALESCE(v_row."State", 'Unknown'), COALESCE(v_row.county, 'Unknown'),
    v_row."streetviewurl1", v_row."streetviewurl2", v_row."streetviewurl3", NULL::text, v_row."DateUpdate";
END;
$$;
GRANT EXECUTE ON FUNCTION get_random_home3(text, text, text) TO anon, authenticated;
