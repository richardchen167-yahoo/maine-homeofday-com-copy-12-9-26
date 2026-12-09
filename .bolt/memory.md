# Project memory

## Product intent & audience

- Multi-state property listings web app (homeofday.com); each state gets its own Supabase project registered in a shared master catalog
- Master Supabase project registers states/regions; individual state projects feed into it; state selector reads the master catalog
- Features include Google Street View, geocoding, state resolution, Census demographics, Wikipedia area info, daily featured listing rotation
- States deployed: Maine (RI-named lessons doc), Michigan (MI, ~5M rows, large-DB path), Montana (MT, moderate-DB path, 1.17M rows, live)
- Homes table schema: id, date (text 'YYYY-MM-DD' for one featured home/city/day; NULL/empty for undated), number, street, unit, city, postcode (sometimes NULL), latitude/longitude (always present)

## Brand personality & voice

- Authoritative source in `.bolt/prompt` requests beautiful, non-cookie-cutter, production-worthy designs

## Visual design & UX direction

- Stack: Vite + React (JSX), Tailwind CSS, React hooks, Lucide React icons; no extra UI/icon packages unless requested
- Demographics metric cards: formatted values, multi-level benchmarks (tract/city/county/state/US); label "Census tract", not "Neighborhood"
- Median values exact (e.g. **$1,678/mo**), never rounded to "2K"
- Featured-home box has prev/next arrows in header; arrows cycle "extras" (undated homes) with deterministic date-seeded order; arrows disabled when a city has no extras; on fetch failure/timeout/empty: stop spinner, keep current home, keep arrows usable
- Street View strip degrades gracefully: metadata pre-check → labelled static map fallback (with marker) when no imagery; failed direction photos dropped individually; dots reflect only shown directions; 360° view anchored on lat/lon
- Address line composed from row fields, skipping NULL/empty parts, never double/leading/trailing commas

## Decisions, constraints & rationale

- Supabase integrated; do not set up/provision/reconnect (user reconnected the working DB)
- Master project: `rnnympqmqnczburucqxn.supabase.co`; env var `VITE_MASTER_SUPABASE_ANON_KEY`; master catalog read-only from state projects by design
- 10 Edge Functions deployed per state; secrets: `GOOGLE_MAPS_API_KEY`, `CENSUS_API_KEY`, `ZILLAPI_KEY`
- Setup paths per state size: large (>3M rows, MI) vs moderate (<3M rows → `Setup_state-deployment-12-1-26.txt` + `turnkey_setup-12-1-26.sql`, MT); turnkey SQL applied in sequential parts
- MT project `xblqhuqxaddcvqmslrdo`: 1,173,474 listings, 525 locations (57 counties), 5 indexes, daily features cron at 2:00 AM Eastern
- Turnkey `search_homes` bug (format-specifier mismatch, text-typed column branches) fixed via correction migration; MT data trait: 98% of rows lack postcode (only Helena-area 59xxx) — source-data trait, not a gap
- MI: hash column + PK added via DEFAULT (avoid mass UPDATE on 5M rows); demographics uses live Census API via `area-demographics` function (500 calls/day)
- **Extras cycling (Dec 2026)**: implemented as read-only RPC `get_undated_home(date, state, county, city, offset)` with `ORDER BY md5(id::text || p_date), id`; client fetches one row per click (LIMIT 1 OFFSET n, wrap at ends); RPC returns total_count; never downloads whole extras pool (1M+ rows)
- **Street View pre-check**: `streetview-image` edge function gained `metadata=1` mode; any non-OK status (e.g. ZERO_RESULTS) triggers labelled map fallback; photos always loaded by lat/lon coordinates, never address string
- Pending user actions from Dec 2026 work: (1) run `supabase/pending_sql/20261209200000_add_undated_home_extras_rpc.sql` in MT SQL Editor (session lacked DB apply tooling), (2) deploy updated `streetview-image` edge function; until then arrows stay disabled and photo strip uses map fallback
- Reusable skill saved at `.bolt/skills/apply-direct-sql-when-mcp-unavailable/SKILL.md` for applying SQL when deploy tooling unavailable
- RI lesson 24: empty-city daily-features — align locations cache to county-keyed features

## Open questions & assumptions

- **MT master catalog registration pending**: user must insert MT row into `state_listing_urls` in master project (`MT / Montana / 1173474 / mt.homeofday.com`, ON CONFLICT upsert)
- MI master catalog row in `state_listing_urls`: confirm it exists
- Verify `VITE_MASTER_SUPABASE_ANON_KEY` is set correctly per state
- Confirm the two pending MT actions (extras RPC SQL applied, `streetview-image` deployed) have been completed by the user
- Census API daily limit (500/day) applies to live demographics flow
- Some DB setup items (zip-to-state mapping, turnkey infra steps) may remain — confirm with user