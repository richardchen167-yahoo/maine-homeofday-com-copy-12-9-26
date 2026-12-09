/*
# Turnkey state setup (11-25-26 release) — shared infrastructure for RI

1. Purpose
   Installs ALL shared, state-agnostic database infrastructure needed before
   registering a state table. The state data table "RI" (496,529 rows) is
   already imported; this migration supplies everything around it.

2. New Tables
   - `state_listing_urls` — registry of deployed states (state, state_full,
     listings count as text, url). Read by the frontend state selector and
     the all-state "Homes Available" total.
   - `zip_to_state` — ZIP-code to state mapping for instant cross-state
     redirects (resolve_state_from_zip()).
   - `locations_cache` — per-state cached (county, city) location list with
     listing counts, refreshed from the state data table.
   - `daily_state_features` — one featured listing per (date, state, county,
     city), generated daily.
   - `home_counts_cache` — cached per-state total listing counts.

3. Extensions
   - cube (extensions schema), earthdistance, pg_trgm, pg_cron, pg_net, postgis.

4. Functions
   - resolve_state_from_zip(p_zip)
   - refresh_locations_cache(p_state)
   - get_all_locations(p_state), get_ranked_locations(p_state)
   - get_total_homes_count(p_state), count_homes_for_location(p_state,...)
   - get_random_home(...), get_neighbor_home(...)
   - search_homes(...) — trigram address search, number+street matching
   - get_daily_state_feature(...)
   - refresh_daily_state_features (county-at-a-time) and
     refresh_daily_state_features_batched(p_date, p_state, p_county_group_size)
   - refresh_home_counts_cache()
   - setup_state_step1_verify, setup_state_step2_indexes,
     setup_state_step2_index(p_state, p_index_kind)
   - setup_state_spatial_column, setup_state_spatial_backfill,
     setup_state_spatial_index, find_closest_address (PostGIS, optional path)
   - setup_state_step3_cache, setup_state_step4_register,
     setup_state_step5_daily_features

5. Security (RLS, policies, grants)
   - RLS enabled on all five new tables.
   - Public read (anon + authenticated) on all tables via SELECT policies;
     service_role-only write on daily_state_features; anon write allowed on
     state_listing_urls per the established template (setup/registration path).
   - Explicit GRANTs to anon/authenticated for reads; EXECUTE grants for the
     public RPCs; REVOKE from PUBLIC for service-only setup/backfill helpers.

6. Scheduling
   - pg_cron job 'daily-state-features' at 06:00 UTC (02:00 AM Eastern)
     calling refresh_daily_state_features(CURRENT_DATE, NULL).

7. Notes
   - Idempotent: safe to re-run, does not drop or modify any existing data.
   - The state table "RI" already exists with the required NEW SCHEMA columns
     (id, source_county, number, street, unit, city, postcode, latitude,
     longitude) and primary key on id.
*/
