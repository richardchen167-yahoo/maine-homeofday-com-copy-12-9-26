/*
# PA Zip-to-State Mapping
Populates zip_to_state table with distinct ZIP codes from the PA table.
*/
SET statement_timeout = '600000';
INSERT INTO zip_to_state (zip_code, state)
SELECT DISTINCT postcode, 'PA' FROM "PA"
WHERE postcode IS NOT NULL AND trim(postcode) <> ''
ON CONFLICT (zip_code) DO NOTHING;
