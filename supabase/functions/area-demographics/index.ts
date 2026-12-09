// Deploy: utusfldbswddlyrnxxfe
const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, PUT, DELETE, OPTIONS",
  "Access-Control-Allow-Headers": "Content-Type, Authorization, X-Client-Info, Apikey",
};

type CensusMetric = number | null;

interface CensusScope {
  name: string;
  population: CensusMetric;
  medianAge: CensusMetric;
  medianHouseholdIncome: CensusMetric;
  medianHomeValue: CensusMetric;
  medianGrossRent: CensusMetric;
  medianYearBuilt: CensusMetric;
  ownerOccupiedPercent: CensusMetric;
}

function response(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

async function safeJson(res: Response): Promise<unknown> {
  const text = await res.text();
  if (!text) throw new Error(`Empty response from ${res.url} (status ${res.status})`);
  try {
    return JSON.parse(text);
  } catch {
    throw new Error(`Invalid JSON from ${res.url}: ${text.slice(0, 200)}`);
  }
}

function numericValue(value: unknown): number | null {
  if (value === null || value === undefined || value === "" || value === "-666666666") return null;
  const parsed = Number(value);
  return Number.isFinite(parsed) ? parsed : null;
}

function scopeFromRow(row: unknown[], fallbackName: string): CensusScope {
  const occupied = numericValue(row[7]);
  const ownerOccupied = numericValue(row[8]);
  return {
    name: String(row[0] ?? fallbackName),
    population: numericValue(row[1]),
    medianAge: numericValue(row[2]),
    medianHouseholdIncome: numericValue(row[3]),
    medianHomeValue: numericValue(row[4]),
    medianGrossRent: numericValue(row[5]),
    medianYearBuilt: numericValue(row[6]),
    ownerOccupiedPercent: occupied != null && occupied > 0 && ownerOccupied != null
      ? Math.round((ownerOccupied / occupied) * 1000) / 10
      : null,
  };
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 200, headers: corsHeaders });

  try {
    const url = new URL(req.url);
    const lat = Number(url.searchParams.get("lat"));
    const lon = Number(url.searchParams.get("lon"));
    const requestedCity = url.searchParams.get("city")?.trim() ?? "";
    const requestedState = url.searchParams.get("state")?.trim().toUpperCase() ?? "";
    if (!Number.isFinite(lat) || !Number.isFinite(lon) || lat < 17 || lat > 73 || lon < -180 || lon > -60) {
      return response({ error: "Valid US coordinates are required" }, 400);
    }

    const censusKey = Deno.env.get("CENSUS_API_KEY") ?? Deno.env.get("US_CENSUS_API_KEY");
    const keySuffix = censusKey ? `&key=${encodeURIComponent(censusKey)}` : "";
    const geocoderUrl = new URL("https://geocoding.geo.census.gov/geocoder/geographies/coordinates");
    geocoderUrl.searchParams.set("x", String(lon));
    geocoderUrl.searchParams.set("y", String(lat));
    geocoderUrl.searchParams.set("benchmark", "Public_AR_Current");
    geocoderUrl.searchParams.set("vintage", "Current_Current");
    geocoderUrl.searchParams.set("format", "json");

    const geocoderResponse = await fetch(geocoderUrl, { headers: { Accept: "application/json" } });
    if (!geocoderResponse.ok) return response({ error: "Census geography lookup failed" }, 502);
    const geocoderData = await safeJson(geocoderResponse) as {
      result?: { geographies?: Record<string, Array<Record<string, string>>> };
    };
    const geographies = geocoderData.result?.geographies ?? {};
    const tract = geographies["Census Tracts"]?.[0];
    if (!tract?.STATE || !tract.COUNTY || !tract.TRACT) return response({ error: "No Census tract found" }, 404);

    const place = geographies["Incorporated Places"]?.[0] ?? geographies["Census Designated Places"]?.[0];
    const variables = "NAME,B01003_001E,B01002_001E,B19013_001E,B25077_001E,B25064_001E,B25035_001E,B25003_001E,B25003_002E";
    const fetchAcsScope = async (geography: string, fallbackName: string): Promise<CensusScope | null> => {
      for (const year of [2023, 2022, 2021]) {
        const acsUrl = `https://api.census.gov/data/${year}/acs/acs5?get=${variables}&${geography}${keySuffix}`;
        const acsResponse = await fetch(acsUrl, { headers: { Accept: "application/json" }, redirect: "follow" });
        if (!acsResponse.ok || acsResponse.status === 204) {
          console.log(`ACS ${year} ${geography} -> HTTP ${acsResponse.status}`);
          continue;
        }
        const rows = await safeJson(acsResponse);
        if (Array.isArray(rows) && rows.length >= 2 && Array.isArray(rows[1])) {
          return scopeFromRow(rows[1] as unknown[], fallbackName);
        }
        console.log(`ACS ${year} ${geography} -> unexpected body: ${JSON.stringify(rows).slice(0, 200)}`);
      }
      return null;
    };

    const tractScope = await fetchAcsScope(
      `for=tract:${encodeURIComponent(tract.TRACT)}&in=state:${encodeURIComponent(tract.STATE)}&in=county:${encodeURIComponent(tract.COUNTY)}`,
      tract.NAME ?? "Neighborhood",
    );
    const countyScope = await fetchAcsScope(
      `for=county:${encodeURIComponent(tract.COUNTY)}&in=state:${encodeURIComponent(tract.STATE)}`,
      "County",
    );
    const stateScope = await fetchAcsScope(
      `for=state:${encodeURIComponent(tract.STATE)}`,
      "State",
    );
    const nationScope = await fetchAcsScope("for=us:*", "United States");

    let cityScope: CensusScope | null = null;
    if (requestedCity && requestedState) {
      const placesUrl = `https://api.census.gov/data/2023/acs/acs5?get=NAME&for=place:*&in=state:${encodeURIComponent(tract.STATE)}${keySuffix}`;
      const placesResponse = await fetch(placesUrl, { headers: { Accept: "application/json" } });
      if (placesResponse.ok) {
        const placeRows = await safeJson(placesResponse) as unknown[];
        const normalizedRequestedCity = requestedCity.toLowerCase().replace(/\\s+(city|town|village|cdp)$/i, "").trim();
        const matchingPlace = Array.isArray(placeRows)
          ? placeRows.slice(1).find((row) => {
            if (!Array.isArray(row)) return false;
            const placeName = String(row[0] ?? "").split(",")[0].replace(/\\s+(city|town|village|cdp)$/i, "").trim().toLowerCase();
            return placeName === normalizedRequestedCity;
          }) as string[] | undefined
          : undefined;
        if (matchingPlace?.[2]) {
          cityScope = await fetchAcsScope(
            `for=place:${encodeURIComponent(matchingPlace[2])}&in=state:${encodeURIComponent(tract.STATE)}`,
            requestedCity,
          );
        }
      }
    }
    if (!cityScope && place?.PLACE) {
      cityScope = await fetchAcsScope(
        `for=place:${encodeURIComponent(place.PLACE)}&in=state:${encodeURIComponent(place.STATE ?? tract.STATE)}`,
        place.NAME ?? "City",
      );
    }

    if (!tractScope && !countyScope && !cityScope && !stateScope && !nationScope) {
      return response({ error: "Census demographics lookup failed" }, 502);
    }
    return response({
      neighborhood: tractScope,
      city: cityScope,
      county: countyScope,
      state: stateScope,
      nation: nationScope,
    });
  } catch (err) {
    const message = err instanceof Error ? err.message : String(err);
    return response({ error: "Demographics lookup failed", detail: message }, 500);
  }
});
// redeploy 2026-12-01

// me-deploy-marker 12-01-26

// me-deploy-marker retry 12-01-26 b

// mt deployment marker 2026-12-09
