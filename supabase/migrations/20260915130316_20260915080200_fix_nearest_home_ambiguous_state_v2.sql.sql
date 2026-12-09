/*
# Fix ambiguous state column in get_nearest_home (v2)

## Summary
The function's RETURN TABLE declares a `state` column, which PL/pgSQL treats
as a variable in the body. This conflicts with bare `state` references to the
homes2 table column. This migration qualifies all homes2 column references
with the `h2` table alias to disambiguate.

## Security
- Function remains SECURITY DEFINER and read-only.
- EXECUTE remains granted to anon + authenticated.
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
LANGUAGE plpgsql SECURITY DEFINER STABLE SET search_path = public
AS $$
DECLARE
  v_city text;
  v_st text;
  v_count bigint;
  v_offset bigint;
  v_h2_count bigint;
  v_row RECORD;
BEGIN
  IF p_lat IS NULL OR p_lon IS NULL THEN RETURN; END IF;

  WITH city_counts AS (
    SELECT lower(h2.city) AS city_key, h2.state AS st,
      avg(h2."Latitude") AS lat, avg(h2."Longitude") AS lon, count(*) AS cnt
    FROM homes2 h2
    WHERE h2."streetviewurl1" IS NOT NULL AND h2.city IS NOT NULL AND h2."Latitude" IS NOT NULL
    GROUP BY lower(h2.city), h2.state

    UNION ALL

    SELECT lower(h3.city) AS city_key, h3."State" AS st,
      avg(h3."Latitude") AS lat, avg(h3."Longitude") AS lon, count(*) AS cnt
    FROM homes3 h3
    WHERE h3."streetviewurl1" IS NOT NULL AND h3.city IS NOT NULL AND h3."Latitude" IS NOT NULL
    GROUP BY lower(h3.city), h3."State"
  ),
  combined AS (
    SELECT city_key, st, avg(lat) AS lat, avg(lon) AS lon, sum(cnt) AS cnt
    FROM city_counts
    GROUP BY city_key, st
    HAVING sum(cnt) >= 10
  )
  SELECT city_key, st INTO v_city, v_st
  FROM combined
  ORDER BY POWER(lat - p_lat, 2) + POWER(lon - p_lon, 2) ASC
  LIMIT 1;

  IF v_city IS NULL THEN RETURN; END IF;

  SELECT count(*) INTO v_h2_count
  FROM homes2 h2
  WHERE h2."streetviewurl1" IS NOT NULL AND lower(h2.city) = v_city AND h2.state = v_st;

  SELECT count(*) INTO v_count
  FROM (
    SELECT 1 FROM homes2 h2 WHERE h2."streetviewurl1" IS NOT NULL AND lower(h2.city) = v_city AND h2.state = v_st
    UNION ALL
    SELECT 1 FROM homes3 h3 WHERE h3."streetviewurl1" IS NOT NULL AND lower(h3.city) = v_city AND h3."State" = v_st
  ) sub;

  IF v_count = 0 THEN RETURN; END IF;

  v_offset := floor(random() * v_count);

  IF v_offset < v_h2_count THEN
    SELECT * INTO v_row
    FROM homes2 h2
    WHERE h2."streetviewurl1" IS NOT NULL AND lower(h2.city) = v_city AND h2.state = v_st
    ORDER BY h2.id
    OFFSET v_offset LIMIT 1;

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

  SELECT * INTO v_row
  FROM homes3 h3
  WHERE h3."streetviewurl1" IS NOT NULL AND lower(h3.city) = v_city AND h3."State" = v_st
  ORDER BY h3.id
  OFFSET GREATEST(v_offset - v_h2_count, 0) LIMIT 1;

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
