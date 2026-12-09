/*
# Populate zip_to_state for Michigan
# Extracts distinct ZIP codes from the MI table and maps them to 'MI'
*/
INSERT INTO zip_to_state (zip_code, state)
SELECT DISTINCT postcode, 'MI' FROM "MI"
WHERE postcode IS NOT NULL AND trim(postcode) <> ''
ON CONFLICT (zip_code) DO NOTHING;