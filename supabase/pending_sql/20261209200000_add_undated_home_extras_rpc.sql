CREATE OR REPLACE FUNCTION get_undated_home(
  p_date text,
  p_state text,
  p_county_name text,
  p_city text DEFAULT NULL,
  p_offset integer DEFAULT 0
)
RETURNS TABLE (
  id text,
  date text,
  number text,
  street text,
  unit text,
  city text,
  source_county text,
  postcode text,
  latitude double precision,
  longitude double precision,
  total_count bigint
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_state text := upper(trim(coalesce(p_state, '')));
  v_county text := nullif(trim(coalesce(p_county_name, '')), '');
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
BEGIN
  IF v_state !~ '^[A-Z]{2}$' OR v_county IS NULL THEN
    RETURN;
  END IF;

  RETURN QUERY EXECUTE format($sql$
    SELECT
      "id"::text,
      NULLIF(btrim("date"::text), '')::text,
      "number"::text,
      "street"::text,
      "unit"::text,
      "city"::text,
      "source_county"::text,
      "postcode"::text,
      "latitude"::double precision,
      "longitude"::double precision,
      count(*) OVER ()::bigint
    FROM public.%I
    WHERE "source_county" = $1
      AND NULLIF(btrim("date"::text), '') IS NULL
      AND ($2::text IS NULL OR "city" = $2)
      AND "latitude" IS NOT NULL
      AND "longitude" IS NOT NULL
    ORDER BY md5("id"::text || $3::text), "id"
    OFFSET $4
    LIMIT 1
  $sql$, v_state)
  USING v_county, nullif(trim(coalesce(p_city, '')), ''), coalesce(p_date, ''), v_offset;
END;
$function$;

REVOKE ALL ON FUNCTION get_undated_home(text, text, text, text, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION get_undated_home(text, text, text, text, integer) TO anon, authenticated;
