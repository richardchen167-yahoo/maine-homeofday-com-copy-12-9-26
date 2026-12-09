/*
# Optimize proximity search: bounding-box pre-filter instead of GiST index

## Purpose
The proximity search in search_homes uses earth_distance() on every TX row,
causing a full table scan. A GiST index would fix this but takes too long to
build on 1.4M rows within migration timeout limits.

## Fix
Add a bounding-box pre-filter using simple latitude/longitude range comparisons
(<, >) before the expensive earth_distance() call. This reduces the candidate
set from 1.4M rows to a few hundred before the distance calculation runs.
*/

CREATE OR REPLACE FUNCTION search_homes(
  p_term text,
  p_state text DEFAULT NULL,
  p_limit integer DEFAULT 12,
  p_lat double precision DEFAULT NULL,
  p_lon double precision DEFAULT NULL,
  p_radius integer DEFAULT 50000
)
RETURNS TABLE (
  id text,
  date text,
  content text,
  county text,
  state text,
  county_name text,
  image_url text,
  image_url2 text,
  image_url3 text,
  listing_url text,
  created_at text,
  source text,
  latitude double precision,
  longitude double precision,
  distance double precision
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $func$
DECLARE
  v_state text;
  v_table_exists boolean;
  v_count bigint;
  v_date text;
  v_ts text;
  v_term_pat text;
  v_has_coords boolean;
  v_lat_min double precision;
  v_lat_max double precision;
  v_lon_min double precision;
  v_lon_max double precision;
  v_lat_rad double precision;
BEGIN
  v_date := to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD');
  v_ts  := to_char(now(), 'YYYY-MM-DD"T"HH24:MI:SS');
  v_term_pat := '%' || p_term || '%';
  v_has_coords := (p_lat IS NOT NULL AND p_lon IS NOT NULL
    AND p_lat BETWEEN -90 AND 90 AND p_lon BETWEEN -180 AND 180);

  IF p_state IS NOT NULL THEN
    v_state := upper(trim(p_state));
  ELSE
    SELECT lc.state INTO v_state
    FROM locations_cache lc
    GROUP BY lc.state
    ORDER BY SUM(lc.listing_count) DESC
    LIMIT 1;
    IF v_state IS NULL THEN RETURN; END IF;
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name = v_state
  ) INTO v_table_exists;
  IF NOT v_table_exists THEN RETURN; END IF;

  -- Branch A: proximity search with bounding-box pre-filter
  IF v_has_coords THEN
    v_lat_rad := radians(p_lat);
    v_lat_min := p_lat - (p_radius / 111000.0);
    v_lat_max := p_lat + (p_radius / 111000.0);
    v_lon_min := p_lon - (p_radius * cos(v_lat_rad) / 111000.0);
    v_lon_max := p_lon + (p_radius * cos(v_lat_rad) / 111000.0);

    RETURN QUERY EXECUTE format(
      $sql$SELECT
        x."OID_"::text AS id,
        $1 AS date,
        concat(COALESCE(x."AddNo_Full"::text, ''), ' ',
               COALESCE(x."StNam_Full", ''), ', ',
               COALESCE(x."Post_City", ''), ', ',
               COALESCE(x."State", ''), ' ',
               COALESCE(x."Zip_Code"::text, '')) AS content,
        COALESCE(x."Post_City", '') AS county,
        COALESCE(x."State", '') AS state,
        COALESCE(x."County", '') AS county_name,
        x."streetview1" AS image_url,
        x."streetview2" AS image_url2,
        x."streetview3" AS image_url3,
        NULL::text AS listing_url,
        $2 AS created_at,
        'homes1'::text AS source,
        x."Latitude" AS latitude,
        x."Longitude" AS longitude,
        earth_distance(ll_to_earth($3, $4), ll_to_earth(x."Latitude", x."Longitude")) AS distance
      FROM %I x
      WHERE x."Latitude" IS NOT NULL AND x."Longitude" IS NOT NULL
        AND x."Latitude" >= $5 AND x."Latitude" <= $6
        AND x."Longitude" >= $7 AND x."Longitude" <= $8
        AND earth_distance(ll_to_earth($3, $4), ll_to_earth(x."Latitude", x."Longitude")) <= $9
      ORDER BY earth_distance(ll_to_earth($3, $4), ll_to_earth(x."Latitude", x."Longitude"))
      LIMIT $10$sql$,
      v_state
    ) USING v_date, v_ts, p_lat, p_lon, v_lat_min, v_lat_max, v_lon_min, v_lon_max, p_radius, p_limit;

    GET DIAGNOSTICS v_count = ROW_COUNT;
    IF v_count > 0 THEN RETURN; END IF;
  END IF;

  -- Branch B: location-name matches via locations_cache (city/county substring)
  RETURN QUERY EXECUTE format(
    $sql$SELECT
      x."OID_"::text AS id,
      $1 AS date,
      concat(COALESCE(x."AddNo_Full"::text, ''), ' ',
             COALESCE(x."StNam_Full", ''), ', ',
             COALESCE(x."Post_City", ''), ', ',
             COALESCE(x."State", ''), ' ',
             COALESCE(x."Zip_Code"::text, '')) AS content,
      COALESCE(x."Post_City", '') AS county,
      COALESCE(x."State", '') AS state,
      COALESCE(x."County", '') AS county_name,
      x."streetview1" AS image_url,
      x."streetview2" AS image_url2,
      x."streetview3" AS image_url3,
      NULL::text AS listing_url,
      $2 AS created_at,
      'homes1'::text AS source,
      x."Latitude" AS latitude,
      x."Longitude" AS longitude,
      NULL::double precision AS distance
    FROM locations_cache lc
    CROSS JOIN LATERAL (
      SELECT *
      FROM %I x
      WHERE x."County" LIKE lc.county_name || '%%'
        AND x."Post_City" LIKE lc.city || '%%'
      ORDER BY x."OID_"
      OFFSET floor(random() * lc.listing_count)::bigint
      LIMIT 1
    ) x
    WHERE lc.state = $3
      AND (lc.city ILIKE $4 OR lc.county_name ILIKE $4)
    ORDER BY
      CASE
        WHEN lower(lc.city) = lower($5) THEN 0
        WHEN lower(lc.county_name) = lower($5) THEN 1
        WHEN lower(lc.city) LIKE lower($5) || '%%' THEN 2
        WHEN lower(lc.county_name) LIKE lower($5) || '%%' THEN 3
        ELSE 4
      END
    LIMIT $6$sql$,
    v_state
  ) USING v_date, v_ts, v_state, v_term_pat, p_term, p_limit;

  GET DIAGNOSTICS v_count = ROW_COUNT;
  IF v_count > 0 THEN RETURN; END IF;

  -- Branch C: trigram-indexed substring search on street name
  RETURN QUERY EXECUTE format(
    $sql$SELECT
      "OID_"::text AS id,
      $1 AS date,
      concat(COALESCE("AddNo_Full"::text, ''), ' ',
             COALESCE("StNam_Full", ''), ', ',
             COALESCE("Post_City", ''), ', ',
             COALESCE("State", ''), ' ',
             COALESCE("Zip_Code"::text, '')) AS content,
      COALESCE("Post_City", '') AS county,
      COALESCE("State", '') AS state,
      COALESCE("County", '') AS county_name,
      "streetview1" AS image_url,
      "streetview2" AS image_url2,
      "streetview3" AS image_url3,
      NULL::text AS listing_url,
      $2 AS created_at,
      'homes1'::text AS source,
      "Latitude" AS latitude,
      "Longitude" AS longitude,
      NULL::double precision AS distance
    FROM %I
    WHERE "StNam_Full" ILIKE $3
    LIMIT $4$sql$,
    v_state
  ) USING v_date, v_ts, v_term_pat, p_limit;

  GET DIAGNOSTICS v_count = ROW_COUNT;
  IF v_count > 0 THEN RETURN; END IF;

  -- Branch D: trigram-indexed substring search on full address expression
  RETURN QUERY EXECUTE format(
    $sql$SELECT
      "OID_"::text AS id,
      $1 AS date,
      concat(COALESCE("AddNo_Full"::text, ''), ' ',
             COALESCE("StNam_Full", ''), ', ',
             COALESCE("Post_City", ''), ', ',
             COALESCE("State", ''), ' ',
             COALESCE("Zip_Code"::text, '')) AS content,
      COALESCE("Post_City", '') AS county,
      COALESCE("State", '') AS state,
      COALESCE("County", '') AS county_name,
      "streetview1" AS image_url,
      "streetview2" AS image_url2,
      "streetview3" AS image_url3,
      NULL::text AS listing_url,
      $2 AS created_at,
      'homes1'::text AS source,
      "Latitude" AS latitude,
      "Longitude" AS longitude,
      NULL::double precision AS distance
    FROM %I
    WHERE (COALESCE("AddNo_Full"::text, '') || ' ' ||
           COALESCE("StNam_Full", '') || ', ' ||
           COALESCE("Post_City", '') || ', ' ||
           COALESCE("State", '') || ' ' ||
           COALESCE("Zip_Code"::text, '')) ILIKE $3
    LIMIT $4$sql$,
    v_state
  ) USING v_date, v_ts, v_term_pat, p_limit;
END;
$func$;

GRANT EXECUTE ON FUNCTION search_homes(text, text, integer, double precision, double precision, integer) TO anon, authenticated;
