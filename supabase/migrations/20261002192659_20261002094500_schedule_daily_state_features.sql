/*
# Schedule daily state feature rotation

1. Purpose
- Run the daily state-table feature refresh once per day at 12:10 AM Eastern time.
- Call the deployed `daily-state-features` edge function for all cached locations.

2. Scheduled job
- `daily-state-features`: 10 minutes after the existing homes job, at 05:10 UTC.

3. Security
- The edge function requires a valid Supabase JWT.
- The scheduled request uses the project anon key only for endpoint authentication; the edge function performs database writes with its server-side service role.

4. Important notes
- The job is idempotent for a given date and location.
- The feature table keeps historical daily rows.
- This job provides daily database activity while the project is running; it cannot override a hosting plan's separate inactivity-pause policy.
*/

CREATE EXTENSION IF NOT EXISTS pg_cron;
CREATE EXTENSION IF NOT EXISTS pg_net;

SELECT cron.unschedule('daily-state-features')
WHERE EXISTS (
  SELECT 1 FROM cron.job WHERE jobname = 'daily-state-features'
);

SELECT cron.schedule(
  'daily-state-features',
  '10 5 * * *',
  $$
  SELECT net.http_post(
    url := 'https://kacrklnzxamnjudslanz.supabase.co/functions/v1/daily-state-features',
    headers := jsonb_build_object(
      'Authorization', 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImthY3JrbG56eGFtbmp1ZHNsYW56IiwiaWF0IjoxNzkwNTYzOTc0LCJleHAiOjIxMDYxMzk5NzR9.pi-Fz9WLIZj_gclkK3bXFtOTtvutqgZ2iV5bv7gWJCg',
      'Content-Type', 'application/json'
    ),
    body := '{}'::jsonb
  );
  $$
);