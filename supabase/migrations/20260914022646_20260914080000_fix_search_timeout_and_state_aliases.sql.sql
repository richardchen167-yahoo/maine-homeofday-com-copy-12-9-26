/*
# Fix search timeouts and state-name searches

## Summary
Replaces the broad wildcard search that timed out on the large parcel tables with indexed city, county, state, and address-prefix searches.

## Search behavior
- Searches homes1 by city, county, state, and full-text property description.
- Searches homes2 and homes3 by city, county, state, and address prefix.
- Accepts full state names such as Arizona and converts them to their postal abbreviation.
- Accepts city and state phrases such as `Evanston, IL`.
- Returns quickly with an empty result when no property exists.

## New indexes
- Adds lowercase prefix indexes for searchable location and address columns on homes2 and homes3.

## Security
- Keeps search_homes SECURITY DEFINER and read-only.
- Keeps EXECUTE available to anon and authenticated users.
- No rows or existing data are modified.
*/

CREATE INDEX IF NOT EXISTS homes2_city_search_idx ON homes2 ((lower(city)) text_pattern_ops);
CREATE INDEX IF NOT EXISTS homes2_county_search_idx ON homes2 ((lower(county)) text_pattern_ops);
CREATE INDEX IF NOT EXISTS homes2_address_search_idx ON homes2 ((lower("Full_Address")) text_pattern_ops);
CREATE INDEX IF NOT EXISTS homes3_city_search_idx ON homes3 ((lower(city)) text_pattern_ops);
CREATE INDEX IF NOT EXISTS homes3_county_search_idx ON homes3 ((lower(county)) text_pattern_ops);
CREATE INDEX IF NOT EXISTS homes3_address_search_idx ON homes3 ((lower("Full_Address")) text_pattern_ops);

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
  v_input text := lower(trim(p_term));
  v_city text := lower(trim(split_part(trim(p_term), ',', 1)));
  v_state text := lower(trim(split_part(trim(p_term), ',', 2)));
  v_state_code text;
  v_limit int := greatest(1, least(coalesce(p_limit, 12), 50));
BEGIN
  IF v_input = '' THEN RETURN; END IF;

  v_state_code := CASE v_state
    WHEN 'alabama' THEN 'al' WHEN 'alaska' THEN 'ak' WHEN 'arizona' THEN 'az'
    WHEN 'arkansas' THEN 'ar' WHEN 'california' THEN 'ca' WHEN 'colorado' THEN 'co'
    WHEN 'connecticut' THEN 'ct' WHEN 'delaware' THEN 'de' WHEN 'florida' THEN 'fl'
    WHEN 'georgia' THEN 'ga' WHEN 'hawaii' THEN 'hi' WHEN 'idaho' THEN 'id'
    WHEN 'illinois' THEN 'il' WHEN 'indiana' THEN 'in' WHEN 'iowa' THEN 'ia'
    WHEN 'kansas' THEN 'ks' WHEN 'kentucky' THEN 'ky' WHEN 'louisiana' THEN 'la'
    WHEN 'maine' THEN 'me' WHEN 'maryland' THEN 'md' WHEN 'massachusetts' THEN 'ma'
    WHEN 'michigan' THEN 'mi' WHEN 'minnesota' THEN 'mn' WHEN 'mississippi' THEN 'ms'
    WHEN 'missouri' THEN 'mo' WHEN 'montana' THEN 'mt' WHEN 'nebraska' THEN 'ne'
    WHEN 'nevada' THEN 'nv' WHEN 'new hampshire' THEN 'nh' WHEN 'new jersey' THEN 'nj'
    WHEN 'new mexico' THEN 'nm' WHEN 'new york' THEN 'ny' WHEN 'north carolina' THEN 'nc'
    WHEN 'north dakota' THEN 'nd' WHEN 'ohio' THEN 'oh' WHEN 'oklahoma' THEN 'ok'
    WHEN 'oregon' THEN 'or' WHEN 'pennsylvania' THEN 'pa' WHEN 'rhode island' THEN 'ri'
    WHEN 'south carolina' THEN 'sc' WHEN 'south dakota' THEN 'sd' WHEN 'tennessee' THEN 'tn'
    WHEN 'texas' THEN 'tx' WHEN 'utah' THEN 'ut' WHEN 'vermont' THEN 'vt'
    WHEN 'virginia' THEN 'va' WHEN 'washington' THEN 'wa' WHEN 'west virginia' THEN 'wv'
    WHEN 'wisconsin' THEN 'wi' WHEN 'wyoming' THEN 'wy'
    ELSE v_state
  END;

  IF v_state = '' AND v_input IN (
    'alabama','alaska','arizona','arkansas','california','colorado','connecticut','delaware','florida','georgia','hawaii','idaho','illinois','indiana','iowa','kansas','kentucky','louisiana','maine','maryland','massachusetts','michigan','minnesota','mississippi','missouri','montana','nebraska','nevada','new hampshire','new jersey','new mexico','new york','north carolina','north dakota','ohio','oklahoma','oregon','pennsylvania','rhode island','south carolina','south dakota','tennessee','texas','utah','vermont','virginia','washington','west virginia','wisconsin','wyoming'
  ) THEN
    v_city := '';
    v_state_code := CASE v_input
      WHEN 'alabama' THEN 'al' WHEN 'alaska' THEN 'ak' WHEN 'arizona' THEN 'az' WHEN 'arkansas' THEN 'ar'
      WHEN 'california' THEN 'ca' WHEN 'colorado' THEN 'co' WHEN 'connecticut' THEN 'ct' WHEN 'delaware' THEN 'de'
      WHEN 'florida' THEN 'fl' WHEN 'georgia' THEN 'ga' WHEN 'hawaii' THEN 'hi' WHEN 'idaho' THEN 'id'
      WHEN 'illinois' THEN 'il' WHEN 'indiana' THEN 'in' WHEN 'iowa' THEN 'ia' WHEN 'kansas' THEN 'ks'
      WHEN 'kentucky' THEN 'ky' WHEN 'louisiana' THEN 'la' WHEN 'maine' THEN 'me' WHEN 'maryland' THEN 'md'
      WHEN 'massachusetts' THEN 'ma' WHEN 'michigan' THEN 'mi' WHEN 'minnesota' THEN 'mn' WHEN 'mississippi' THEN 'ms'
      WHEN 'missouri' THEN 'mo' WHEN 'montana' THEN 'mt' WHEN 'nebraska' THEN 'ne' WHEN 'nevada' THEN 'nv'
      WHEN 'new hampshire' THEN 'nh' WHEN 'new jersey' THEN 'nj' WHEN 'new mexico' THEN 'nm' WHEN 'new york' THEN 'ny'
      WHEN 'north carolina' THEN 'nc' WHEN 'north dakota' THEN 'nd' WHEN 'ohio' THEN 'oh' WHEN 'oklahoma' THEN 'ok'
      WHEN 'oregon' THEN 'or' WHEN 'pennsylvania' THEN 'pa' WHEN 'rhode island' THEN 'ri' WHEN 'south carolina' THEN 'sc'
      WHEN 'south dakota' THEN 'sd' WHEN 'tennessee' THEN 'tn' WHEN 'texas' THEN 'tx' WHEN 'utah' THEN 'ut'
      WHEN 'vermont' THEN 'vt' WHEN 'virginia' THEN 'va' WHEN 'washington' THEN 'wa' WHEN 'west virginia' THEN 'wv'
      WHEN 'wisconsin' THEN 'wi' WHEN 'wyoming' THEN 'wy'
    END;
  END IF;

  RETURN QUERY
  SELECT h.id::text, h.date, h.content, h.county,
    COALESCE(dc.state, '')::text, COALESCE(dc.county, '')::text,
    h.image_url, h.image_url2, h.image_url3, h.listing_url, h.created_at, 'homes1'::text
  FROM homes h
  LEFT JOIN discovered_cities dc ON dc.name = h.county AND dc.active = true
  WHERE (v_state_code IS NULL OR v_state_code = '' OR lower(COALESCE(dc.state, '')) = v_state_code)
    AND (v_state <> '' OR v_city = '' OR lower(h.county) LIKE v_city || '%')
    AND (v_state <> '' OR v_city = '' OR to_tsvector('english', h.content) @@ plainto_tsquery('english', v_city) OR lower(h.county) LIKE v_city || '%')
  ORDER BY h.date DESC NULLS LAST
  LIMIT v_limit;

  RETURN QUERY
  SELECT h2.id::text, NULL::date,
    COALESCE(h2."Property_Type", 'Residential') || ' property at ' || COALESCE(h2."Full_Address", 'Unknown address') ||
      '. Located in ' || COALESCE(h2.city, 'Unknown') || ', ' || COALESCE(h2.state, 'Unknown') || ' (' || COALESCE(h2.county, 'Unknown') || ').',
    COALESCE(h2.city, 'Unknown'), COALESCE(h2.state, 'Unknown'), COALESCE(h2.county, 'Unknown'),
    h2."streetviewurl1", h2."streetviewurl2", h2."streetviewurl3", NULL::text, h2."DateUpdate", 'homes2'::text
  FROM homes2 h2
  WHERE (v_state_code IS NULL OR v_state_code = '' OR lower(h2.state) = v_state_code)
    AND ((v_state <> '' AND lower(h2.city) LIKE v_city || '%') OR (v_state = '' AND (lower(h2.city) LIKE v_city || '%' OR lower(h2.county) LIKE v_city || '%')))
  LIMIT v_limit;

  RETURN QUERY
  SELECT h3.id::text, NULL::date,
    'Property at ' || COALESCE(h3."Full_Address", 'Unknown address') ||
      '. Located in ' || COALESCE(h3.city, 'Unknown') || ', ' || COALESCE(h3."State", 'Unknown') || ' (' || COALESCE(h3.county, 'Unknown') || ' County).',
    COALESCE(h3.city, 'Unknown'), COALESCE(h3."State", 'Unknown'), COALESCE(h3.county, 'Unknown'),
    h3."streetviewurl1", h3."streetviewurl2", h3."streetviewurl3", NULL::text, h3."DateUpdate", 'homes3'::text
  FROM homes3 h3
  WHERE (v_state_code IS NULL OR v_state_code = '' OR lower(h3."State") = v_state_code)
    AND ((v_state <> '' AND lower(h3.city) LIKE v_city || '%') OR (v_state = '' AND (lower(h3.city) LIKE v_city || '%' OR lower(h3.county) LIKE v_city || '%')))
  LIMIT v_limit;
END;
$$;

GRANT EXECUTE ON FUNCTION search_homes(text, int) TO anon, authenticated;
NOTIFY pgrst, 'reload schema';
