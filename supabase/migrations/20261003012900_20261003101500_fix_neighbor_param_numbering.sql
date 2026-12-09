/*
# Fix neighbor home parameter numbering after city removal

1. Purpose
- The previous migration removed the Post_City filter ($3) but left $9 referencing the source column, causing a "no parameter $9" error.
- Renumber parameters sequentially: $1=date, $2=county, $3=current_oid, $4='', $5=' ', $6=', ', $7=date_format, $8=source_label.

2. Modified function
- `get_neighbor_home(state, county, city, current_oid, direction)`: fix USING clause and parameter references.

3. Security
- No security changes.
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
         concat(COALESCE("AddNo_Full"::text, $4), $5, COALESCE("StNam_Full", $4), $6, COALESCE("Post_City", $4), $6, COALESCE("State", $4), $5, COALESCE("Zip_Code"::text, $4)),
         COALESCE("Post_City", $4),
         COALESCE("State", $4),
         COALESCE("County", $4),
         NULL::text,
         NULL::text,
         NULL::text,
         NULL::text,
         to_char(now(), $7::text),
         $8::text,
         "Latitude",
         "Longitude"
       FROM %I
       WHERE "County" LIKE $2 || ''%%''
         AND "Latitude" IS NOT NULL
         AND "Longitude" IS NOT NULL
         AND ($3::bigint IS NULL OR "OID_" > $3::bigint)
       ORDER BY "OID_"
       LIMIT 1',
      v_state
    ) USING v_date, v_county, v_oid, '', ' ', ', ', 'YYYY-MM-DD"T"HH24:MI:SS', 'homes1';
  ELSE
    RETURN QUERY EXECUTE format(
      'SELECT
         "OID_"::text,
         $1::text,
         concat(COALESCE("AddNo_Full"::text, $4), $5, COALESCE("StNam_Full", $4), $6, COALESCE("Post_City", $4), $6, COALESCE("State", $4), $5, COALESCE("Zip_Code"::text, $4)),
         COALESCE("Post_City", $4),
         COALESCE("State", $4),
         COALESCE("County", $4),
         NULL::text,
         NULL::text,
         NULL::text,
         NULL::text,
         to_char(now(), $7::text),
         $8::text,
         "Latitude",
         "Longitude"
       FROM %I
       WHERE "County" LIKE $2 || ''%%''
         AND "Latitude" IS NOT NULL
         AND "Longitude" IS NOT NULL
         AND ($3::bigint IS NULL OR "OID_" < $3::bigint)
       ORDER BY "OID_" DESC
       LIMIT 1',
      v_state
    ) USING v_date, v_county, v_oid, '', ' ', ', ', 'YYYY-MM-DD"T"HH24:MI:SS', 'homes1';
  END IF;
END;
$func$;

GRANT EXECUTE ON FUNCTION get_neighbor_home(text, text, text, text, integer) TO anon, authenticated;