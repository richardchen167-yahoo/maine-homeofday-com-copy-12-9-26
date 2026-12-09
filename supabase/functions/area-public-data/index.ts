const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, PUT, DELETE, OPTIONS",
  "Access-Control-Allow-Headers": "Content-Type, Authorization, X-Client-Info, Apikey",
};

const STATE_FIPS: Record<string, string> = {
  AL: "01", AK: "02", AZ: "04", AR: "05", CA: "06", CO: "08", CT: "09", DE: "10", DC: "11",
  FL: "12", GA: "13", HI: "15", ID: "16", IL: "17", IN: "18", IA: "19", KS: "20", KY: "21",
  LA: "22", ME: "23", MD: "24", MA: "25", MI: "26", MN: "27", MS: "28", MO: "29", MT: "30",
  NE: "31", NV: "32", NH: "33", NJ: "34", NM: "35", NY: "36", NC: "37", ND: "38", OH: "39",
  OK: "40", OR: "41", PA: "42", RI: "44", SC: "45", SD: "46", TN: "47", TX: "48", UT: "49",
  VT: "50", VA: "51", WA: "53", WV: "54", WI: "55", WY: "56",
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

interface SchoolInfo {
  level: "Elementary" | "Middle" | "High";
  name: string;
  distance_miles: number;
  enrollment: number | null;
  student_teacher_ratio: number | null;
}

interface SchoolLevelBenchmark {
  state_avg_student_teacher_ratio: number | null;
  national_avg_student_teacher_ratio: number | null;
}

interface SchoolBenchmarks {
  Elementary: SchoolLevelBenchmark;
  Middle: SchoolLevelBenchmark;
  High: SchoolLevelBenchmark;
}

interface CrimeInfo {
  year: number;
  geography: string;
  violent_rate: number | null;
  property_rate: number | null;
  county_violent_rate: number | null;
  county_property_rate: number | null;
  state_violent_rate: number | null;
  state_property_rate: number | null;
  national_violent_rate: number | null;
  national_property_rate: number | null;
}

interface AgencyRow {
  agency_name?: unknown;
  agency_type_name?: unknown;
  ori?: unknown;
  counties?: unknown;
}

interface RateTotals {
  local_violent: number | null;
  local_property: number | null;
  county_violent: number | null;
  county_property: number | null;
  state_violent: number | null;
  state_property: number | null;
  national_violent: number | null;
  national_property: number | null;
}

function response(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

async function getJson(url: string): Promise<unknown | null> {
  try {
    const result = await fetch(url, { headers: { Accept: "application/json" } });
    if (!result.ok) return null;
    const text = (await result.text()).replace(/^\uFEFF/, "");
    return text ? JSON.parse(text) as unknown : null;
  } catch {
    return null;
  }
}

function normalize(value: string): string {
  return value.toLowerCase().replace(/[^a-z0-9]/g, "");
}

function milesBetween(lat1: number, lon1: number, lat2: number, lon2: number): number {
  const radius = 3958.8;
  const dLat = (lat2 - lat1) * Math.PI / 180;
  const dLon = (lon2 - lon1) * Math.PI / 180;
  const a = Math.sin(dLat / 2) ** 2 + Math.cos(lat1 * Math.PI / 180) * Math.cos(lat2 * Math.PI / 180) * Math.sin(dLon / 2) ** 2;
  return radius * 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
}

async function fetchFloodZone(lat: number, lon: number): Promise<{ zone: string; subtype: string | null } | null> {
  const params = new URLSearchParams({
    where: "1=1",
    geometry: `${lon},${lat}`,
    geometryType: "esriGeometryPoint",
    inSR: "4326",
    spatialRel: "esriSpatialRelIntersects",
    outFields: "FLD_ZONE,ZONE_SUBTY",
    returnGeometry: "false",
    f: "json",
  });
  const data = await getJson(`https://hazards.fema.gov/arcgis/rest/services/public/NFHL/MapServer/28/query?${params}`) as { features?: Array<{ attributes?: { FLD_ZONE?: string; ZONE_SUBTY?: string } }> } | null;
  const attributes = data?.features?.[0]?.attributes;
  if (!attributes?.FLD_ZONE) return null;
  return { zone: attributes.FLD_ZONE, subtype: attributes.ZONE_SUBTY || null };
}

const SCHOOL_LEVELS: SchoolInfo["level"][] = ["Elementary", "Middle", "High"];

function levelCode(level: SchoolInfo["level"]): number {
  return level === "Elementary" ? 1 : level === "Middle" ? 2 : 3;
}

// Student-teacher benchmarks: mean of per-school enrollment / teachers_fte.
// State averages are computed from the Education Data API and cached in the
// area_benchmarks table (one row per state/level); national averages are the
// mean of all state averages, also cached. Each scope is computed at most once.
function createSupabaseClient(): { url: string; key: string } | null {
  const url = Deno.env.get("SUPABASE_URL");
  const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? Deno.env.get("SUPABASE_ANON_KEY");
  if (!url || !key) return null;
  return { url, key };
}

async function restGet(url: string, key: string): Promise<unknown | null> {
  try {
    const result = await fetch(url, {
      headers: { Accept: "application/json", apikey: key, Authorization: `Bearer ${key}` },
    });
    if (!result.ok) return null;
    const text = (await result.text()).replace(/^\uFEFF/, "");
    return text ? JSON.parse(text) as unknown : null;
  } catch {
    return null;
  }
}

async function fetchSchoolsPage(fips: string, level: SchoolInfo["level"], page = 1): Promise<Array<Record<string, unknown>>> {
  const data = await getJson(
    `https://educationdata.urban.org/api/v1/schools/ccd/directory/2022/?fips=${fips}&school_level=${levelCode(level)}&page=${page}`,
  ) as { results?: Array<Record<string, unknown>>; next?: string | null } | null;
  return data?.results ?? [];
}

async function computeStateAverageRatio(fips: string, level: SchoolInfo["level"]): Promise<{ ratio: number | null; count: number }> {
  let total = 0;
  let count = 0;
  for (let page = 1; page <= 20; page++) {
    const results = await fetchSchoolsPage(fips, level, page);
    if (results.length === 0) break;
    for (const school of results) {
      if (school.school_status !== 1) continue;
      const enrollment = school.enrollment == null ? null : Number(school.enrollment);
      const teachers = school.teachers_fte == null ? null : Number(school.teachers_fte);
      if (enrollment == null || teachers == null || !Number.isFinite(enrollment) || !Number.isFinite(teachers) || teachers <= 0 || enrollment <= 0) continue;
      total += enrollment / teachers;
      count += 1;
    }
    if (results.length < 10000) break;
  }
  if (count === 0) return { ratio: null, count: 0 };
  return { ratio: Math.round((total / count) * 10) / 10, count };
}

async function getStateAverageRatio(stateFips: string, stateCode: string, level: SchoolInfo["level"]): Promise<number | null> {
  const client = createSupabaseClient();
  if (client) {
    const cached = await restGet(
      `${client.url}/rest/v1/area_benchmarks?select=avg_student_teacher_ratio&scope=eq.state&state_code=eq.${stateCode}&level=eq.${encodeURIComponent(level)}`,
      client.key,
    ) as Array<{ avg_student_teacher_ratio?: unknown }> | null;
    const cachedValue = Number(cached?.[0]?.avg_student_teacher_ratio);
    if (cached && cached.length > 0 && Number.isFinite(cachedValue)) return cachedValue;
  }

  const computed = await computeStateAverageRatio(stateFips, level);
  if (computed.ratio == null) return null;

  if (client) {
    await fetch(`${client.url}/rest/v1/area_benchmarks?on_conflict=scope,state_code,level`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${client.key}`,
        apikey: client.key,
        Prefer: "resolution=merge-duplicates,return=minimal",
      },
      body: JSON.stringify([{
        scope: "state",
        state_code: stateCode,
        level,
        avg_student_teacher_ratio: computed.ratio,
        school_count: computed.count,
      }]),
    }).catch(() => null);
  }
  return computed.ratio;
}

async function getNationalAverageRatio(level: SchoolInfo["level"]): Promise<number | null> {
  const client = createSupabaseClient();
  if (client) {
    const cached = await restGet(
      `${client.url}/rest/v1/area_benchmarks?select=avg_student_teacher_ratio&scope=eq.nation&state_code=eq.&level=eq.${encodeURIComponent(level)}`,
      client.key,
    ) as Array<{ avg_student_teacher_ratio?: unknown }> | null;
    const cachedValue = Number(cached?.[0]?.avg_student_teacher_ratio);
    if (cached && cached.length > 0 && Number.isFinite(cachedValue)) return cachedValue;
  }

  // National = mean of every state's cached average for this level.
  const stateRows = client
    ? await restGet(`${client.url}/rest/v1/area_benchmarks?select=avg_student_teacher_ratio&scope=eq.state&level=eq.${encodeURIComponent(level)}`, client.key) as Array<{ avg_student_teacher_ratio?: unknown }> | null
    : null;
  const stateAverages = (stateRows ?? [])
    .map((row) => Number(row.avg_student_teacher_ratio))
    .filter((value) => Number.isFinite(value) && value > 0);
  if (stateAverages.length < 20) return null;

  const national = Math.round((stateAverages.reduce((sum, value) => sum + value, 0) / stateAverages.length) * 10) / 10;
  if (client) {
    await fetch(`${client.url}/rest/v1/area_benchmarks?on_conflict=scope,state_code,level`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${client.key}`,
        apikey: client.key,
        Prefer: "resolution=merge-duplicates,return=minimal",
      },
      body: JSON.stringify([{
        scope: "nation",
        state_code: "",
        level,
        avg_student_teacher_ratio: national,
        school_count: stateAverages.length,
      }]),
    }).catch(() => null);
  }
  return national;
}

async function getSchoolBenchmarks(state: string): Promise<SchoolBenchmarks> {
  const fips = STATE_FIPS[state];
  const empty: SchoolLevelBenchmark = { state_avg_student_teacher_ratio: null, national_avg_student_teacher_ratio: null };
  if (!fips) return { Elementary: empty, Middle: empty, High: empty };

  const levels: SchoolInfo["level"][] = ["Elementary", "Middle", "High"];
  const entries = await Promise.all(levels.map(async (level) => {
    const [stateAvg, nationalAvg] = await Promise.all([
      getStateAverageRatio(fips, state, level),
      getNationalAverageRatio(level),
    ]);
    const benchmark: SchoolLevelBenchmark = {
      state_avg_student_teacher_ratio: stateAvg,
      national_avg_student_teacher_ratio: nationalAvg,
    };
    return [level, benchmark] as const;
  }));
  return Object.fromEntries(entries) as unknown as SchoolBenchmarks;
}

async function fetchSchools(lat: number, lon: number, state: string): Promise<SchoolInfo[]> {
  const fips = STATE_FIPS[state];
  if (!fips) return [];
  const data = await getJson(`https://educationdata.urban.org/api/v1/schools/ccd/directory/2022/?fips=${fips}`) as { results?: Array<Record<string, unknown>> } | null;
  const results = data?.results ?? [];
  const nearest: Partial<Record<SchoolInfo["level"], SchoolInfo>> = {};
  for (const school of results) {
    if (school.school_status !== 1 || school.latitude == null || school.longitude == null) continue;
    const schoolLat = Number(school.latitude);
    const schoolLon = Number(school.longitude);
    if (!Number.isFinite(schoolLat) || !Number.isFinite(schoolLon)) continue;
    const schoolLevel = Number(school.school_level);
    const level: SchoolInfo["level"] | null = schoolLevel === 1 ? "Elementary" : schoolLevel === 2 ? "Middle" : schoolLevel === 3 ? "High" : null;
    if (!level) continue;
    const distance = milesBetween(lat, lon, schoolLat, schoolLon);
    const enrollment = school.enrollment == null ? null : Number(school.enrollment);
    const teachers = school.teachers_fte == null ? null : Number(school.teachers_fte);
    const info: SchoolInfo = {
      level,
      name: String(school.school_name ?? "Public school"),
      distance_miles: Math.round(distance * 10) / 10,
      enrollment: enrollment != null && Number.isFinite(enrollment) ? enrollment : null,
      student_teacher_ratio: teachers != null && teachers > 0 && enrollment != null && Number.isFinite(enrollment)
        ? Math.round((enrollment / teachers) * 10) / 10
        : null,
    };
    if (!nearest[level] || distance < nearest[level]!.distance_miles) nearest[level] = info;
  }
  return SCHOOL_LEVELS.map((level) => nearest[level]).filter((school): school is SchoolInfo => Boolean(school));
}

function averageRate(value: unknown): number | null {
  if (!value || typeof value !== "object") return null;
  const numbers = Object.values(value as Record<string, unknown>).map(Number).filter(Number.isFinite);
  if (numbers.length === 0) return null;
  return Math.round((numbers.reduce((sum, number) => sum + number, 0) / numbers.length) * 10) / 10;
}

function findAgency(agencies: AgencyRow[], type: "City" | "County", key: string): AgencyRow | null {
  return agencies.find((agency) => {
    if (agency.agency_type_name !== type) return false;
    if (type === "City") {
      const agencyName = normalize(String(agency.agency_name ?? ""));
      return key && agencyName.includes(key);
    }
    const agencyCounties = normalize(String(agency.counties ?? ""));
    return agencyCounties.includes(key) || key.includes(agencyCounties);
  }) ?? null;
}

async function fetchAgencyRates(ori: string, year: number): Promise<{ violent: Record<string, unknown> | null; property: Record<string, unknown> | null }> {
  const [violent, property] = await Promise.all([
    getJson(`https://cde.ucr.cjis.gov/LATEST/summarized/agency/${encodeURIComponent(ori)}/violent-crime?from=01-${year}&to=12-${year}&type=totals`),
    getJson(`https://cde.ucr.cjis.gov/LATEST/summarized/agency/${encodeURIComponent(ori)}/property-crime?from=01-${year}&to=12-${year}&type=totals`),
  ]);
  return {
    violent: (violent as { offenses?: { rates?: Record<string, unknown> } } | null)?.offenses?.rates ?? null,
    property: (property as { offenses?: { rates?: Record<string, unknown> } } | null)?.offenses?.rates ?? null,
  };
}

async function fetchCrime(city: string, county: string, state: string): Promise<CrimeInfo | null> {
  const stateName = STATE_NAMES[state];
  if (!stateName) return null;
  const agencyData = await getJson(`https://cde.ucr.cjis.gov/LATEST/agency/byStateAbbr/${state}`) as Record<string, Array<Record<string, unknown>>> | null;
  if (!agencyData) return null;
  const agencies = Object.values(agencyData).flat() as AgencyRow[];

  const cityKey = normalize(city.replace(/\s+(city|town|village|borough|township|cdp)$/i, ""));
  const countyKey = normalize(county.replace(/\s+county$/i, ""));
  const localAgency = findAgency(agencies, "City", cityKey) ?? findAgency(agencies, "County", countyKey);
  const countyAgency = findAgency(agencies, "County", countyKey);
  const localOri = localAgency?.ori;
  if (typeof localOri !== "string") return null;
  const countyOri = countyAgency?.ori;

  for (const year of [2024, 2023, 2022]) {
    const [localRates, countyRates] = await Promise.all([
      fetchAgencyRates(localOri, year),
      typeof countyOri === "string" && countyOri !== localOri ? fetchAgencyRates(countyOri, year) : Promise.resolve({ violent: null, property: null }),
    ]);
    if (!localRates.violent && !localRates.property) continue;

    const isLocalKey = (key: string) => key.endsWith("Offenses") && !key.includes("United States") && !key.startsWith(stateName);
    const violentKeys = localRates.violent ? Object.keys(localRates.violent) : [];
    const propertyKeys = localRates.property ? Object.keys(localRates.property) : [];
    const localViolentKey = violentKeys.find(isLocalKey);
    const localPropertyKey = propertyKeys.find(isLocalKey);
    const stateViolentKey = violentKeys.find((key) => key === `${stateName} Offenses`);
    const statePropertyKey = propertyKeys.find((key) => key === `${stateName} Offenses`);
    const nationalViolentKey = violentKeys.find((key) => key === "United States Offenses");
    const nationalPropertyKey = propertyKeys.find((key) => key === "United States Offenses");

    const countyViolentKey = countyRates.violent ? Object.keys(countyRates.violent).find(isLocalKey) : undefined;
    const countyPropertyKey = countyRates.property ? Object.keys(countyRates.property).find(isLocalKey) : undefined;

    const totals: RateTotals = {
      local_violent: localViolentKey ? averageRate(localRates.violent[localViolentKey]) : null,
      local_property: localPropertyKey ? averageRate(localRates.property[localPropertyKey]) : null,
      county_violent: countyViolentKey && countyRates.violent ? averageRate(countyRates.violent[countyViolentKey]) : null,
      county_property: countyPropertyKey && countyRates.property ? averageRate(countyRates.property[countyPropertyKey]) : null,
      state_violent: stateViolentKey ? averageRate(localRates.violent[stateViolentKey]) : null,
      state_property: statePropertyKey ? averageRate(localRates.property[statePropertyKey]) : null,
      national_violent: nationalViolentKey ? averageRate(localRates.violent[nationalViolentKey]) : null,
      national_property: nationalPropertyKey ? averageRate(localRates.property[nationalPropertyKey]) : null,
    };
    if (totals.local_violent != null || totals.local_property != null) {
      return {
        year,
        geography: String(localAgency.agency_name ?? county),
        violent_rate: totals.local_violent,
        property_rate: totals.local_property,
        county_violent_rate: localOri === countyOri ? totals.local_violent : totals.county_violent,
        county_property_rate: localOri === countyOri ? totals.local_property : totals.county_property,
        state_violent_rate: totals.state_violent,
        state_property_rate: totals.state_property,
        national_violent_rate: totals.national_violent,
        national_property_rate: totals.national_property,
      };
    }
  }
  return null;
}

async function fetchRadon(county: string, state: string): Promise<{ county: string; zone: string } | null> {
  if (!STATE_NAMES[state] || !county) return null;
  const data = await getJson("https://www.epa.gov/system/files/other-files/2024-06/radon-zones-202406.json") as { data?: Array<Record<string, string>> } | null;
  const target = normalize(`${county.replace(/\s+county$/i, "")}${state}`);
  const row = data?.data?.find((item) => normalize(String(item["County,State"] ?? "")).startsWith(target));
  if (!row || !/^\d$/.test(row.Zone ?? "")) return null;
  return { county: row["COUNTY LABEL"] ?? `${county} County`, zone: row.Zone };
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 200, headers: corsHeaders });
  try {
    const url = new URL(req.url);
    const lat = Number(url.searchParams.get("lat"));
    const lon = Number(url.searchParams.get("lon"));
    const state = (url.searchParams.get("state") ?? "").trim().toUpperCase();
    const city = (url.searchParams.get("city") ?? "").trim();
    const county = (url.searchParams.get("county") ?? "").trim();
    if (!Number.isFinite(lat) || !Number.isFinite(lon) || !STATE_FIPS[state]) return response({ error: "Valid US coordinates and state are required" }, 400);

    const [flood, schools, crime, radon, benchmarks] = await Promise.all([
      fetchFloodZone(lat, lon),
      fetchSchools(lat, lon, state),
      fetchCrime(city, county, state),
      fetchRadon(county, state),
      getSchoolBenchmarks(state),
    ]);
    return response({ flood, schools, crime, radon, benchmarks });
  } catch {
    return response({ error: "Area data lookup failed" }, 500);
  }
});
// redeploy 2026-12-01

// me-deploy-marker 12-01-26

// mt deployment marker 2026-12-09
