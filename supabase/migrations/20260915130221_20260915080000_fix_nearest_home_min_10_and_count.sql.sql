/*
# Fix nearest-home to require 10+ homes, and count only photo-available listings

## Summary
1. Rewrites `get_nearest_home(lat, lon)` to find the nearest **city** with at
   least 10 homes (combined across homes2 and homes3), then returns a random
   home from that city. Previously it returned the single closest parcel,
   which could be an isolated property in a city with only 1 home.
2. Rewrites `get_total_homes_count` to count only listings that have a photo
   (image_url IS NOT NULL for homes, streetviewurl1 IS NOT NULL for homes2
   and homes3), so the Box1 counter reflects homes that can actually be shown.

## Security
- Both functions remain SECURITY DEFINER and read-only.
- EXECUTE remains granted to anon + authenticated.
- No tables or rows modified.
*/

CREATE OR REPLACE FUNCTION get_total_homes_count()
RETURNS bigint
LANGUAGE sql SECURITY DEFINER STABLE SET search_path = public
AS $$
  SELECT
    (SELECT count(*) FROM homes WHERE image_url IS NOT NULL) +
    (SELECT count(*) FROM homes2 WHERE "streetviewurl1" IS NOT NULL) +
    (SELECT count(*) FROM homes3 WHERE "streetviewurl1" IS NOT NULL);
$$;

GRANT EXECUTE ON FUNCTION get_total_homes_count() TO anon, authenticated;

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
  v_state text;
  v_count bigint;
  v_offset bigint;
BEGIN
  IF p_lat IS NULL OR p_lon IS NULL THEN RETURN; END IF;

  -- Find the nearest city (by centroid) with at least 10 photo-available homes
  -- across homes2 + homes3 combined.
  WITH city_counts AS (
    SELECT
      lower(city) AS city_key,
      state,
      avg("Latitude") AS lat,
      avg("Longitude") AS lon,
      count(*) AS cnt
    FROM homes2
    WHERE "streetviewurl1" IS NOT NULL AND city IS NOT NULL AND "Latitude" IS NOT NULL
    GROUP BY lower(city), state

    UNION ALL

    SELECT
      lower(city) AS city_key,
      "State" AS state,
      avg("Latitude") AS lat,
      avg("Longitude") AS lon,
      count(*) AS cnt
    FROM homes3
    WHERE "streetviewurl1" IS NOT NULL AND city IS NOT NULL AND "Latitude" IS NOT NULL
    GROUP BY lower(city), "State"
  ),
  combined AS (
    SELECT city_key, state, avg(lat) AS lat, avg(lon) AS lon, sum(cnt) AS cnt
    FROM city_counts
    GROUP BY city_key, state
    HAVING sum(cnt) >= 10
  )
  SELECT city_key, state INTO v_city, v_state
  FROM combined
  ORDER BY POWER(lat - p_lat, 2) + POWER(lon - p_lon, 2) ASC
  LIMIT 1;

  IF v_city IS NULL THEN RETURN; END IF;

  -- Count matching homes across both tables for this city
  SELECT count(*) INTO v_count
  FROM (
    SELECT 1 FROM homes2
    WHERE "streetviewurl1" IS NOT NULL AND lower(city) = v_city AND state = v_state
    UNION ALL
    SELECT 1 FROM homes3
    WHERE "streetviewurl1" IS NOT NULL AND lower(city) = v_city AND "State" = v_state
  ) sub;

  IF v_count = 0 THEN RETURN; END IF;

  v_offset := floor(random() * v_count);

  -- Try homes2 first if it has rows for this city
  DECLARE
    v_h2_count bigint;
    v_row RECORD;
  BEGIN
    SELECT count(*) INTO v_h2_count
    FROM homes2
    WHERE "streetviewurl1" IS NOT NULL AND lower(city) = v_city AND state = v_state;

    IF v_offset < v_h2_count THEN
      SELECT * INTO v_row
      FROM homes2
      WHERE "streetviewurl1" IS NOT NULL AND lower(city) = v_city AND state = v_state
      ORDER BY id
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

    -- Otherwise pick from homes3
    SELECT * INTO v_row
    FROM homes3
    WHERE "streetviewurl1" IS NOT NULL AND lower(city) = v_city AND "State" = v_state
    ORDER BY id
    OFFSET (v_offset - v_h2_count) LIMIT 1;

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
      RETURN;
    END IF;
  END;
END;
$$;

GRANT EXECUTE ON FUNCTION get_nearest_home(double precision, double precision) TO anon, authenticated;
NOTIFY pgrst, 'reload schema';
