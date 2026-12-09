/*
# Fix get_nearest_home using EXECUTE dynamic SQL

## Summary
PL/pgSQL output column `state` was silently interfering with variable
resolution inside the function body, causing it to always return empty.
This rewrite uses EXECUTE ... INTO for the city lookup query, which
bypasses PL/pgSQL's variable resolution entirely.

## Security
- Function remains SECURITY DEFINER.
- EXECUTE remains granted to anon + authenticated.
- No tables or rows modified.
*/

CREATE OR REPLACE FUNCTION get_nearest_home(
  p_lat double precision,
  p_lon double precision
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
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path = public
AS $$
DECLARE
  v_city text;
  v_state_code text;
  v_count bigint;
  v_offset bigint;
  v_h2_count bigint;
  v_row RECORD;
BEGIN
  IF p_lat IS NULL OR p_lon IS NULL THEN RETURN; END IF;

  EXECUTE format($q$
    SELECT city_key, st_code
    FROM (
      SELECT city_key, st_code,
        sum(cnt) AS total_cnt,
        avg(lat) AS avg_lat,
        avg(lon) AS avg_lon
      FROM (
        SELECT lower(h2.city) AS city_key, h2.state AS st_code,
          avg(h2."Latitude") AS lat, avg(h2."Longitude") AS lon, count(*) AS cnt
        FROM homes2 h2
        WHERE h2."streetviewurl1" IS NOT NULL AND h2.city IS NOT NULL AND h2."Latitude" IS NOT NULL
        GROUP BY lower(h2.city), h2.state
        UNION ALL
        SELECT lower(h3.city) AS city_key, h3."State" AS st_code,
          avg(h3."Latitude") AS lat, avg(h3."Longitude") AS lon, count(*) AS cnt
        FROM homes3 h3
        WHERE h3."streetviewurl1" IS NOT NULL AND h3.city IS NOT NULL AND h3."Latitude" IS NOT NULL
        GROUP BY lower(h3.city), h3."State"
      ) raw
      GROUP BY city_key, st_code
      HAVING sum(cnt) >= 10
    ) agg
    ORDER BY POWER(avg_lat - %s, 2) + POWER(avg_lon - %s, 2) ASC
    LIMIT 1
  $q$, p_lat, p_lon)
  INTO v_city, v_state_code;

  IF v_city IS NULL THEN RETURN; END IF;

  EXECUTE format($q$
    SELECT count(*) FROM homes2 h2
    WHERE h2."streetviewurl1" IS NOT NULL AND lower(h2.city) = %L AND h2.state = %L
  $q$, v_city, v_state_code)
  INTO v_h2_count;

  EXECUTE format($q$
    SELECT count(*) FROM (
      SELECT 1 FROM homes2 h2 WHERE h2."streetviewurl1" IS NOT NULL AND lower(h2.city) = %L AND h2.state = %L
      UNION ALL
      SELECT 1 FROM homes3 h3 WHERE h3."streetviewurl1" IS NOT NULL AND lower(h3.city) = %L AND h3."State" = %L
    ) sub
  $q$, v_city, v_state_code, v_city, v_state_code)
  INTO v_count;

  IF v_count = 0 THEN RETURN; END IF;

  v_offset := floor(random() * v_count);

  IF v_offset < v_h2_count THEN
    EXECUTE format($q$
      SELECT * FROM homes2 h2
      WHERE h2."streetviewurl1" IS NOT NULL AND lower(h2.city) = %L AND h2.state = %L
      ORDER BY h2.id OFFSET %s LIMIT 1
    $q$, v_city, v_state_code, v_offset)
    INTO v_row;

    IF v_row IS NOT NULL THEN
      RETURN QUERY SELECT
        v_row.id::text, NULL::date,
        COALESCE(v_row."Property_Type", 'Residential') || ' property at ' ||
          COALESCE(v_row."Full_Address", 'Unknown address') ||
          CASE WHEN v_row."Lot_Size" IS NOT NULL AND v_row."Lot_Size" != ''
            THEN ' on a ' || v_row."Lot_Size" || ' sq ft lot' ELSE '' END ||
          '. Appraised at $' || TO_CHAR(COALESCE(v_row."Appraised_Total_Value", 0), 'FM999,999,999') ||
          '. Property class: ' || COALESCE(v_row."Land_Use", 'Unknown') ||
          '. Located in ' || COALESCE(v_row.city, 'Unknown') || ', ' || COALESCE(v_row.state, 'Unknown') ||
          ' (' || COALESCE(v_row.county, 'Unknown') || ').',
        COALESCE(v_row.city, 'Unknown'), COALESCE(v_row.state, 'Unknown'), COALESCE(v_row.county, 'Unknown'),
        v_row."streetviewurl1", v_row."streetviewurl2", v_row."streetviewurl3", NULL::text, v_row."DateUpdate",
        'homes2'::text;
      RETURN;
    END IF;
  END IF;

  EXECUTE format($q$
    SELECT * FROM homes3 h3
    WHERE h3."streetviewurl1" IS NOT NULL AND lower(h3.city) = %L AND h3."State" = %L
    ORDER BY h3.id OFFSET %s LIMIT 1
  $q$, v_city, v_state_code, GREATEST(v_offset - v_h2_count, 0))
  INTO v_row;

  IF v_row IS NOT NULL THEN
    RETURN QUERY SELECT
      v_row.id::text, NULL::date,
      'Property at ' || COALESCE(v_row."Full_Address", 'Unknown address') ||
        CASE WHEN v_row."Lot_Size" IS NOT NULL AND v_row."Lot_Size" != ''
          THEN ' on a ' || v_row."Lot_Size" || ' sq ft lot' ELSE '' END ||
        CASE WHEN v_row."Appraised_Total_Value" IS NOT NULL AND v_row."Appraised_Total_Value" != ''
          THEN '. Appraised at $' || v_row."Appraised_Total_Value" ELSE '' END ||
        '. Property type: ' || COALESCE(v_row."Property_Type", 'Unknown') ||
        '. Located in ' || COALESCE(v_row.city, 'Unknown') || ', ' || COALESCE(v_row."State", 'Unknown') ||
        ' (' || COALESCE(v_row.county, 'Unknown') || ' County).',
      COALESCE(v_row.city, 'Unknown'), COALESCE(v_row."State", 'Unknown'), COALESCE(v_row.county, 'Unknown'),
      v_row."streetviewurl1", v_row."streetviewurl2", v_row."streetviewurl3", NULL::text, v_row."DateUpdate",
      'homes3'::text;
  END IF;
END;
$$;

GRANT EXECUTE ON FUNCTION get_nearest_home(double precision, double precision) TO anon, authenticated;
NOTIFY pgrst, 'reload schema';
