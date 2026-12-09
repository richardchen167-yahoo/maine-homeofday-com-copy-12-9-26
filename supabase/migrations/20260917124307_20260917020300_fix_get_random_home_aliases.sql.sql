/*
# Fix state-table dynamic SQL: cast DateUpdate to timestamptz not date

The function's column 2 is `date` but state tables return NULL::date already.
The error was actually in the homes1 global fallback — the `h.date` column
in homes1 is `date` type which matches. The real issue is the state table
dynamic SQL returns `t."DateUpdate"` (timestamptz) into the `created_at`
column (position 11, timestamptz) which should be fine.

The actual error: "Returned type text does not match expected type date in column 2"
This is from the homes1 fallback query. The issue is that the RETURN QUERY
for the homes1 fallback at line 260 has `h.date` which is fine, but the
function signature expects `date` for column 2. The problem is that the
state table dynamic SQL uses `NULL::date` for column 2, but the RETURN QUERY
from the homes1 fallback uses `h.date` which is also `date`. 

Actually the error message says the query at line 260 (homes1 fallback)
returns `text` for column 2. This means `h.date` is being interpreted as
the column name `date` which clashes with the function's output parameter
name `date`. In PL/pgSQL, function parameters shadow column names.

Fix: alias all columns explicitly in the homes1 fallback.
*/

CREATE OR REPLACE FUNCTION get_random_home(
  p_date date DEFAULT NULL,
  p_state text DEFAULT NULL,
  p_county_name text DEFAULT NULL,
  p_city text DEFAULT NULL
)
RETURNS TABLE (
  id text, date date, content text, county text, state text, county_name text,
  image_url text, image_url2 text, image_url3 text, listing_url text,
  created_at timestamptz, source text
)
LANGUAGE plpgsql SECURITY DEFINER STABLE SET search_path = public AS $$
DECLARE
  v_count bigint;
  v_offset bigint;
  v_state_table_exists boolean;
  v_sql text;
BEGIN
  -- 1. homes1 by date
  IF p_date IS NOT NULL THEN
    SELECT count(*) INTO v_count FROM homes1 h
    WHERE h.image_url IS NOT NULL AND h.date = p_date
      AND (p_city IS NULL OR h.county ILIKE p_city)
      AND (p_state IS NULL OR (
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
        END = p_state
      ));
    IF v_count > 0 THEN
      v_offset := floor(random() * v_count);
      RETURN QUERY
      SELECT h.id::text, h.date::date AS dt, h.content AS ctnt, h.county AS cty,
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
        END AS st,
        h.county AS cty_name, h.image_url AS img1, h.image_url2 AS img2, h.image_url3 AS img3,
        h.listing_url AS lurl, h.created_at AS cat, 'homes1'::text AS src
      FROM homes1 h
      WHERE h.image_url IS NOT NULL AND h.date = p_date
        AND (p_city IS NULL OR h.county ILIKE p_city)
        AND (p_state IS NULL OR (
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
          END = p_state
        ))
      OFFSET v_offset LIMIT 1;
      IF FOUND THEN RETURN; END IF;
    END IF;
  END IF;

  -- 2. homes1 any date for the city
  IF p_city IS NOT NULL THEN
    SELECT count(*) INTO v_count FROM homes1 h
    WHERE h.image_url IS NOT NULL
      AND (p_city IS NULL OR h.county ILIKE p_city)
      AND (p_state IS NULL OR (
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
        END = p_state
      ));
    IF v_count > 0 THEN
      v_offset := floor(random() * v_count);
      RETURN QUERY
      SELECT h.id::text, h.date::date AS dt, h.content AS ctnt, h.county AS cty,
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
        END AS st,
        h.county AS cty_name, h.image_url AS img1, h.image_url2 AS img2, h.image_url3 AS img3,
        h.listing_url AS lurl, h.created_at AS cat, 'homes1'::text AS src
      FROM homes1 h
      WHERE h.image_url IS NOT NULL
        AND (p_city IS NULL OR h.county ILIKE p_city)
        AND (p_state IS NULL OR (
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
          END = p_state
        ))
      OFFSET v_offset LIMIT 1;
      IF FOUND THEN RETURN; END IF;
    END IF;
  END IF;

  -- 3. homes2 (Alaska)
  SELECT count(*) INTO v_count FROM homes2 h2
  WHERE h2."streetviewurl1" IS NOT NULL
    AND (p_state IS NULL OR h2."State" = p_state)
    AND (p_county_name IS NULL OR h2."County" = p_county_name)
    AND (p_city IS NULL OR h2."Inc_Muni" ILIKE p_city);
  IF v_count > 0 THEN
    v_offset := floor(random() * v_count);
    RETURN QUERY SELECT h2.id::text, NULL::date,
      COALESCE(h2."Property_Type", 'Residential') || ' property at ' || COALESCE(h2."Full_Address", 'Unknown address') ||
        CASE WHEN h2."Lot_Size" IS NOT NULL AND h2."Lot_Size" != '' THEN ' on a ' || h2."Lot_Size" || ' sq ft lot' ELSE '' END ||
        '. Appraised at $' || TO_CHAR(COALESCE(h2."Appraised_Total_Value", 0), 'FM999,999,999') ||
        '. Property class: ' || COALESCE(h2."Land_Use", 'Unknown') ||
        '. Located in ' || COALESCE(h2."Inc_Muni", 'Unknown') || ', ' || COALESCE(h2."State", 'Unknown') ||
        ' (' || COALESCE(h2."County", 'Unknown') || ').',
      COALESCE(h2."Inc_Muni", 'Unknown'), COALESCE(h2."State", 'Unknown'), COALESCE(h2."County", 'Unknown'),
      h2."streetviewurl1", h2."streetviewurl2", h2."streetviewurl3", NULL::text, h2."DateUpdate", 'homes2'::text
    FROM homes2 h2
    WHERE h2."streetviewurl1" IS NOT NULL
      AND (p_state IS NULL OR h2."State" = p_state)
      AND (p_county_name IS NULL OR h2."County" = p_county_name)
      AND (p_city IS NULL OR h2."Inc_Muni" ILIKE p_city)
    OFFSET v_offset LIMIT 1;
    IF FOUND THEN RETURN; END IF;
  END IF;

  -- 4. homes3 (Utah)
  SELECT count(*) INTO v_count FROM homes3 h3
  WHERE h3."streetviewurl1" IS NOT NULL
    AND (p_state IS NULL OR h3."State" = p_state)
    AND (p_county_name IS NULL OR h3."County" = p_county_name)
    AND (p_city IS NULL OR h3."Inc_Muni" ILIKE p_city);
  IF v_count > 0 THEN
    v_offset := floor(random() * v_count);
    RETURN QUERY SELECT h3.id::text, NULL::date,
      'Property at ' || COALESCE(h3."Full_Address", 'Unknown address') ||
        CASE WHEN h3."OWN_TYPE" IS NOT NULL THEN '. Ownership: ' || h3."OWN_TYPE" ELSE '' END ||
        '. Parcel year: ' || COALESCE(h3."ParcelYear"::text, 'Unknown') ||
        '. Located in ' || COALESCE(h3."Inc_Muni", 'Unknown') || ', ' || COALESCE(h3."State", 'Unknown') ||
        ' (' || COALESCE(h3."County", 'Unknown') || ' County).',
      COALESCE(h3."Inc_Muni", 'Unknown'), COALESCE(h3."State", 'Unknown'), COALESCE(h3."County", 'Unknown'),
      h3."streetviewurl1", h3."streetviewurl2", h3."streetviewurl3", NULL::text, h3."DateUpdate", 'homes3'::text
    FROM homes3 h3
    WHERE h3."streetviewurl1" IS NOT NULL
      AND (p_state IS NULL OR h3."State" = p_state)
      AND (p_county_name IS NULL OR h3."County" = p_county_name)
      AND (p_city IS NULL OR h3."Inc_Muni" ILIKE p_city)
    OFFSET v_offset LIMIT 1;
    IF FOUND THEN RETURN; END IF;
  END IF;

  -- 5. homes4 Part A (CO+UT)
  SELECT count(*) INTO v_count FROM homes4 h4
  WHERE h4."streetviewurl1" IS NOT NULL AND h4."State" IS NOT NULL
    AND (p_state IS NULL OR h4."State" = p_state)
    AND (p_county_name IS NULL OR h4."County" = p_county_name)
    AND (p_city IS NULL OR h4."Inc_Muni" ILIKE p_city);
  IF v_count > 0 THEN
    v_offset := floor(random() * v_count);
    RETURN QUERY SELECT h4.id::text, NULL::date,
      'Property at ' || COALESCE(h4."Full_Address", 'Unknown address') ||
        '. Located in ' || COALESCE(h4."Inc_Muni", 'Unknown') || ', ' || COALESCE(h4."State", 'Unknown') ||
        ' (' || COALESCE(h4."County", 'Unknown') || ' County).',
      COALESCE(h4."Inc_Muni", 'Unknown'), COALESCE(h4."State", 'Unknown'), COALESCE(h4."County", 'Unknown'),
      h4."streetviewurl1", h4."streetviewurl2", h4."streetviewurl3", NULL::text, h4."DateUpdate", 'homes4'::text
    FROM homes4 h4
    WHERE h4."streetviewurl1" IS NOT NULL AND h4."State" IS NOT NULL
      AND (p_state IS NULL OR h4."State" = p_state)
      AND (p_county_name IS NULL OR h4."County" = p_county_name)
      AND (p_city IS NULL OR h4."Inc_Muni" ILIKE p_city)
    OFFSET v_offset LIMIT 1;
    IF FOUND THEN RETURN; END IF;
  END IF;

  -- 6. homes4 Part B (other states)
  SELECT count(*) INTO v_count FROM homes4 h4
  WHERE h4."streetviewurl1" IS NOT NULL AND h4."State" IS NULL AND h4."STATE" IS NOT NULL
    AND (p_state IS NULL OR h4."STATE" = p_state)
    AND (p_county_name IS NULL OR h4."County" = p_county_name)
    AND (p_city IS NULL OR h4."CITY" ILIKE p_city);
  IF v_count > 0 THEN
    v_offset := floor(random() * v_count);
    RETURN QUERY SELECT h4.id::text, NULL::date,
      'Property at ' || COALESCE(h4."Full_Address", 'Unknown address') ||
        '. Located in ' || COALESCE(h4."CITY", 'Unknown') || ', ' || COALESCE(h4."STATE", 'Unknown') ||
        ' (' || COALESCE(h4."County", 'Unknown') || ' County).',
      COALESCE(h4."CITY", 'Unknown'), COALESCE(h4."STATE", 'Unknown'), COALESCE(h4."County", 'Unknown'),
      h4."streetviewurl1", h4."streetviewurl2", h4."streetviewurl3", NULL::text, h4."DateUpdate", 'homes4'::text
    FROM homes4 h4
    WHERE h4."streetviewurl1" IS NOT NULL AND h4."State" IS NULL AND h4."STATE" IS NOT NULL
      AND (p_state IS NULL OR h4."STATE" = p_state)
      AND (p_county_name IS NULL OR h4."County" = p_county_name)
      AND (p_city IS NULL OR h4."CITY" ILIKE p_city)
    OFFSET v_offset LIMIT 1;
    IF FOUND THEN RETURN; END IF;
  END IF;

  -- 7. State table matching p_state (dynamic)
  IF p_state IS NOT NULL THEN
    SELECT EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema = 'public' AND table_name = p_state)
    INTO v_state_table_exists;
    IF v_state_table_exists THEN
      v_sql := format('SELECT count(*) FROM %I WHERE "streetview1" IS NOT NULL AND "State" = %L', p_state, p_state);
      BEGIN
        EXECUTE v_sql INTO v_count;
        IF v_count > 0 THEN
          v_offset := floor(random() * v_count);
          v_sql := format(
            'SELECT t.id::text, NULL::date, ' ||
            '''Property at '' || COALESCE(t."StNam_Full", ''Unknown'') || ' ||
            '''. Located in '' || COALESCE(t."Inc_Muni", ''Unknown'') || '', '' || COALESCE(t."State", ''Unknown'') || ' ||
            ''' ('' || COALESCE(t."County", ''Unknown'') || '' County).'', ' ||
            'COALESCE(t."Inc_Muni", ''Unknown''), COALESCE(t."State", ''Unknown''), COALESCE(t."County", ''Unknown''), ' ||
            't."streetview1", t."streetview2", t."streetview3", NULL::text, t."DateUpdate", %L::text ' ||
            'FROM %I t WHERE t."streetview1" IS NOT NULL AND t."State" = %L ' ||
            'OFFSET %s LIMIT 1',
            p_state, p_state, v_offset
          );
          RETURN QUERY EXECUTE v_sql;
          IF FOUND THEN RETURN; END IF;
        END IF;
      EXCEPTION WHEN OTHERS THEN NULL;
      END;
    END IF;
  END IF;

  -- 8. Global fallback: any home with a photo from any source
  SELECT count(*) INTO v_count FROM homes1 h WHERE h.image_url IS NOT NULL;
  IF v_count > 0 THEN
    v_offset := floor(random() * v_count);
    RETURN QUERY SELECT h.id::text, h.date::date AS dt, h.content AS ctnt, h.county AS cty,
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
      END AS st,
      h.county AS cty_name, h.image_url AS img1, h.image_url2 AS img2, h.image_url3 AS img3,
      h.listing_url AS lurl, h.created_at AS cat, 'homes1'::text AS src
    FROM homes1 h
    WHERE h.image_url IS NOT NULL
    ORDER BY h.date DESC
    OFFSET v_offset LIMIT 1;
    IF FOUND THEN RETURN; END IF;
  END IF;

  SELECT count(*) INTO v_count FROM homes2 h2 WHERE h2."streetviewurl1" IS NOT NULL;
  IF v_count > 0 THEN
    v_offset := floor(random() * v_count);
    RETURN QUERY SELECT h2.id::text, NULL::date,
      'Property at ' || COALESCE(h2."Full_Address", 'Unknown address') ||
        '. Located in ' || COALESCE(h2."Inc_Muni", 'Unknown') || ', ' || COALESCE(h2."State", 'Unknown') || '.',
      COALESCE(h2."Inc_Muni", 'Unknown'), COALESCE(h2."State", 'Unknown'), COALESCE(h2."County", 'Unknown'),
      h2."streetviewurl1", h2."streetviewurl2", h2."streetviewurl3", NULL::text, h2."DateUpdate", 'homes2'::text
    FROM homes2 h2
    WHERE h2."streetviewurl1" IS NOT NULL
    OFFSET v_offset LIMIT 1;
    IF FOUND THEN RETURN; END IF;
  END IF;

  SELECT count(*) INTO v_count FROM homes3 h3 WHERE h3."streetviewurl1" IS NOT NULL;
  IF v_count > 0 THEN
    v_offset := floor(random() * v_count);
    RETURN QUERY SELECT h3.id::text, NULL::date,
      'Property at ' || COALESCE(h3."Full_Address", 'Unknown address') ||
        '. Located in ' || COALESCE(h3."Inc_Muni", 'Unknown') || ', ' || COALESCE(h3."State", 'Unknown') || '.',
      COALESCE(h3."Inc_Muni", 'Unknown'), COALESCE(h3."State", 'Unknown'), COALESCE(h3."County", 'Unknown'),
      h3."streetviewurl1", h3."streetviewurl2", h3."streetviewurl3", NULL::text, h3."DateUpdate", 'homes3'::text
    FROM homes3 h3
    WHERE h3."streetviewurl1" IS NOT NULL
    OFFSET v_offset LIMIT 1;
    IF FOUND THEN RETURN; END IF;
  END IF;

  SELECT count(*) INTO v_count FROM homes4 h4 WHERE h4."streetviewurl1" IS NOT NULL;
  IF v_count > 0 THEN
    v_offset := floor(random() * v_count);
    RETURN QUERY SELECT h4.id::text, NULL::date,
      'Property at ' || COALESCE(h4."Full_Address", 'Unknown address') ||
        '. Located in ' || COALESCE(h4."Inc_Muni", h4."CITY") || ', ' || COALESCE(h4."State", h4."STATE") || '.',
      COALESCE(h4."Inc_Muni", h4."CITY"),
      COALESCE(h4."State", h4."STATE"),
      COALESCE(h4."County", 'Unknown'),
      h4."streetviewurl1", h4."streetviewurl2", h4."streetviewurl3", NULL::text, h4."DateUpdate", 'homes4'::text
    FROM homes4 h4
    WHERE h4."streetviewurl1" IS NOT NULL
    OFFSET v_offset LIMIT 1;
    IF FOUND THEN RETURN; END IF;
  END IF;

  RETURN;
END;
$$;
GRANT EXECUTE ON FUNCTION get_random_home(date, text, text, text) TO anon, authenticated;

NOTIFY pgrst, 'reload schema';
