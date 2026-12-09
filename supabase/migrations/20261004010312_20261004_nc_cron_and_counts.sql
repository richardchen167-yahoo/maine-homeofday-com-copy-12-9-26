/*
# NC: Schedule daily-state-features cron + refresh home counts
*/

SELECT cron.schedule(
  'daily-state-features',
  '0 6 * * *',
  $$
  SELECT net.http_post(
    url := 'https://cwsfgbjlhoxwsexacusy.supabase.co/functions/v1/daily-state-features',
    headers := jsonb_build_object(
      'Authorization', 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImN3c2ZnYmpsaG94d3NleGFjdXN5Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3ODIyNTY1NTgsImV4cCI6MjA5NzgzMjU1OH0.MYMMo-OQ43q_sFLpF4reIsL8s7btZw-5hHRsvnW4WLg',
      'Content-Type', 'application/json'
    ),
    body := '{}'::jsonb
  );
  $$
);

SELECT refresh_home_counts_cache();
NOTIFY pgrst, 'reload schema';