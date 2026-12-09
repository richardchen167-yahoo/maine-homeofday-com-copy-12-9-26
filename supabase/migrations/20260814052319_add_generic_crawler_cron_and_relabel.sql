/*
# Add generic crawler cron job + relabel existing job

1. Cron Job Changes
   - Rename existing 'homes-daily-update' → 'homes-core-cities'
     (Chicago, SF, NYC, Philly, Phoenix, St. Paul, Norfolk, Hartford, LA, Seattle, Detroit)
   - Add new 'homes-expansion-cities' for the generic crawler
     (DC, Baltimore, Nashville, Kansas City, Louisville, Austin, Baton Rouge, New Haven, Bridgeport, Stamford)

2. Schedule
   - homes-core-cities:      05:00 UTC (midnight EST) — unchanged timing
   - homes-expansion-cities:  05:30 UTC (12:30 AM EST) — staggered by 30 min

3. Notes
   - Both functions handle duplicate checking internally
   - Staggering prevents resource contention on Street View API
   - Uses anon key for authorization (same as existing)
*/

-- ── Remove old job name ──
SELECT cron.unschedule('homes-daily-update') WHERE EXISTS (
  SELECT 1 FROM cron.job WHERE jobname = 'homes-daily-update'
);

-- ── Remove if re-running this migration ──
SELECT cron.unschedule('homes-core-cities') WHERE EXISTS (
  SELECT 1 FROM cron.job WHERE jobname = 'homes-core-cities'
);
SELECT cron.unschedule('homes-expansion-cities') WHERE EXISTS (
  SELECT 1 FROM cron.job WHERE jobname = 'homes-expansion-cities'
);

-- ── Core cities (original 11) — daily at 05:00 UTC ──
SELECT cron.schedule(
  'homes-core-cities',
  '0 5 * * *',
  $$
  SELECT net.http_post(
    url := 'https://cwsfgbjlhoxwsexacusy.supabase.co/functions/v1/homes-daily-update',
    headers := jsonb_build_object(
      'Authorization', 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImN3c2ZnYmpsaG94d3NleGFjdXN5Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3ODIyNTY1NTgsImV4cCI6MjA5NzgzMjU1OH0.MYMMo-OQ43q_sFLpF4reIsL8s7btZw-5hHRsvnW4WLg',
      'Content-Type', 'application/json'
    ),
    body := '{"action":"daily"}'::jsonb
  );
  $$
);

-- ── Expansion cities (new 10) — daily at 05:30 UTC ──
SELECT cron.schedule(
  'homes-expansion-cities',
  '30 5 * * *',
  $$
  SELECT net.http_post(
    url := 'https://cwsfgbjlhoxwsexacusy.supabase.co/functions/v1/homes-generic-crawler',
    headers := jsonb_build_object(
      'Authorization', 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImN3c2ZnYmpsaG94d3NleGFjdXN5Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3ODIyNTY1NTgsImV4cCI6MjA5NzgzMjU1OH0.MYMMo-OQ43q_sFLpF4reIsL8s7btZw-5hHRsvnW4WLg',
      'Content-Type', 'application/json'
    ),
    body := '{"action":"daily"}'::jsonb
  );
  $$
);
