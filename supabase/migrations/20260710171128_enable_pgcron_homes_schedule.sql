/*
# Enable pg_cron and pg_net + schedule daily homes update

1. Enable Extensions
   - pg_cron: job scheduler for PostgreSQL
   - pg_net: async HTTP client for calling edge functions

2. Scheduled Job
   - 'homes-daily-update': runs daily at 5:00 AM UTC (midnight EST)
   - Calls the homes-daily-update edge function with action=daily
   - Drops existing job first to make idempotent

3. Notes
   - 5:00 UTC = midnight EST (UTC-5)
   - Uses anon key for authorization
   - Edge function handles duplicate checking before inserting
*/

CREATE EXTENSION IF NOT EXISTS pg_cron;
CREATE EXTENSION IF NOT EXISTS pg_net;

-- Remove existing cron job if present (idempotent)
SELECT cron.unschedule('homes-daily-update') WHERE EXISTS (
  SELECT 1 FROM cron.job WHERE jobname = 'homes-daily-update'
);

-- Schedule daily update at midnight EST (05:00 UTC)
SELECT cron.schedule(
  'homes-daily-update',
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
