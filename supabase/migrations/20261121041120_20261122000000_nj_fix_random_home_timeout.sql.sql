/*
# Fix get_random_home / get_neighbor_home statement timeouts (NJ)

## Problem
The Overview tab's Wikipedia card was missing because no home could load: the
`get_random_home` RPC (called with the anon key through PostgREST) was cancelled
with error 57014 "canceling statement due to statement timeout". Root cause:
both functions filtered with `source_county LIKE 'Bergen%'`, which no b-tree
index can serve, forcing sequential scans over ~297K rows (Bergen) for the
MIN(id)/MAX(id) pre-query and the final pick. Bergen has no suffix variants, so
a prefix match is unnecessary.

## Changes
1. New index: `idx_nj_county_id_partial` on `"NJ" (source_county, id)`
   WHERE latitude IS NOT NULL AND longitude IS NOT NULL — serves county
   equality + id range scans as index-only scans.
2. `get_random_home(p_date, p_state, p_county_name, p_city)` rewritten:
   - raises statement_timeout to 45s for the call (set_config, transaction-local)
   - `source_county = $1` instead of `LIKE $1 || '%'`
   - same return signature, same random-pick logic.
3. `get_neighbor_home(p_state, p_county_name, p_city, p_current_oid, p_direction)`
   rewritten with the same county-equality + timeout changes.

## Security
- No policy/grant changes; both functions keep SECURITY DEFINER with
  search_path pinned, and existing EXECUTE grants to anon/authenticated remain.
*/

CREATE INDEX IF NOT EXISTS idx_nj_county_id_partial
ON public."NJ" (source_county, id)
WHERE latitude IS NOT NULL AND longitude IS NOT NULL;

CREATE OR REPLACE FUNCTION public.get_random_home(
  p_date text DEFAULT NULL::text,
  p_state text DEFAULT NULL::text,
  p_county_name text DEFAULT NULL::text,
  p_city text DEFAULT NULL::text
)
RETURNS TABLE(
  id text, date text, content text, county text, state text, county_name text,
  image_url text, image_url2 text, image_url3 text, listing_url text,
  created_at text, source text, latitude double precision, longitude double precision
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_state text;
  v_county text;
  v_city text;
  v_min_oid bigint;
  v_max_oid bigint;
  v_target_oid bigint;
  v_table_exists boolean;
  v_has_city boolean := false;
  v_date text;
BEGIN
  PERFORM set_config('statement_timeout', '45000', true);

  v_date := COALESCE(p_date, to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD'));
  v_state := upper(trim(p_state));
  v_county := NULLIF(trim(p_county_name), '');
  v_city := NULLIF(trim(p_city), '');

  IF v_state IS NULL THEN
    SELECT lc.state INTO v_state
    FROM public.locations_cache lc
    ORDER BY lc.listing_count * random() DESC
    LIMIT 1;
  END IF;
  IF v_state IS NULL THEN RETURN; END IF;

  SELECT EXISTS (
    SELECT 1 FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name = v_state
  ) INTO v_table_exists;
  IF NOT v_table_exists THEN RETURN; END IF;

  IF v_county IS NULL THEN
    SELECT lc.county_name INTO v_county
    FROM public.locations_cache lc
    WHERE lc.state = v_state
    ORDER BY lc.listing_count * random() DESC
    LIMIT 1;
  END IF;
  IF v_county IS NULL THEN RETURN; END IF;

  IF v_city IS NOT NULL AND lower(v_city) NOT IN ('not stated', 'unknown', 'n/a') THEN
    EXECUTE format(
      'SELECT EXISTS (SELECT 1 FROM %I WHERE "source_county" = $1 AND "city" IS NOT NULL AND lower(trim("city")) NOT IN ('''', ''not stated'', ''unknown'', ''n/a''))',
      v_state
    ) INTO v_has_city USING v_county;
    IF NOT v_has_city THEN v_city := NULL; END IF;
  ELSE
    v_city := NULL;
  END IF;

  EXECUTE format(
    'SELECT MIN("id"), MAX("id") FROM %I WHERE "source_county" = $1 AND ($2::text IS NULL OR "city" = $2) AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL',
    v_state
  ) INTO v_min_oid, v_max_oid USING v_county, v_city;

  IF v_min_oid IS NULL OR v_max_oid IS NULL THEN RETURN; END IF;
  v_target_oid := v_min_oid + floor(random() * (v_max_oid - v_min_oid + 1))::bigint;

  RETURN QUERY EXECUTE format(
    'SELECT
      "id"::text,
      $1::text,
      concat(COALESCE("number"::text, $5), $6, COALESCE("street", $5), $7, COALESCE("city", $5), $7, $2::text, $6, COALESCE("postcode"::text, $5)),
      COALESCE("city", $5),
      $2::text,
      COALESCE("source_county", $5),
      NULL::text,
      NULL::text,
      NULL::text,
      NULL::text,
      to_char(now(), $8::text),
      $9::text,
      "latitude"::double precision,
      "longitude"::double precision
    FROM %I
    WHERE "source_county" = $2
    AND ($3::text IS NULL OR "city" = $3)
    AND "latitude" IS NOT NULL
    AND "longitude" IS NOT NULL
    AND "id" >= $4
    ORDER BY "id"
    LIMIT 1',
    v_state
  ) USING v_date, v_county, v_city, v_target_oid, '', ' ', ', ', 'YYYY-MM-DD"T"HH24:MI:SS', 'homes1';
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_neighbor_home(
  p_state text DEFAULT NULL::text,
  p_county_name text DEFAULT NULL::text,
  p_city text DEFAULT NULL::text,
  p_current_oid text DEFAULT NULL::text,
  p_direction integer DEFAULT 1
)
RETURNS TABLE(
  id text, date text, content text, county text, state text, county_name text,
  image_url text, image_url2 text, image_url3 text, listing_url text,
  created_at text, source text, latitude double precision, longitude double precision
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_state text := upper(trim(p_state));
  v_county text := NULLIF(trim(p_county_name), '');
  v_city text := NULLIF(trim(p_city), '');
  v_oid bigint;
  v_date text;
  v_table_exists boolean;
  v_has_city boolean := false;
BEGIN
  PERFORM set_config('statement_timeout', '45000', true);

  v_date := to_char(now() AT TIME ZONE 'America/New_York', 'YYYY-MM-DD');
  IF v_state IS NULL THEN RETURN; END IF;

  SELECT EXISTS (
    SELECT 1 FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name = v_state
  ) INTO v_table_exists;
  IF NOT v_table_exists THEN RETURN; END IF;

  IF v_city IS NOT NULL AND lower(v_city) NOT IN ('not stated', 'unknown', 'n/a') THEN
    EXECUTE format(
      'SELECT EXISTS (SELECT 1 FROM %I WHERE "source_county" = $1 AND "city" IS NOT NULL AND lower(trim("city")) NOT IN ('''', ''not stated'', ''unknown'', ''n/a''))',
      v_state
    ) INTO v_has_city USING v_county;
    IF NOT v_has_city THEN v_city := NULL; END IF;
  ELSE
    v_city := NULL;
  END IF;

  IF p_current_oid IS NOT NULL AND p_current_oid ~ '^[0-9]+$' THEN
    v_oid := p_current_oid::bigint;
  END IF;

  IF p_direction >= 0 THEN
    RETURN QUERY EXECUTE format(
      'SELECT "id"::text, $1::text,
      concat(COALESCE("number"::text, $5), $6, COALESCE("street", $5), $7, COALESCE("city", $5), $7, $2::text, $6, COALESCE("postcode"::text, $5)),
      COALESCE("city", $5), $2::text, COALESCE("source_county", $5),
      NULL::text, NULL::text, NULL::text, NULL::text,
      to_char(now(), $8::text), $9::text,
      "latitude"::double precision, "longitude"::double precision
      FROM %I
      WHERE "source_county" = $2
      AND ($3::text IS NULL OR "city" = $3)
      AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
      AND ($4::bigint IS NULL OR "id" > $4::bigint)
      ORDER BY "id" LIMIT 1', v_state
    ) USING v_date, v_county, v_city, v_oid, '', ' ', ', ', 'YYYY-MM-DD"T"HH24:MI:SS', 'homes1';
  ELSE
    RETURN QUERY EXECUTE format(
      'SELECT "id"::text, $1::text,
      concat(COALESCE("number"::text, $5), $6, COALESCE("street", $5), $7, COALESCE("city", $5), $7, $2::text, $6, COALESCE("postcode"::text, $5)),
      COALESCE("city", $5), $2::text, COALESCE("source_county", $5),
      NULL::text, NULL::text, NULL::text, NULL::text,
      to_char(now(), $8::text), $9::text,
      "latitude"::double precision, "longitude"::double precision
      FROM %I
      WHERE "source_county" = $2
      AND ($3::text IS NULL OR "city" = $3)
      AND "latitude" IS NOT NULL AND "longitude" IS NOT NULL
      AND ($4::bigint IS NULL OR "id" < $4::bigint)
      ORDER BY "id" DESC LIMIT 1', v_state
    ) USING v_date, v_county, v_city, v_oid, '', ' ', ', ', 'YYYY-MM-DD"T"HH24:MI:SS', 'homes1';
  END IF;
END;
$function$;
