/*
# Rewrite get_nearest_home as pure SQL function

## Summary
PL/pgSQL variable scope was conflicting with the RETURN TABLE column named
`state`, causing the function to silently return empty results. This rewrite
uses LANGUAGE SQL instead of PL/pgSQL, eliminating all variable conflicts.

The function:
1. Finds the nearest city (by centroid) with at least 10 photo-available homes
   across homes2 + homes3 combined.
2. Returns a random home from that city.

## Security
- Function is SECURITY DEFINER and read-only.
- EXECUTE granted to anon + authenticated.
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
LANGUAGE sql SECURITY DEFINER STABLE SET search_path = public
AS $$
  WITH nearest_city AS (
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
    ORDER BY POWER(avg_lat - p_lat, 2) + POWER(avg_lon - p_lon, 2) ASC
    LIMIT 1
  ),
  matching_homes AS (
    SELECT
      h2.id::text,
      NULL::date,
      COALESCE(h2."Property_Type", 'Residential') || ' property at ' ||
        COALESCE(h2."Full_Address", 'Unknown address') ||
        CASE WHEN h2."Lot_Size" IS NOT NULL AND h2."Lot_Size" != ''
          THEN ' on a ' || h2."Lot_Size" || ' sq ft lot' ELSE '' END ||
        '. Appraised at $' || TO_CHAR(COALESCE(h2."Appraised_Total_Value", 0), 'FM999,999,999') ||
        '. Property class: ' || COALESCE(h2."Land_Use", 'Unknown') ||
        '. Located in ' || COALESCE(h2.city, 'Unknown') || ', ' || COALESCE(h2.state, 'Unknown') ||
        ' (' || COALESCE(h2.county, 'Unknown') || ').'
        AS content,
      COALESCE(h2.city, 'Unknown') AS county,
      COALESCE(h2.state, 'Unknown') AS state,
      COALESCE(h2.county, 'Unknown') AS county_name,
      h2."streetviewurl1" AS image_url,
      h2."streetviewurl2" AS image_url2,
      h2."streetviewurl3" AS image_url3,
      NULL::text AS listing_url,
      h2."DateUpdate" AS created_at,
      'homes2'::text AS source
    FROM homes2 h2
    CROSS JOIN nearest_city nc
    WHERE h2."streetviewurl1" IS NOT NULL
      AND lower(h2.city) = nc.city_key
      AND h2.state = nc.st_code

    UNION ALL

    SELECT
      h3.id::text,
      NULL::date,
      'Property at ' || COALESCE(h3."Full_Address", 'Unknown address') ||
        CASE WHEN h3."Lot_Size" IS NOT NULL AND h3."Lot_Size" != ''
          THEN ' on a ' || h3."Lot_Size" || ' sq ft lot' ELSE '' END ||
        CASE WHEN h3."Appraised_Total_Value" IS NOT NULL AND h3."Appraised_Total_Value" != ''
          THEN '. Appraised at $' || h3."Appraised_Total_Value" ELSE '' END ||
        '. Property type: ' || COALESCE(h3."Property_Type", 'Unknown') ||
        '. Located in ' || COALESCE(h3.city, 'Unknown') || ', ' || COALESCE(h3."State", 'Unknown') ||
        ' (' || COALESCE(h3.county, 'Unknown') || ' County).'
        AS content,
      COALESCE(h3.city, 'Unknown') AS county,
      COALESCE(h3."State", 'Unknown') AS state,
      COALESCE(h3.county, 'Unknown') AS county_name,
      h3."streetviewurl1" AS image_url,
      h3."streetviewurl2" AS image_url2,
      h3."streetviewurl3" AS image_url3,
      NULL::text AS listing_url,
      h3."DateUpdate" AS created_at,
      'homes3'::text AS source
    FROM homes3 h3
    CROSS JOIN nearest_city nc
    WHERE h3."streetviewurl1" IS NOT NULL
      AND lower(h3.city) = nc.city_key
      AND h3."State" = nc.st_code
  )
  SELECT * FROM matching_homes ORDER BY random() LIMIT 1;
$$;

GRANT EXECUTE ON FUNCTION get_nearest_home(double precision, double precision) TO anon, authenticated;
NOTIFY pgrst, 'reload schema';
