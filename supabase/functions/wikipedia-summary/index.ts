// Deploy: utusfldbswddlyrnxxfe
const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, PUT, DELETE, OPTIONS",
  "Access-Control-Allow-Headers": "Content-Type, Authorization, X-Client-Info, Apikey",
};

const STATE_NAMES: Record<string, string> = {
  AL: "Alabama", AK: "Alaska", AZ: "Arizona", AR: "Arkansas", CA: "California", CO: "Colorado",
  CT: "Connecticut", DE: "Delaware", DC: "District of Columbia", FL: "Florida", GA: "Georgia",
  HI: "Hawaii", ID: "Idaho", IL: "Illinois", IN: "Indiana", IA: "Iowa", KS: "Kansas",
  KY: "Kentucky", LA: "Louisiana", ME: "Maine", MD: "Maryland", MA: "Massachusetts",
  MI: "Michigan", MN: "Minnesota", MS: "Mississippi", MO: "Missouri", MT: "Montana",
  NE: "Nebraska", NV: "Nevada", NH: "New Hampshire", NJ: "New Jersey", NM: "New Mexico",
  NY: "New York", NC: "North Carolina", ND: "North Dakota", OH: "Ohio", OK: "Oklahoma",
  OR: "Oregon", PA: "Pennsylvania", RI: "Rhode Island", SC: "South Carolina", SD: "South Dakota",
  TN: "Tennessee", TX: "Texas", UT: "Utah", VT: "Vermont", VA: "Virginia", WA: "Washington",
  WV: "West Virginia", WI: "Wisconsin", WY: "Wyoming",
};

interface Summary {
  type?: string;
  title?: string;
  extract?: string;
  content_urls?: { desktop?: { page?: string } };
  thumbnail?: { source?: string };
}

interface SearchResult {
  title?: string;
  snippet?: string;
}

function response(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function toTitleCase(value: string): string {
  return value.toLowerCase().replace(/\b\w/g, (c) => c.toUpperCase());
}

function wikiTitleToUrl(title: string): string {
  return `https://en.wikipedia.org/wiki/${title.replaceAll(" ", "_")}`;
}

async function fetchSummary(title: string): Promise<Summary | null> {
  const url = `https://en.wikipedia.org/api/rest_v1/page/summary/${title.replaceAll(" ", "_")}?redirect=true`;
  const res = await fetch(url, { headers: { Accept: "application/json" } });
  if (!res.ok) return null;
  const data = await res.json() as Summary;
  if (data.type === "disambiguation" || !data.extract) return null;
  return data;
}

async function searchTitles(query: string, limit = 5): Promise<SearchResult[]> {
  const searchUrl = new URL("https://en.wikipedia.org/w/api.php");
  searchUrl.searchParams.set("action", "query");
  searchUrl.searchParams.set("list", "search");
  searchUrl.searchParams.set("srsearch", query);
  searchUrl.searchParams.set("srlimit", String(limit));
  searchUrl.searchParams.set("format", "json");
  const res = await fetch(searchUrl, { headers: { Accept: "application/json" } });
  if (!res.ok) return [];
  const data = await res.json() as { query?: { search?: SearchResult[] } };
  return data.query?.search ?? [];
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 200, headers: corsHeaders });

  try {
    const url = new URL(req.url);
    const city = toTitleCase((url.searchParams.get("city") ?? "").trim());
    const rawState = (url.searchParams.get("state") ?? "").trim();
    if (!city) return response({ error: "City is required" }, 400);
    const stateName = STATE_NAMES[rawState.toUpperCase()] ?? rawState;
    const stateCode = rawState.toUpperCase();

    const isCounty = /county$/i.test(city);
    const placeLabel = isCounty ? city : `${city}, ${stateName}`;
    let summary = stateName ? await fetchSummary(placeLabel) : null;

    // For a county, also try "City County, State" without the redundant "County" word.
    if (!summary && isCounty && stateName) {
      const bare = city.replace(/county$/i, "").trim();
      if (bare) summary = await fetchSummary(`${bare} County, ${stateName}`);
    }

    if (!summary && !isCounty && stateName) {
      for (const suffix of ["Borough", "Township", "City", "Village", "Town", "CDP"]) {
        summary = await fetchSummary(`${city} ${suffix}, ${stateName}`);
        if (summary) break;
      }
    }

    // Restricted search fallback: look for Wikipedia articles that mention both the
    // place and the state, then pick the result whose title most closely matches.
    if (!summary) {
      const results = await searchTitles(`${city} ${stateName}`, 8);
      for (const r of results) {
        const t = r.title ?? "";
        if (!t) continue;
        const candidate = await fetchSummary(t);
        if (!candidate) continue;
        const lowerTitle = t.toLowerCase();
        const lowerCity = city.toLowerCase();
        const cityWord = lowerCity.replace(/ county$/i, "").trim();

        const titleMatchesPlace = lowerTitle === lowerCity ||
          lowerTitle === `${lowerCity}, ${stateName.toLowerCase()}` ||
          lowerTitle.startsWith(`${lowerCity}, `) ||
          (isCounty && lowerTitle === `${cityWord} county, ${stateName.toLowerCase()}`) ||
          (isCounty && lowerTitle === `${cityWord} county`);

        const snippetMentionsState = !r.snippet ||
          r.snippet.toLowerCase().includes(stateName.toLowerCase()) ||
          r.snippet.includes(stateCode);

        if (titleMatchesPlace && snippetMentionsState) {
          summary = candidate;
          break;
        }
      }
    }

    if (!summary) return response({ error: "Wikipedia article not found" }, 404);

    const title = summary.title ?? city;
    return response({
      title,
      extract: summary.extract ?? "",
      url: summary.content_urls?.desktop?.page ?? wikiTitleToUrl(title),
      thumbnail: summary.thumbnail?.source ?? null,
    });
  } catch {
    return response({ error: "Wikipedia lookup failed" }, 500);
  }
});








// redeploy 2026-12-01

// me-deploy-marker 12-01-26

// mt deployment marker 2026-12-09
