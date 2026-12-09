
CREATE OR REPLACE FUNCTION generate_single_daily_feature(
  p_date date,
  p_state text,
  p_county_name text,
  p_city text,
  p_listing_count bigint
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_offset integer;
  v_count integer;
  v_state text := upper(trim(p_state));
  v_county text := trim(p_county_name);
  v_city text := trim(p_city);
  v_city_key text;
  v_filter_city text;
  v_min_oid bigint;
  v_max_oid bigint;
  v_target_oid bigint;
BEGIN
  IF v_city IS NOT NULL AND lower(v_city) NOT IN ('not stated', 'unknown', 'n/a', '') THEN
    v_city_key := v_city;
    v_filter_city := v_city;
  ELSE
    v_city_key := v_county;
    v_filter_city := NULL;
  END IF;

  EXECUTE format(
    'SELECT MIN("OID_"), MAX("OID_") FROM %I
     WHERE "County" = $1
       AND ($2::text IS NULL OR "Post_City" = $2)
       AND "Latitude" IS NOT NULL AND "Longitude" IS NOT NULL',
    v_state
  ) INTO v_min_oid, v_max_oid USING v_county, v_filter_city;

  IF v_min_oid IS NULL OR v_max_oid IS NULL THEN
    RETURN 0;
  END IF;

  v_offset := abs(('x' || substr(md5(p_date::text || v_county || v_city_key), 1, 15))::bit(60)::bigint) % greatest(p_listing_count::integer, 1);
  v_target_oid := v_min_oid + (v_offset % greatest(v_max_oid - v_min_oid + 1, 1));

  EXECUTE format(
    'INSERT INTO daily_state_features (
      feature_date, state, county_name, city, home_id, content,
      image_url, image_url2, image_url3, listing_url, latitude, longitude
    )
    SELECT $1, $2,
      trim("County"),
      CASE WHEN "Post_City" IS NULL OR lower(trim("Post_City")) IN ('''', ''not stated'', ''unknown'', ''n/a'')
        THEN trim("County") ELSE trim("Post_City") END,
      "OID_"::text,
      concat(COALESCE("AddNo_Full"::text, '''' ), '' '', COALESCE("StNam_Full", '''' ), '', '', COALESCE("Post_City", '''' ), '', '', COALESCE("State", '''' ), '' '', COALESCE("Zip_Code"::text, '''' )),
      NULL, NULL, NULL, NULL, "Latitude", "Longitude"
    FROM %I
    WHERE "County" = $3
      AND ($4::text IS NULL OR "Post_City" = $4)
      AND "Latitude" IS NOT NULL AND "Longitude" IS NOT NULL
      AND "OID_" >= $5
    ORDER BY "OID_"
    LIMIT 1
    ON CONFLICT (feature_date, state, county_name, city) DO UPDATE SET
      home_id = EXCLUDED.home_id, content = EXCLUDED.content,
      latitude = EXCLUDED.latitude, longitude = EXCLUDED.longitude, created_at = now()',
    v_state
  ) USING p_date, v_state, v_county, v_filter_city, v_target_oid;

  GET DIAGNOSTICS v_count = ROW_COUNT;
  RETURN v_count;
END;
$function$;

GRANT EXECUTE ON FUNCTION generate_single_daily_feature(date, text, text, text, bigint) TO service_role, anon, authenticated;
