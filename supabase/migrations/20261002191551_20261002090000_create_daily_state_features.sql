/*
# Create daily state-table featured homes

1. Purpose
- Store one featured property for every state/county/city combination on every date.
- Choose a different eligible property on each day using a stable date-based rotation rather than random selection.
- Require a non-empty primary Street View image so the selected listing can be displayed.

2. New tables
- `daily_state_features`
- `feature_date` (date): the day this listing is featured.
- `state` (text): two-letter state code.
- `county_name` (text): source county name.
- `city` (text): source city name.
- `home_id` (text): source table OID_ value.
- `content` (text): display address assembled from the source row.
- `image_url`, `image_url2`, `image_url3` (text): displayable source images.
- `listing_url` (text): source listing URL when available.
- `latitude`, `longitude` (double precision): source coordinates.
- `created_at` (timestamptz): insertion time.

3. New functions
- `refresh_daily_state_features(date)`: scans each two-letter state table and upserts one photo-backed listing per location for the requested date.
- `get_daily_state_feature(date, state, county, city)`: returns one public featured listing for a selected location.

4. Security
- Enable RLS on `daily_state_features`.
- Allow anon and authenticated users to read public feature rows.
- Do not allow browser clients to insert, update, or delete feature rows.
- Grant refresh execution only to service_role; grant read-function execution to anon and authenticated.

5. Important notes
- The rotation is deterministic: the same date and unchanged source data produce the same listing, while consecutive dates advance through eligible listings.
- At least `streetview1` must contain a non-empty URL.
- Historical feature rows are retained so daily results can be audited and displayed later.
- The function only considers public base tables whose names are two uppercase letters and which contain the required source columns.
*/

CREATE TABLE IF NOT EXISTS public.daily_state_features (
  feature_date date NOT NULL,
  state text NOT NULL,
  county_name text NOT NULL,
  city text NOT NULL,
  home_id text NOT NULL,
  content text NOT NULL,
  image_url text NOT NULL,
  image_url2 text,
  image_url3 text,
  listing_url text,
  latitude double precision,
  longitude double precision,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (feature_date, state, county_name, city)
);

CREATE INDEX IF NOT EXISTS idx_daily_state_features_location
  ON public.daily_state_features (state, county_name, city, feature_date DESC);

ALTER TABLE public.daily_state_features ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Public can read daily state features" ON public.daily_state_features;
CREATE POLICY "Public can read daily state features"
  ON public.daily_state_features FOR SELECT
  TO anon, authenticated
  USING (true);

DROP POLICY IF EXISTS "Service can insert daily state features" ON public.daily_state_features;
CREATE POLICY "Service can insert daily state features"
  ON public.daily_state_features FOR INSERT
  TO service_role
  WITH CHECK (true);

DROP POLICY IF EXISTS "Service can update daily state features" ON public.daily_state_features;
CREATE POLICY "Service can update daily state features"
  ON public.daily_state_features FOR UPDATE
  TO service_role
  USING (true)
  WITH CHECK (true);

DROP POLICY IF EXISTS "Service can delete daily state features" ON public.daily_state_features;
CREATE POLICY "Service can delete daily state features"
  ON public.daily_state_features FOR DELETE
  TO service_role
  USING (true);

CREATE OR REPLACE FUNCTION public.refresh_daily_state_features(p_date date DEFAULT CURRENT_DATE)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $func$
DECLARE
  v_table record;
  v_inserted integer := 0;
  v_count integer;
BEGIN
  FOR v_table IN
    SELECT c.table_name
    FROM information_schema.tables c
    WHERE c.table_schema = 'public'
      AND c.table_type = 'BASE TABLE'
      AND c.table_name ~ '^[A-Z]{2}$'
      AND EXISTS (
        SELECT 1 FROM information_schema.columns x
        WHERE x.table_schema = 'public' AND x.table_name = c.table_name AND x.column_name = 'OID_'
      )
      AND EXISTS (
        SELECT 1 FROM information_schema.columns x
        WHERE x.table_schema = 'public' AND x.table_name = c.table_name AND x.column_name = 'County'
      )
      AND EXISTS (
        SELECT 1 FROM information_schema.columns x
        WHERE x.table_schema = 'public' AND x.table_name = c.table_name AND x.column_name = 'Post_City'
      )
      AND EXISTS (
        SELECT 1 FROM information_schema.columns x
        WHERE x.table_schema = 'public' AND x.table_name = c.table_name AND x.column_name = 'streetview1'
      )
    ORDER BY c.table_name
  LOOP
    EXECUTE format($sql$
      WITH eligible AS (
        SELECT
          upper(trim("State")) AS state,
          trim("County") AS county_name,
          trim("Post_City") AS city,
          "OID_"::text AS home_id,
          concat(
            COALESCE("AddNo_Full"::text, ''), ' ',
            COALESCE("StNam_Full", ''), ', ',
            COALESCE("Post_City", ''), ', ',
            COALESCE("State", ''), ' ',
            COALESCE("Zip_Code"::text, '')
          ) AS content,
          "streetview1"::text AS image_url,
          "streetview2"::text AS image_url2,
          "streetview3"::text AS image_url3,
          NULL::text AS listing_url,
          "Latitude"::double precision AS latitude,
          "Longitude"::double precision AS longitude,
          "OID_" AS sort_oid
        FROM %I
        WHERE "State" IS NOT NULL
          AND "County" IS NOT NULL
          AND "Post_City" IS NOT NULL
          AND "streetview1" IS NOT NULL
          AND btrim("streetview1"::text) <> ''
      ), numbered AS (
        SELECT e.*,
          row_number() OVER (PARTITION BY e.state, e.county_name, e.city ORDER BY e.sort_oid) AS row_number,
          count(*) OVER (PARTITION BY e.state, e.county_name, e.city) AS row_count
        FROM eligible e
      )
      INSERT INTO public.daily_state_features (
        feature_date, state, county_name, city, home_id, content,
        image_url, image_url2, image_url3, listing_url, latitude, longitude
      )
      SELECT $1, state, county_name, city, home_id, content,
        image_url, image_url2, image_url3, listing_url, latitude, longitude
      FROM numbered
      WHERE row_number = mod(($1 - DATE '2020-01-01')::bigint, row_count::bigint) + 1
      ON CONFLICT (feature_date, state, county_name, city) DO UPDATE SET
        home_id = EXCLUDED.home_id,
        content = EXCLUDED.content,
        image_url = EXCLUDED.image_url,
        image_url2 = EXCLUDED.image_url2,
        image_url3 = EXCLUDED.image_url3,
        listing_url = EXCLUDED.listing_url,
        latitude = EXCLUDED.latitude,
        longitude = EXCLUDED.longitude,
        created_at = now()
    $sql$, v_table.table_name) USING p_date;

    GET DIAGNOSTICS v_count = ROW_COUNT;
    v_inserted := v_inserted + v_count;
  END LOOP;

  RETURN v_inserted;
END;
$func$;

CREATE OR REPLACE FUNCTION public.get_daily_state_feature(
  p_date date DEFAULT CURRENT_DATE,
  p_state text DEFAULT NULL,
  p_county_name text DEFAULT NULL,
  p_city text DEFAULT NULL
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
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $func$
  SELECT
    f.home_id,
    f.feature_date::text,
    f.content,
    f.city,
    f.state,
    f.county_name,
    f.image_url,
    f.image_url2,
    f.image_url3,
    f.listing_url,
    f.created_at::text,
    'state_table'::text,
    f.latitude,
    f.longitude
  FROM public.daily_state_features f
  WHERE f.feature_date = COALESCE(p_date, CURRENT_DATE)
    AND (p_state IS NULL OR f.state = upper(trim(p_state)))
    AND (p_county_name IS NULL OR f.county_name = trim(p_county_name))
    AND (p_city IS NULL OR f.city = trim(p_city))
  ORDER BY f.state, f.county_name, f.city
  LIMIT 1;
$func$;

GRANT EXECUTE ON FUNCTION public.refresh_daily_state_features(date) TO service_role;
GRANT EXECUTE ON FUNCTION public.get_daily_state_feature(date, text, text, text) TO anon, authenticated;