# Project memory

## Product intent & audience

- Web app centered on Michigan geographic/property data with ~5M rows in a Supabase table
- Features include Google Street View, geocoding, state resolution, and Census area demographics
- Uses a master Supabase project to register states/regions; individual state projects feed into it
- Production-grade, fully featured application intended for real deployment

## Brand personality & voice

- Authoritative source in `.bolt/prompt` requests beautiful, non-cookie-cutter, production-worthy designs

## Visual design & UX direction

- Stack: Vite + React (JSX), Tailwind CSS, React hooks, Lucide React icons
- No extra UI theme or icon packages unless explicitly requested
- Aesthetic should feel polished and unique, not template-like
- Demographics panel metric cards use formatted values with state/nation benchmarks; label convention: "Census tract" (not "Neighborhood")
- Comparison levels shown: Census tract, city, county, state (Maine), United States — full multi-level view
- Median values shown as exact numbers (e.g. median rent **$1,678/mo**), never rounded or abbreviated as "2K"

## Decisions, constraints & rationale

- Supabase is already integrated; do not set up, provision, create, or reconnect it (user reconnected the working DB on request — connection now live)
- Master Supabase project: `rnnympqmqnczburucqxn.supabase.co`; env var `VITE_MASTER_SUPABASE_ANON_KEY`
- Working state Supabase project: `xblqhuqxaddcvqmslrdo`
- Supabase Edge Functions deployed and ACTIVE; required secrets: `GOOGLE_MAPS_API_KEY`, `CENSUS_API_KEY`, `ZILLAPI_KEY`
- MI table setup: add hash column + primary key (use DEFAULT, avoid mass UPDATE on 5M rows)
- `.bolt/prompt` contains authoritative global instructions — not duplicated here
- Demographics panel uses the original live Census API flow via `area-demographics` edge function (user reversed a master-DB county lookup), counting against the 500-calls/day Census limit
- **`area-demographics` edge function is now DEPLOYED and verified live**: median age returned at all five levels (e.g. tract 34.4, Portland 37.5, Cumberland County 42.1, Maine 44.8, US 38.7); exact median rent confirmed; project builds cleanly
- `US_CENSUS_DATA_ALL` master table (3,222 county rows) + RLS policy exist but are unused by the demographics panel

## Open questions & assumptions

- `VITE_MASTER_SUPABASE_ANON_KEY` placeholder in `.env` may still need the real master key
- Live UI check of the Demographics tab by the user still pending (backend verified live via API test)
- Census API daily limit (500/day) is in effect with the live flow
- Some DB setup items (zip-to-state mapping, Michigan registration in master, turnkey infra steps) may remain — confirm with user