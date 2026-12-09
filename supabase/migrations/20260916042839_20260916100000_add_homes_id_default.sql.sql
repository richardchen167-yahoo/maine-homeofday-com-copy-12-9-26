-- Add default for homes.id so edge function inserts work without explicit id
ALTER TABLE homes ALTER COLUMN id SET DEFAULT gen_random_uuid()::text;
