/*
# Update neighbor home: county-only navigation, require lat/lon

1. Purpose
- Cities are not indexed in the source tables (all "Not stated" in MA), so browsing by city is meaningless.
- Navigate prev/next by county only, ignoring the city parameter.
- Require non-null Latitude and Longitude so Street View images can be generated from coordinates.

2. Modified function
- `get_neighbor_home(state, county, city, current_oid, direction)`: drop Post_City filter, add Latitude/Longitude NOT NULL filter, keep County LIKE for index use.

3. Security
- No security changes. Function remains SECURITY DEFINER, executable by anon and authenticated.
*/

CREATE OR REPLACE FUNCTION get_neighbor_home(
  p_state text DEFAULT NULL,
  p_county_name text DEFAULT NULL,
  p_city text DEFAULT NULL,
  p_current_oid text DEFAULT NULL,
  p_direction integer DEFAULT 1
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
  longitude double precision
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $func$
DECLARE
  v_state text;
  v_county text;
  v_table_exists boolean;
  v_date text;
  v_oid bigint;
BEGIN
  v_date := to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD');

  IF p_state IS NULL THEN RETURN; END IF;
  v_state := upper(trim(p_state));

  SELECT EXISTS (
    SELECT 1 FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name = v_state
  ) INTO v_table_exists;
  IF NOT v_table_exists THEN RETURN; END IF;

  v_county := p_county_name;

  IF p_current_oid IS NOT NULL AND p_current_oid ~ '^[0-9]+$' THEN
    v_oid := p_current_oid::bigint;
  ELSE
    v_oid := NULL;
  END IF;

  IF p_direction >= 0 THEN
    RETURN QUERY EXECUTE format(
      'SELECT
         "OID_"::text,
         $1::text,
         concat(COALESCE("AddNo_Full"::text, $5), $6, COALESCE("StNam_Full", $5), $7, COALESCE("Post_City", $5), $7, COALESCE("State", $5), $6, COALESCE("Zip_Code"::text, $5)),
         COALESCE("Post_City", $5),
         COALESCE("State", $5),
         COALESCE("County", $5),
         NULL::text,
         NULL::text,
         NULL::text,
         NULL::text,
         to_char(now(), $8::text),
         $9::text,
         "Latitude",
         "Longitude"
       FROM %I
       WHERE "County" LIKE $2 || ''%%''
         AND "Latitude" IS NOT NULL
         AND "Longitude" IS NOT NULL
         AND ($4::bigint IS NULL OR "OID_" > $4::bigint)
       ORDER BY "OID_"
       LIMIT 1',
      v_state
    ) USING v_date, v_county, v_oid, '', ' ', ', ', 'YYYY-MM-DD"T"HH24:MI:SS', 'homes1';
  ELSE
    RETURN QUERY EXECUTE format(
      'SELECT
         "OID_"::text,
         $1::text,
         concat(COALESCE("AddNo_Full"::text, $5), $6, COALESCE("StNam_Full", $5), $7, COALESCE("Post_City", $5), $7, COALESCE("State", $5), $6, COALESCE("Zip_Code"::text, $5)),
         COALESCE("Post_City", $5),
         COALESCE("State", $5),
         COALESCE("County", $5),
         NULL::text,
         NULL::text,
         NULL::text,
         NULL::text,
         to_char(now(), $8::text),
         $9::text,
         "Latitude",
         "Longitude"
       FROM %I
       WHERE "County" LIKE $2 || ''%%''
         AND "Latitude" IS NOT NULL
         AND "Longitude" IS NOT NULL
         AND ($4::bigint IS NULL OR "OID_" < $4::bigint)
       ORDER BY "OID_" DESC
       LIMIT 1',
      v_state
    ) USING v_date, v_county, v_oid, '', ' ', ', ', 'YYYY-MM-DD"T"HH24:MI:SS', 'homes1';
  END IF;
END;
$func$;

GRANT EXECUTE ON FUNCTION get_neighbor_home(text, text, text, text, integer) TO anon, authenticated;