/*
# Make county-only Nebraska selections return listings

1. Purpose
- Treat an empty city as a county-wide selection instead of filtering for an empty string.
- Keep county-only listings available for random browsing, previous/next browsing, and daily features.

2. Modified functions
- `get_random_home`: ignores blank city filters.
- `get_neighbor_home`: ignores blank city filters.
- `get_daily_state_feature`: ignores blank city filters.

3. Data safety
- No tables, columns, or listing rows are changed or removed.
- Existing county and city filters remain unchanged when a real city is selected.

4. Security
- Existing SECURITY DEFINER behavior, search path, and anon/authenticated EXECUTE grants are preserved.
*/

CREATE OR REPLACE FUNCTION get_random_home(p_date text DEFAULT NULL,p_state text DEFAULT NULL,p_county_name text DEFAULT NULL,p_city text DEFAULT NULL)
RETURNS TABLE(id text,date text,content text,county text,state text,county_name text,image_url text,image_url2 text,image_url3 text,listing_url text,created_at text,source text,latitude double precision,longitude double precision)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public
AS $$
SELECT n.id::text, coalesce(p_date,current_date::text),
       concat_ws(', ', n.number,n.street,n.city,'NE',n.postcode), coalesce(n.city,''), 'NE', coalesce(n.source_county,''),
       NULL::text,NULL::text,NULL::text,NULL::text,now()::text,'homes1'::text,n.latitude::double precision,n.longitude::double precision
FROM public."NE" n
WHERE (NULLIF(trim(p_county_name),'') IS NULL OR n.source_county ILIKE trim(p_county_name)||'%')
  AND (NULLIF(trim(p_city),'') IS NULL OR n.city ILIKE trim(p_city)||'%')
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
WHERE (NULLIF(trim(p_county_name),'') IS NULL OR n.source_county ILIKE trim(p_county_name)||'%')
  AND (NULLIF(trim(p_city),'') IS NULL OR n.city ILIKE trim(p_city)||'%')
  AND (p_current_oid IS NULL OR (p_direction >= 0 AND n.id > p_current_oid::bigint) OR (p_direction < 0 AND n.id < p_current_oid::bigint))
  AND n.latitude IS NOT NULL AND n.longitude IS NOT NULL
ORDER BY CASE WHEN p_direction >= 0 THEN n.id END ASC, CASE WHEN p_direction < 0 THEN n.id END DESC LIMIT 1;
$$;
REVOKE ALL ON FUNCTION get_neighbor_home(text,text,text,text,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION get_neighbor_home(text,text,text,text,integer) TO anon,authenticated;

CREATE OR REPLACE FUNCTION get_daily_state_feature(p_date date DEFAULT CURRENT_DATE,p_state text DEFAULT NULL,p_county_name text DEFAULT NULL,p_city text DEFAULT NULL)
RETURNS TABLE(id text,date text,content text,county text,state text,county_name text,image_url text,image_url2 text,image_url3 text,listing_url text,created_at text,source text,latitude double precision,longitude double precision)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public
AS $$
SELECT home_id,feature_date::text,content,city,state,county_name,image_url,image_url2,image_url3,listing_url,created_at::text,'state_table',latitude,longitude
FROM daily_state_features
WHERE feature_date=coalesce(p_date,current_date)
  AND (NULLIF(trim(p_state),'') IS NULL OR state=upper(trim(p_state)))
  AND (NULLIF(trim(p_county_name),'') IS NULL OR county_name=trim(p_county_name))
  AND (NULLIF(trim(p_city),'') IS NULL OR city=trim(p_city))
LIMIT 1;
$$;
REVOKE ALL ON FUNCTION get_daily_state_feature(date,text,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION get_daily_state_feature(date,text,text,text) TO anon,authenticated;

NOTIFY pgrst,'reload schema';