/*
# Complete Nebraska state RPCs

Adds the frontend RPCs for Nebraska search, random homes, neighboring homes,
and daily featured homes. Existing NE data is preserved.
*/

CREATE OR REPLACE FUNCTION search_homes(p_term text DEFAULT NULL, p_state text DEFAULT NULL, p_limit integer DEFAULT 12, p_lat double precision DEFAULT NULL, p_lon double precision DEFAULT NULL)
RETURNS TABLE(id text, date text, content text, county text, state text, county_name text, image_url text, image_url2 text, image_url3 text, listing_url text, created_at text, source text, latitude double precision, longitude double precision)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public
AS $$
SELECT n.id::text, current_date::text,
       concat_ws(', ', n.number, n.street, n.city, 'NE', n.postcode),
       coalesce(n.city,''), coalesce(p_state,'NE'), coalesce(n.source_county,''),
       NULL::text, NULL::text, NULL::text, NULL::text, now()::text, 'homes1'::text,
       n.latitude::double precision, n.longitude::double precision
FROM public."NE" n
WHERE trim(coalesce(p_term,'')) <> ''
  AND (lower(coalesce(n.city,'')) LIKE lower(trim(p_term)) || '%'
    OR lower(coalesce(n.source_county,'')) LIKE lower(trim(p_term)) || '%'
    OR lower(coalesce(n.street,'')) LIKE '%' || lower(trim(p_term)) || '%'
    OR coalesce(n.postcode,'') = trim(p_term))
  AND n.latitude IS NOT NULL AND n.longitude IS NOT NULL
ORDER BY n.id
LIMIT greatest(1, least(coalesce(p_limit,12),50));
$$;
REVOKE ALL ON FUNCTION search_homes(text,text,integer,double precision,double precision) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION search_homes(text,text,integer,double precision,double precision) TO anon,authenticated;

CREATE OR REPLACE FUNCTION get_random_home(p_date text DEFAULT NULL,p_state text DEFAULT NULL,p_county_name text DEFAULT NULL,p_city text DEFAULT NULL)
RETURNS TABLE(id text,date text,content text,county text,state text,county_name text,image_url text,image_url2 text,image_url3 text,listing_url text,created_at text,source text,latitude double precision,longitude double precision)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public
AS $$
SELECT n.id::text, coalesce(p_date,current_date::text),
       concat_ws(', ', n.number,n.street,n.city,'NE',n.postcode), coalesce(n.city,''), 'NE', coalesce(n.source_county,''),
       NULL::text,NULL::text,NULL::text,NULL::text,now()::text,'homes1'::text,n.latitude::double precision,n.longitude::double precision
FROM public."NE" n
WHERE (p_county_name IS NULL OR n.source_county ILIKE trim(p_county_name)||'%')
  AND (p_city IS NULL OR n.city ILIKE trim(p_city)||'%')
  AND n.latitude IS NOT NULL AND n.longitude IS NOT NULL
ORDER BY random() LIMIT 1;
$$;
REVOKE ALL ON FUNCTION get_random_home(text,text,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION get_random_home(text,text,text,text) TO anon,authenticated;

CREATE OR REPLACE FUNCTION get_neighbor_home(p_state text DEFAULT NULL,p_county_name text DEFAULT NULL,p_city text DEFAULT NULL,p_current_oid text DEFAULT NULL,p_direction integer DEFAULT 1)
RETURNS TABLE(id text,date text,content text,county text,state text,county_name text,image_url text,image_url2 text,image_url3 text,listing_url text,created_at text,source text,latitude double precision,longitude double precision)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public
AS $$
SELECT n.id::text,current_date::text,concat_ws(', ',n.number,n.street,n.city,'NE',n.postcode),coalesce(n.city,''),'NE',coalesce(n.source_county,''),NULL::text,NULL::text,NULL::text,NULL::text,now()::text,'homes1'::text,n.latitude::double precision,n.longitude::double precision
FROM public."NE" n
WHERE (p_county_name IS NULL OR n.source_county ILIKE trim(p_county_name)||'%')
  AND (p_city IS NULL OR n.city ILIKE trim(p_city)||'%')
  AND (p_current_oid IS NULL OR (p_direction >= 0 AND n.id > p_current_oid::bigint) OR (p_direction < 0 AND n.id < p_current_oid::bigint))
  AND n.latitude IS NOT NULL AND n.longitude IS NOT NULL
ORDER BY CASE WHEN p_direction >= 0 THEN n.id END ASC, CASE WHEN p_direction < 0 THEN n.id END DESC LIMIT 1;
$$;
REVOKE ALL ON FUNCTION get_neighbor_home(text,text,text,text,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION get_neighbor_home(text,text,text,text,integer) TO anon,authenticated;

CREATE OR REPLACE FUNCTION get_daily_state_feature(p_date date DEFAULT CURRENT_DATE,p_state text DEFAULT NULL,p_county_name text DEFAULT NULL,p_city text DEFAULT NULL)
RETURNS TABLE(id text,date text,content text,county text,state text,county_name text,image_url text,image_url2 text,image_url3 text,listing_url text,created_at text,source text,latitude double precision,longitude double precision)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public
AS $$ SELECT home_id,feature_date::text,content,city,state,county_name,image_url,image_url2,image_url3,listing_url,created_at::text,'state_table',latitude,longitude FROM daily_state_features WHERE feature_date=coalesce(p_date,current_date) AND (p_state IS NULL OR state=upper(trim(p_state))) AND (p_county_name IS NULL OR county_name=trim(p_county_name)) AND (p_city IS NULL OR city=trim(p_city)) LIMIT 1 $$;
REVOKE ALL ON FUNCTION get_daily_state_feature(date,text,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION get_daily_state_feature(date,text,text,text) TO anon,authenticated;

CREATE OR REPLACE FUNCTION refresh_daily_state_features(p_date date DEFAULT CURRENT_DATE,p_state text DEFAULT NULL)
RETURNS integer LANGUAGE sql SECURITY DEFINER SET search_path=public
AS $$
WITH chosen AS (
  SELECT DISTINCT ON (coalesce(n.source_county,''),coalesce(nullif(trim(n.city),''),coalesce(n.source_county,'')))
    coalesce(n.source_county,'' ) AS county_name,
    coalesce(nullif(trim(n.city),''),coalesce(n.source_county,'')) AS city,
    n.id::text AS home_id,
    concat_ws(', ',n.number,n.street,n.city,'NE',n.postcode) AS content,
    n.latitude::double precision AS latitude,n.longitude::double precision AS longitude
  FROM public."NE" n
  WHERE n.latitude IS NOT NULL AND n.longitude IS NOT NULL
  ORDER BY coalesce(n.source_county,''),coalesce(nullif(trim(n.city),''),coalesce(n.source_county,'')),n.id
), written AS (
  INSERT INTO daily_state_features(feature_date,state,county_name,city,home_id,content,latitude,longitude)
  SELECT coalesce(p_date,current_date),upper(coalesce(p_state,'NE')),county_name,city,home_id,content,latitude,longitude FROM chosen
  ON CONFLICT(feature_date,state,county_name,city) DO UPDATE SET home_id=excluded.home_id,content=excluded.content,latitude=excluded.latitude,longitude=excluded.longitude,created_at=now()
  RETURNING 1
) SELECT count(*)::integer FROM written;
$$;
REVOKE ALL ON FUNCTION refresh_daily_state_features(date,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION refresh_daily_state_features(date,text) TO service_role;

CREATE OR REPLACE FUNCTION setup_state_step5_daily_features(p_state text)
RETURNS TABLE(step text,status text,detail text) LANGUAGE plpgsql SECURITY DEFINER SET search_path=public
AS $func$ DECLARE v_count integer; BEGIN v_count:=refresh_daily_state_features(current_date,upper(trim(p_state))); RETURN QUERY VALUES('5_daily_features','OK',v_count::text||' daily features generated.'); END; $func$;
REVOKE ALL ON FUNCTION setup_state_step5_daily_features(text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION setup_state_step5_daily_features(text) TO service_role;

NOTIFY pgrst,'reload schema';