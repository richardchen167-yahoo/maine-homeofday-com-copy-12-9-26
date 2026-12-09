/*
# Create resolve_state_from_zip RPC function

1. Functions
- `resolve_state_from_zip(p_zip text)` — takes a ZIP code (3 or 5 digits) and returns 
  the 2-letter state code from the zip_to_state lookup table.
- Tries exact 5-digit match first, then falls back to 3-digit prefix.
- Returns NULL if no match found.

2. Security
- SECURITY DEFINER, granted to anon + authenticated for public access
*/

CREATE OR REPLACE FUNCTION resolve_state_from_zip(p_zip text)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT state FROM zip_to_state WHERE zip_code = trim(p_zip)
  UNION ALL
  SELECT state FROM zip_to_state
  WHERE zip_code = left(trim(p_zip), 3)
  LIMIT 1;
$$;

GRANT EXECUTE ON FUNCTION resolve_state_from_zip(text) TO anon, authenticated;
