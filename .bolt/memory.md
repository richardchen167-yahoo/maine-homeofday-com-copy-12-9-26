# Project memory

## Product intent & audience

- Multi-state property listings web app (homeofday.com); each state gets its own Supabase project registered in a shared master catalog
- Master Supabase project registers states/regions; individual state projects feed into it; state selector reads the master catalog
- Features include Google Street View, geocoding, state resolution, Census demographics, Wikipedia area info, daily featured listing rotation
- Production-grade, fully featured application intended for real deployment
- States deployed so far: Maine (RI-named lessons doc), Michigan (MI, ~5M rows, large-DB path), Montana (MT, moderate-DB path, 1.17M rows, live)

## Brand personality & voice

- Authoritative source in `.bolt/prompt` requests beautiful, non-cookie-cutter, production-worthy designs

## Visual design & UX direction

- Stack: Vite + React (JSX), Tailwind CSS, React hooks, Lucide React icons
- No extra UI theme or icon packages unless explicitly requested
- Aesthetic should feel polished and unique, not template-like
- Demographics panel metric cards use formatted values with multi-level benchmarks; label convention: "Census tract" (not "Neighborhood")
- Comparison levels shown: Census tract, city, county, state, United States — full multi-level view
- Median values shown as exact numbers (e.g. median rent **$1,678/mo**), never rounded or abbreviated as "2K"

## Decisions, constraints & rationale

- Supabase is integrated; do not set up, provision, create, or reconnect it (user reconnected the working DB on request)
- Master project: `rnnympqmqnczburucqxn.supabase.co`; frontend env var `VITE_MASTER_SUPABASE_ANON_KEY` (anon key provided in conversation; master catalog is read-only via browser key by design)
- Edge Functions (10) deployed per state; required secrets: `GOOGLE_MAPS_API_KEY`, `CENSUS_API_KEY`, `ZILLAPI_KEY`
- Two setup paths per state size: large (>3M rows, e.g. MI) vs. moderate (<3M rows → `Setup_state-deployment-12-1-26.txt` + `turnkey_setup-12-1-26.sql` in /Supabase, e.g. MT); turnkey SQL applied in sequential parts (split carefully to avoid breaking mid-comment)
- MT project `xblqhuqxaddcvqmslrdo` fully set up: 1,173,474 listings cached across 525 locations (57 counties), 5 indexes, ZIP lookup loaded, daily features generated, 2:00 AM Eastern cron rotation
- Turnkey 12-1-26 had a real `search_homes` bug: dynamic queries used two format specifiers but passed one argument; city/county/ZIP branches also broke on MT's text-typed columns — all fixed via correction migration and verified
- MT data trait: 98% of rows have no postcode (only Helena-area 59xxx ZIPs); ZIP redirect table covers only those — source-data trait, not a setup gap
- MI: hash column + primary key added via DEFAULT (avoid mass UPDATE on 5M rows); demographics panel uses live Census API flow via `area-demographics` edge function (500 calls/day limit); master `US_CENSUS_DATA_ALL` table exists but unused by the panel
- Empty-city daily-features case (RI lesson 24): align locations cache to county-keyed features when step 5 can't match
- `.bolt/prompt` contains authoritative global instructions — not duplicated here

## Open questions & assumptions

- **MT master catalog registration pending**: master DB is read-only from state projects; user must insert the MT row into `state_listing_urls` in the master project's SQL editor (`MT / Montana / 1173474 / mt.homeofday.com`) with ON CONFLICT upsert — once present, MT appears in the selector and joins the all-state listings total
- MI master catalog row in `state_listing_urls`: confirm it exists (MI registration done locally; same master-write limitation likely applies)
- `VITE_MASTER_SUPABASE_ANON_KEY` in state projects' `.env` should hold the master anon key — verify per state
- Census API daily limit (500/day) applies to the live demographics flow
- Some DB setup items (zip-to-state mapping, MI registration in master, turnkey infra steps) may remain — confirm with user