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
- **Silent candidate search (latest)**: when picking a date or browsing arrows, candidates are never rendered while being tested; show a "Finding the next home listing" spinner; only display a listing once at least one image type (Street View photos/map or 360°) is confirmed to load
- Empty state message when nothing usable for a date: "No home listing with available imagery was found for this date. Try another date or location."
- Street View strip: when imagery and map fallback are unavailable, remove the panel and show an explicit message (never silent/empty degraded boxes). When BOTH static imagery/map and interactive 360° fail, page states: "Both Street View photos/map and 360° Interactive View are not available."
- 360° viewer is an independent failure path: tracked separately from static strip; a failed 360 must not remain on screen but must not block the listing
- Image fallback algorithm (single shared routine): auto-advance through same-date candidates — first within selected city, then county — skipping already-tested failures; if none usable, hide 360° panel and show both-unavailable message; date arrows and automatic fallback share one rejected-listing cache so no listing is image-tested twice across paths
- Header prev/next arrows browse neighboring listings with same date (wrap at ends), skipping entries without usable coordinates, and use the same image-confirmation routine as fallback (undated/extras RPC behavior removed)
- Address line composed from row fields, skipping NULL/empty parts, never double/leading/trailing commas; blank row city falls back to selected city from state/location selector
- ZIP auto-fill for display: blank postcode → silent reverse geocode of coordinates → ZIP patched into address line once it arrives; on failure, address unchanged

## Decisions, constraints & rationale

- Supabase integrated; do not set up/provision/reconnect
- Master project: `rnnympqmqnczburucqxn.supabase.co`; env var `VITE_MASTER_SUPABASE_ANON_KEY`; master catalog read-only from state projects by design
- 10 Edge Functions per state; secrets: `GOOGLE_MAPS_API_KEY`, `CENSUS_API_KEY`, `ZILLAPI_KEY`
- Setup paths per state size: large (>3M rows, MI) vs moderate (<3M rows → `Setup_state-deployment-12-1-26.txt` + `turnkey_setup-12-1-26.sql`, MT); turnkey SQL applied in sequential parts
- MT project `xblqhuqxaddcvqmslrdo`: 1,173,474 listings, 525 locations (57 counties), 5 indexes, daily features cron 2:00 AM Eastern
- Turnkey `search_homes` bug fixed via correction migration; MT data trait: 98% of rows lack postcode (only Helena-area 59xxx) — postcode treated as optional display field
- MI: hash column + PK added via DEFAULT; demographics uses live Census API via `area-demographics` (500 calls/day)
- Extras RPC (`get_undated_home`) deprecated/removed (PGRST202 — never deployed); arrows use same-date neighbor queries instead
- Same-date listings not physically adjacent in storage; non-destructive MT index on (date, county, city, id) makes same-date fallback/browsing efficient — SQL script at `supabase/pending_sql/20261210120000_add_mt_date_listing_index.sql`, still to be run
- Street View pre-check: `streetview-image` edge function has `metadata=1` mode; non-OK status (e.g. ZERO_RESULTS) triggers fallback; photos always loaded by lat/lon, never address string
- Image confirmation moved into the parent search step (previously rendered candidates then tested in-page, causing visible scrolling); current viewer kept as final safety check; a shared in-memory rejected-listings cache serves both arrows and fallback
- Reverse geocoding (ZIP from lat/lon): reverse branch on existing `geocode-address` edge function + client helper; display-only patch, no DB writes
- Pending user actions: (1) run the date-listing index SQL in MT SQL Editor, (2) deploy updated `streetview-image` edge function, (3) deploy updated `geocode-address` edge function to MT
- Reusable skill at `.bolt/skills/apply-direct-sql-when-mcp-unavailable/SKILL.md` for applying SQL when deploy tooling unavailable
- RI lesson 24: empty-city daily-features — align locations cache to county-keyed features

## Open questions & assumptions

- MT master catalog registration pending: insert MT row into `state_listing_urls` in master project (`MT / Montana / 1173474 / mt.homeofday.com`, ON CONFLICT upsert)
- MI master catalog row in `state_listing_urls`: confirm it exists
- Verify `VITE_MASTER_SUPABASE_ANON_KEY` is set correctly per state
- Confirm pending MT actions (date-index SQL applied; `streetview-image` and `geocode-address` deploys) are done
- Verify new silent-search flow (spinner, shared image-confirmation, shared rejected cache) behaves correctly on MT live data, including the empty-state message when no usable imagery exists for a date
- Census API daily limit (500/day) applies to live demographics flow
- Some DB setup items (zip-to-state mapping, turnkey infra steps) may remain — confirm with user