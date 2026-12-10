# Project memory

## Product intent & audience

- Multi-state property listings web app (homeofday.com); each state gets its own Supabase project registered in a shared master catalog
- Master Supabase project registers states/regions; state projects feed into it; state selector reads the master catalog
- Features include Google Street View, geocoding, state resolution, Census demographics, Wikipedia area info, daily featured listing rotation
- States deployed: Maine (RI-named lessons doc), Michigan (MI, ~5M rows, large-DB path), Montana (MT, moderate-DB path, 1.17M rows, live)
- Homes table schema: id, date (text 'YYYY-MM-DD', one featured home/city/day; NULL/empty for undated extras), number, street, unit, city, postcode (sometimes NULL), latitude/longitude (always present)

## Brand personality & voice

- Authoritative source in `.bolt/prompt` requests beautiful, non-cookie-cutter, production-worthy designs

## Visual design & UX direction

- Stack: Vite + React (JSX), Tailwind CSS, React hooks, Lucide React icons; no extra UI/icon packages unless requested
- Demographics metric cards: formatted values, multi-level benchmarks (tract/city/county/state/US); label "Census tract", not "Neighborhood"; median values exact (e.g. **$1,678/mo**), never rounded
- Featured-home box has prev/next arrows in header cycling "extras" (undated homes) with deterministic date-seeded order; arrows disabled when a city has no extras; on fetch failure/timeout/empty: stop spinner, keep current home, keep arrows usable
- Street View strip: when both Street View imagery and map fallback are unavailable, remove the entire panel and show only "No Streetview imagery or map available." (user preference: no empty/degraded display boxes); metadata pre-check → labelled static map fallback; failed direction photos dropped individually; dots reflect only shown directions; 360° view anchored on lat/lon
- **Interactive 360° viewer is an independent failure path**: user corrected that the 360 viewer can fail (black panorama, bad status, missing Maps API) even when the static strip works. The page tracks static imagery/map and interactive 360° separately; a failed 360 must not remain on screen but must not force skipping the listing either
- **Same-date image fallback (implemented)**: only when BOTH the static Street View/map path AND the interactive 360° path fail does the app auto-advance to another listing with the same date — first within the selected city, then within the county — until one with usable imagery is found; if none, hide the 360° panel and show the no-imagery message. If either path works, the listing stays
- Address line composed from row fields, skipping NULL/empty parts, never double/leading/trailing commas; blank row city falls back to the selected city from the state/location selector
- **ZIP auto-fill for display**: blank postcode → silent reverse geocode of coordinates → ZIP patched into address line once it arrives; on failure, address unchanged

## Decisions, constraints & rationale

- Supabase integrated; do not set up/provision/reconnect
- Master project: `rnnympqmqnczburucqxn.supabase.co`; env var `VITE_MASTER_SUPABASE_ANON_KEY`; master catalog read-only from state projects by design
- 10 Edge Functions per state; secrets: `GOOGLE_MAPS_API_KEY`, `CENSUS_API_KEY`, `ZILLAPI_KEY`
- Setup paths per state size: large (>3M rows, MI) vs moderate (<3M rows → `Setup_state-deployment-12-1-26.txt` + `turnkey_setup-12-1-26.sql`, MT); turnkey SQL applied in sequential parts
- MT project `xblqhuqxaddcvqmslrdo`: 1,173,474 listings, 525 locations (57 counties), 5 indexes, daily features cron 2:00 AM Eastern
- Turnkey `search_homes` bug fixed via correction migration; MT data trait: 98% of rows lack postcode (only Helena-area 59xxx) — postcode treated as optional display field
- MI: hash column + PK added via DEFAULT; demographics uses live Census API via `area-demographics` (500 calls/day)
- **Extras cycling**: read-only RPC `get_undated_home(date, state, county, city, offset)` with `ORDER BY md5(id::text || p_date), id`; client fetches one row per click; RPC returns total_count; never download whole extras pool (1M+ rows)
- **Same-date listings are NOT physically adjacent in storage**; a non-destructive MT index on (date, county, city, id) makes image-fallback date queries efficient — SQL script must be run once in MT SQL Editor
- **Street View pre-check**: `streetview-image` edge function has `metadata=1` mode; non-OK status (e.g. ZERO_RESULTS) triggers fallback; photos always loaded by lat/lon, never address string
- **360° failure detection (added per user correction)**: 360 viewer now reports library load, panorama-status, and missing-API failures as an explicit signal so a broken/black panorama triggers the same-date fallback instead of staying on screen
- **Reverse geocoding (ZIP from lat/lon)**: reverse branch on existing `geocode-address` edge function + client helper; display-only patch, no DB writes
- Pending user actions: (1) run `supabase/pending_sql/20261209200000_add_undated_home_extras_rpc.sql` in MT SQL Editor, (2) deploy updated `streetview-image` edge function, (3) deploy updated `geocode-address` edge function to MT, (4) run the same-date image-fallback date-index SQL script in MT SQL Editor
- Reusable skill at `.bolt/skills/apply-direct-sql-when-mcp-unavailable/SKILL.md` for applying SQL when deploy tooling unavailable
- RI lesson 24: empty-city daily-features — align locations cache to county-keyed features

## Open questions & assumptions

- **MT master catalog registration pending**: insert MT row into `state_listing_urls` in master project (`MT / Montana / 1173474 / mt.homeofday.com`, ON CONFLICT upsert)
- MI master catalog row in `state_listing_urls`: confirm it exists
- Verify `VITE_MASTER_SUPABASE_ANON_KEY` is set correctly per state
- Confirm pending MT actions (extras RPC SQL, date-index SQL applied; `streetview-image` and `geocode-address` deploys) are done
- Confirm the new dual-path (static + 360°) failure handling is deployed and behaves correctly on MT live data
- Census API daily limit (500/day) applies to live demographics flow
- Some DB setup items (zip-to-state mapping, turnkey infra steps) may remain — confirm with user