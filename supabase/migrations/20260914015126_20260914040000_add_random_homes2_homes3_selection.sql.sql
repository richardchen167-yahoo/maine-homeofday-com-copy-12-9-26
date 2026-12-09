/*
# Add random location-filtered parcel selection for homes2 and homes3

## Summary
Adds two read-only functions used by the frontend:
- `get_random_home2(state, county_name, city)`
- `get_random_home3(state, county_name, city)`

Each function selects one random normalized property from its source and
filters by whichever State, County, and City values are supplied. The source
records do not need a calendar date; the frontend assigns the selected date
when displaying them.

## Security
- Both functions are SECURITY DEFINER and read-only.
- EXECUTE is granted to anon and authenticated because these are public home
  insights, matching the existing public read access to homes2 and homes3.
- No source rows are modified.
*/

CREATE OR REPLACE FUNCTION get_random_home2(
  p_state text DEFAULT NULL,
  p_county_name text DEFAULT NULL,
  p_city text DEFAULT NULL
)
RETURNS TABLE (
  id text,
  date date,
  content text,
  county text,
  state text,
  county_name text,
  image_url text,
  image_url2 text,
  image_url3 text,
  listing_url text,
  created_at timestamptz
)
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT
    h.id,
    h.date,
    h.content,
    h.county,
    h.state,
    h.county_name,
    h.image_url,
    h.image_url2,
    h.image_url3,
    h.listing_url,
    h.created_at
  FROM homes2_normalized h
  WHERE (p_state IS NULL OR h.state = p_state)
    AND (p_county_name IS NULL OR h.county_name = p_county_name)
    AND (p_city IS NULL OR h.county = p_city)
  ORDER BY random()
  LIMIT 1;
$$;

GRANT EXECUTE ON FUNCTION get_random_home2(text, text, text) TO anon, authenticated;

CREATE OR REPLACE FUNCTION get_random_home3(
  p_state text DEFAULT NULL,
  p_county_name text DEFAULT NULL,
  p_city text DEFAULT NULL
)
RETURNS TABLE (
  id text,
  date date,
  content text,
  county text,
  state text,
  county_name text,
  image_url text,
  image_url2 text,
  image_url3 text,
  listing_url text,
  created_at timestamptz
)
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT
    h.id,
    h.date,
    h.content,
    h.county,
    h.state,
    h.county_name,
    h.image_url,
    h.image_url2,
    h.image_url3,
    h.listing_url,
    h.created_at
  FROM homes3_normalized h
  WHERE (p_state IS NULL OR h.state = p_state)
    AND (p_county_name IS NULL OR h.county_name = p_county_name)
    AND (p_city IS NULL OR h.county = p_city)
  ORDER BY random()
  LIMIT 1;
$$;

GRANT EXECUTE ON FUNCTION get_random_home3(text, text, text) TO anon, authenticated;

NOTIFY pgrst, 'reload schema';
