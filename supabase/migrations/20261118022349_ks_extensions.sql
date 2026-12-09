/*
# Kansas (KS) Turnkey Infrastructure — Extensions Only

Creates the required extensions first. pg_cron must be created before
referencing the cron schema. This is split from the main migration to
avoid rollback issues if one extension fails.

## Extensions created:
- cube (in extensions schema, required by earthdistance)
- earthdistance (lat/lon distance calculations)
- pg_trgm (trigram text search)
- pg_cron (scheduled jobs)
- pg_net (HTTP requests from DB)
- postgis (spatial geography)
*/

CREATE EXTENSION IF NOT EXISTS cube WITH SCHEMA extensions;
CREATE EXTENSION IF NOT EXISTS earthdistance;
CREATE EXTENSION IF NOT EXISTS pg_trgm;
CREATE EXTENSION IF NOT EXISTS pg_cron;
CREATE EXTENSION IF NOT EXISTS pg_net;
CREATE EXTENSION IF NOT EXISTS postgis;