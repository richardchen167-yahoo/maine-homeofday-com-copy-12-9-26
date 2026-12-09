/*
# Turnkey state setup 11-25-26 — part 4 of 4: spatial helpers

1. Purpose
   Optional PostGIS-backed spatial helpers: add a geography point column to a
   state table, backfill it in bounded batches, build a GiST index, and answer
   "closest address to these coordinates" queries with exact mile distances.
   Also installs the molecular single-index setup function used for large
   state tables (one index per call).
2. Functions created (idempotent CREATE OR REPLACE)
   - setup_state_step2_index(p_state, p_index_kind): creates exactly one
     index per call (composite, street, city, county, latlon); service_role.
   - setup_state_spatial_column(p_state): adds geom geography(Point, 4326).
   - setup_state_spatial_backfill(p_state, p_batch_size): one bounded batch
     per call; repeat until processed_rows = 0.
   - setup_state_spatial_index(p_state): GiST index on geom.
   - find_closest_address(p_state, p_lat, p_lon, p_radius_meters): KNN
     nearest-address lookup; public.
3. Security
   - Setup/spatial mutation functions: EXECUTE revoked from PUBLIC, granted
     to service_role only.
   - find_closest_address: EXECUTE to anon + authenticated (read-only).
*/

CREATE OR REPLACE FUNCTION setup_state_step2_index(
  p_state text,
  p_index_kind text
)
RETURNS TABLE (step text, status text, detail text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $func$
DECLARE
  v_state text := upper(trim(p_state));
  v_kind text := lower(trim(p_index_kind));
  v_index_name text;
  v_sql text;
BEGIN
  IF v_state !~ '^[A-Z]{2}$' THEN
    RETURN QUERY VALUES ('2_index', 'FAILED', 'State must be a two-letter code.');
    RETURN;
  END IF;
  IF v_kind = 'composite' THEN
    v_index_name := 'idx_' || lower(v_state) || '_state_county_city_oid';
    v_sql := format('CREATE INDEX IF NOT EXISTS %I ON %I ("source_county", "city", "id")', v_index_name, v_state);
  ELSIF v_kind = 'street' THEN
    v_index_name := 'idx_' || lower(v_state) || '_stnam_trgm';
    v_sql := format('CREATE INDEX IF NOT EXISTS %I ON %I USING gin ("street" gin_trgm_ops)', v_index_name, v_state);
  ELSIF v_kind = 'city' THEN
    v_index_name := 'idx_' || lower(v_state) || '_postcity_trgm';
    v_sql := format('CREATE INDEX IF NOT EXISTS %I ON %I USING gin ("city" gin_trgm_ops)', v_index_name, v_state);
  ELSIF v_kind = 'county' THEN
    v_index_name := 'idx_' || lower(v_state) || '_county_trgm';
    v_sql := format('CREATE INDEX IF NOT EXISTS %I ON %I USING gin ("source_county" gin_trgm_ops)', v_index_name, v_state);
  ELSIF v_kind = 'latlon' THEN
    v_index_name := 'idx_' || lower(v_state) || '_lat_lon';
    v_sql := format('CREATE INDEX IF NOT EXISTS %I ON %I USING btree ("latitude", "longitude")', v_index_name, v_state);
  ELSE
    RETURN QUERY VALUES ('2_index', 'FAILED', 'Use composite, street, city, county, or latlon.');
    RETURN;
  END IF;
  BEGIN
    EXECUTE v_sql;
    RETURN QUERY VALUES ('2_' || v_kind, 'OK', v_index_name || ' is ready.');
  EXCEPTION WHEN OTHERS THEN
    RETURN QUERY VALUES ('2_' || v_kind, 'WARNING', v_index_name || ' was not created: ' || SQLERRM);
  END;
END;
$func$;
REVOKE EXECUTE ON FUNCTION setup_state_step2_index(text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION setup_state_step2_index(text, text) TO service_role;

CREATE OR REPLACE FUNCTION setup_state_spatial_column(p_state text)
RETURNS TABLE (step text, status text, detail text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $func$
DECLARE v_state text := upper(trim(p_state));
BEGIN
  IF v_state !~ '^[A-Z]{2}$' THEN
    RETURN QUERY VALUES ('2_spatial_column', 'FAILED', 'State must be a two-letter code.');
    RETURN;
  END IF;
  BEGIN
    EXECUTE format('ALTER TABLE %I ADD COLUMN IF NOT EXISTS geom geography(Point, 4326)', v_state);
    RETURN QUERY VALUES ('2_spatial_column', 'OK', 'PostGIS geography column is ready.');
  EXCEPTION WHEN OTHERS THEN
    RETURN QUERY VALUES ('2_spatial_column', 'FAILED', 'Spatial column was not created: ' || SQLERRM);
  END;
END;
$func$;
REVOKE EXECUTE ON FUNCTION setup_state_spatial_column(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION setup_state_spatial_column(text) TO service_role;

CREATE OR REPLACE FUNCTION setup_state_spatial_backfill(p_state text, p_batch_size integer DEFAULT 10000)
RETURNS TABLE (step text, status text, processed_rows integer, detail text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $func$
DECLARE
  v_state text := upper(trim(p_state));
  v_batch_size integer := greatest(100, least(coalesce(p_batch_size, 10000), 50000));
  v_rows integer;
BEGIN
  IF v_state !~ '^[A-Z]{2}$' THEN
    RETURN QUERY VALUES ('2_spatial_backfill', 'FAILED', 0, 'State must be a two-letter code.');
    RETURN;
  END IF;
  EXECUTE format(
    'UPDATE %I AS target
     SET geom = ST_SetSRID(ST_MakePoint(target."longitude", target."latitude"), 4326)::geography
     WHERE target.ctid IN (
       SELECT source.ctid FROM %I AS source
       WHERE source.geom IS NULL
         AND source."latitude" IS NOT NULL
         AND source."longitude" IS NOT NULL
       LIMIT $1
     )',
    v_state, v_state
  ) USING v_batch_size;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  RETURN QUERY VALUES (
    '2_spatial_backfill', 'OK', v_rows,
    CASE WHEN v_rows = 0 THEN 'Backfill complete.' ELSE 'Run again for the next batch.' END
  );
EXCEPTION WHEN OTHERS THEN
  RETURN QUERY VALUES ('2_spatial_backfill', 'FAILED', 0, 'Spatial backfill failed: ' || SQLERRM);
END;
$func$;
REVOKE EXECUTE ON FUNCTION setup_state_spatial_backfill(text, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION setup_state_spatial_backfill(text, integer) TO service_role;

CREATE OR REPLACE FUNCTION setup_state_spatial_index(p_state text)
RETURNS TABLE (step text, status text, detail text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $func$
DECLARE
  v_state text := upper(trim(p_state));
  v_index_name text := 'idx_' || lower(trim(p_state)) || '_geom_gist';
BEGIN
  IF v_state !~ '^[A-Z]{2}$' THEN
    RETURN QUERY VALUES ('2_spatial_index', 'FAILED', 'State must be a two-letter code.');
    RETURN;
  END IF;
  EXECUTE format('CREATE INDEX IF NOT EXISTS %I ON %I USING gist (geom)', v_index_name, v_state);
  RETURN QUERY VALUES ('2_spatial_index', 'OK', v_index_name || ' is ready.');
EXCEPTION WHEN OTHERS THEN
  RETURN QUERY VALUES ('2_spatial_index', 'FAILED', 'GiST index was not created: ' || SQLERRM);
END;
$func$;
REVOKE EXECUTE ON FUNCTION setup_state_spatial_index(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION setup_state_spatial_index(text) TO service_role;

CREATE OR REPLACE FUNCTION find_closest_address(
  p_state text,
  p_lat double precision,
  p_lon double precision,
  p_radius_meters double precision DEFAULT NULL
)
RETURNS TABLE (id text, address text, latitude double precision, longitude double precision, distance_miles double precision)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $func$
DECLARE
  v_state text := upper(trim(coalesce(p_state, '')));
  v_point geography := ST_SetSRID(ST_MakePoint(p_lon, p_lat), 4326)::geography;
  v_exists boolean;
BEGIN
  IF v_state !~ '^[A-Z]{2}$'
     OR p_lat IS NULL OR p_lon IS NULL
     OR p_lat < -90 OR p_lat > 90 OR p_lon < -180 OR p_lon > 180
     OR (p_radius_meters IS NOT NULL AND p_radius_meters <= 0) THEN
    RETURN;
  END IF;
  SELECT EXISTS (
    SELECT 1 FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name = v_state
  ) INTO v_exists;
  IF NOT v_exists THEN RETURN; END IF;
  RETURN QUERY EXECUTE format($sql$
    SELECT "id"::text,
      concat_ws(', ', concat_ws(' ', "number"::text, "street"), "city", concat_ws(' ', %L, "postcode"::text)),
      "latitude", "longitude",
      ST_Distance(geom, $1)::double precision / 1609.344
    FROM public.%I
    WHERE geom IS NOT NULL
      AND ($2 IS NULL OR ST_DWithin(geom, $1, $2))
    ORDER BY geom <-> $1
    LIMIT 1
  $sql$, v_state, v_state) USING v_point, p_radius_meters;
END;
$func$;
GRANT EXECUTE ON FUNCTION find_closest_address(text, double precision, double precision, double precision) TO anon, authenticated;

NOTIFY pgrst, 'reload schema';
