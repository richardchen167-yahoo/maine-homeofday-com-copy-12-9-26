// Deploy: utusfldbswddlyrnxxfe
// homes-generic-crawler v2
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, PUT, DELETE, OPTIONS",
  "Access-Control-Allow-Headers":
    "Content-Type, Authorization, X-Client-Info, Apikey",
};

// ─── Utilities ───────────────────────────────────────────────────────────────

function getTodayEST(): string {
  const estStr = new Intl.DateTimeFormat("en-US", {
    timeZone: "America/New_York",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).format(new Date());
  const [mo, dy, yr] = estStr.split("/");
  return `${yr}-${mo}-${dy}`;
}

function addDays(dateStr: string, days: number): string {
  const [y, m, d] = dateStr.split("-").map(Number);
  const date = new Date(y, m - 1, d);
  date.setDate(date.getDate() + days);
  return `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, "0")}-${String(date.getDate()).padStart(2, "0")}`;
}

function toTitleCase(s: string): string {
  return s.replace(/\w\S*/g, (w) =>
    w.charAt(0).toUpperCase() + w.slice(1).toLowerCase()
  );
}

function addressToKey(address: string): string {
  return address
    .replace(/[^a-zA-Z0-9]/g, "")
    .toLowerCase()
    .slice(0, 48);
}

// ─── Config-driven types ─────────────────────────────────────────────────────

type Platform = "socrata" | "arcgis" | "carto";

interface EraNote {
  maxYear: number;
  note: string;
}

interface FieldMap {
  // Address fields — either a single `address` or components
  address?: string; // single full-address field
  street_num?: string;
  street_name?: string;
  street_type?: string;
  city?: string;
  zip?: string;
  // Property fields
  year_built: string;
  sqft: string;
  bedrooms?: string;
  full_baths?: string;
  half_baths?: string;
  bathrooms?: string; // combined baths (alternative to full+half)
  floors?: string;
  lot_sqft?: string;
  style?: string; // raw style/type from source
  property_class?: string; // building class code
  construction?: string; // exterior wall / construction type
  neighborhood?: string;
}

interface CityConfig {
  name: string;
  state: string;
  platform: Platform;
  endpoint: string;
  // Platform-specific fetch params
  select?: string; // Socrata $select
  filter: string; // Socrata $where, ArcGIS where, Carto WHERE
  outFields?: string; // ArcGIS outFields
  table?: string; // Carto table name
  maxOffset: number;
  limit: number;
  // Field mapping
  fields: FieldMap;
  // How to format the address from fields
  addressFormat: "single" | "components" | "multi";
  addressParts?: string[];
  addressSuffix?: string; // e.g. ", San Francisco, CA"
  // Content generation
  source: string; // attribution line
  eras: EraNote[];
  eraDefault: string;
  // Minimum thresholds
  minYear?: number;
  minSqft?: number;
  // Cook County IL special handling
  cookCountyCity?: string;
}

// ─── City Configurations ─────────────────────────────────────────────────────

// Helper to build a CT city config (all use the same proven statewide CAMA endpoint)
function ctCity(
  name: string,
  eras: EraNote[],
  eraDefault: string,
  maxOffset = 25_000
): CityConfig {
  return {
    name,
    state: "CT",
    platform: "socrata",
    endpoint: "https://data.ct.gov/resource/rny9-6ak2.json",
    select:
      "location,property_city,ayb,living_area,number_of_bedroom,number_of_baths,number_of_half_baths,style_desc,stories,total_rooms",
    filter: `living_area > '500' AND ayb > '1700' AND number_of_bedroom > '0' AND property_city = '${name}'`,
    maxOffset,
    limit: 300,
    fields: {
      address: "location",
      city: "property_city",
      year_built: "ayb",
      sqft: "living_area",
      bedrooms: "number_of_bedroom",
      full_baths: "number_of_baths",
      half_baths: "number_of_half_baths",
      floors: "stories",
      style: "style_desc",
    },
    addressFormat: "single",
    addressSuffix: `, ${name}, CT`,
    source: "CT Office of Policy and Management CAMA (public record)",
    eras,
    eraDefault,
  };
}

const CITY_CONFIGS: CityConfig[] = [
  // ── CT cities (all use the proven statewide CAMA dataset) ──
  ctCity("New Haven", [
    { maxYear: 1800, note: "A Colonial-era home from one of America's oldest cities — founded in 1638 as a Puritan colony." },
    { maxYear: 1870, note: "An antebellum home from New Haven's industrial heyday — the city that gave America the Winchester rifle and the lollipop." },
    { maxYear: 1920, note: "A Victorian/Edwardian home from New Haven's Elm City era of Yale University expansion and Italian immigrant neighborhoods." },
    { maxYear: 1960, note: "An interwar/postwar home from the era when New Haven was a national model for urban renewal (for better and worse)." },
  ], "A modern build in the Elm City — home of Yale University and America's best pizza.", 30_000),

  ctCity("Bridgeport", [
    { maxYear: 1870, note: "An antebellum home from Bridgeport's P.T. Barnum era — the showman served as the city's mayor." },
    { maxYear: 1920, note: "A Victorian/Edwardian home from Bridgeport's industrial peak as an armaments and sewing machine manufacturing center." },
    { maxYear: 1960, note: "An interwar/postwar home from the era of Bridgeport's GE factories and munitions plants." },
  ], "A modern build in Connecticut's largest city.", 30_000),

  ctCity("Stamford", [
    { maxYear: 1870, note: "An antebellum home from Stamford's days as a New England farming and fishing village." },
    { maxYear: 1920, note: "A Victorian/Edwardian home from the era when Stamford's railroad connection to New York made it an early commuter suburb." },
    { maxYear: 1970, note: "A postwar build from the era when corporate headquarters began relocating from Manhattan to Stamford's I-95 corridor." },
  ], "A modern build in Connecticut's corporate capital — home to more Fortune 500 headquarters per capita than any other US city.", 20_000),

  ctCity("Waterbury", [
    { maxYear: 1870, note: "An antebellum home from Waterbury's rise as the Brass City — by 1850 it produced more brass than anywhere else in the world." },
    { maxYear: 1920, note: "A Victorian/Edwardian home from Waterbury's peak as a manufacturing powerhouse — clocks, buttons, and brass fittings for the entire nation." },
    { maxYear: 1960, note: "An interwar/postwar home from the era when Waterbury's brass mills employed 30,000 workers at peak production." },
  ], "A modern build in the Brass City — once the manufacturing capital of New England.", 20_000),

  ctCity("Norwalk", [
    { maxYear: 1800, note: "A Colonial-era home from Norwalk's founding period — the town was burned by British troops in 1779 and rebuilt from scratch." },
    { maxYear: 1870, note: "An antebellum home from Norwalk's oystering heyday — the town shipped millions of oysters to New York markets by rail." },
    { maxYear: 1920, note: "A Victorian/Edwardian home from Norwalk's hatting industry era — the city's factories produced a quarter of America's hats." },
    { maxYear: 1970, note: "A postwar build from the era when I-95 transformed Norwalk from a factory town into a New York commuter suburb." },
  ], "A modern build in one of Connecticut's fastest-growing cities along the Gold Coast.", 15_000),

  ctCity("Danbury", [
    { maxYear: 1870, note: "An antebellum home from Danbury's early days as the Hat City — by 1860 it was America's hat-making capital." },
    { maxYear: 1920, note: "A Victorian/Edwardian home from Danbury's peak as a millinery center employing thousands of immigrant workers." },
    { maxYear: 1960, note: "An interwar/postwar home from the era when Danbury's hat industry declined and the city reinvented itself." },
  ], "A modern build in the former Hat City of America — now a diverse suburb in western Connecticut.", 12_000),

  ctCity("New London", [
    { maxYear: 1800, note: "A Colonial-era home from New London's founding period — a whaling port since the 1700s that rivaled Nantucket." },
    { maxYear: 1870, note: "An antebellum home from New London's whaling and maritime era — the city was one of the world's busiest ports." },
    { maxYear: 1920, note: "A Victorian/Edwardian home from the era when the US Coast Guard Academy and Electric Boat submarine works transformed the city." },
    { maxYear: 1960, note: "A postwar home from the Cold War era when New London's submarine base became the Navy's primary East Coast sub port." },
  ], "A modern build in the Whaling City — home of the US Coast Guard Academy and the submarine capital of the world.", 10_000),

  ctCity("Middletown", [
    { maxYear: 1800, note: "A Colonial-era home from Middletown's days as Connecticut's wealthiest and largest city — it was bigger than Hartford until 1800." },
    { maxYear: 1870, note: "An antebellum home from Middletown's maritime commerce era on the Connecticut River." },
    { maxYear: 1920, note: "A Victorian/Edwardian home from the era of Wesleyan University's growth and Middletown's insurance industry." },
  ], "A modern build in a Connecticut River town — home of Wesleyan University.", 10_000),

  ctCity("Meriden", [
    { maxYear: 1870, note: "An antebellum home from Meriden's rise as the Silver City — its factories produced most of America's silverware." },
    { maxYear: 1920, note: "A Victorian/Edwardian home from Meriden's industrial peak when International Silver employed thousands." },
    { maxYear: 1960, note: "An interwar/postwar home from the era of Meriden's manufacturing decline and suburban transformation." },
  ], "A modern build in the former Silver City of America.", 10_000),

  ctCity("Bristol", [
    { maxYear: 1870, note: "An antebellum home from Bristol's clockmaking era — the city produced more clocks than anywhere else in the world." },
    { maxYear: 1920, note: "A Victorian/Edwardian home from Bristol's industrial diversification into springs, ball bearings, and brass goods." },
    { maxYear: 1960, note: "A postwar home from the era when ESPN was founded in Bristol in 1979, transforming the city's identity." },
  ], "A modern build in the Clock City — home of ESPN's worldwide headquarters.", 10_000),
];

// ─── Generic fetch functions ─────────────────────────────────────────────────

async function fetchSocrata(
  cfg: CityConfig
): Promise<Record<string, unknown>[]> {
  const offset = Math.floor(Math.random() * cfg.maxOffset);
  const url = `${cfg.endpoint}?$where=${encodeURIComponent(cfg.filter)}&$limit=${cfg.limit}&$offset=${offset}${cfg.select ? `&$select=${cfg.select}` : ""}`;
  try {
    const res = await fetch(url, { signal: AbortSignal.timeout(15000) });
    if (!res.ok) return [];
    const data = await res.json();
    return Array.isArray(data) ? data : [];
  } catch {
    return [];
  }
}

async function fetchArcGIS(
  cfg: CityConfig
): Promise<Record<string, unknown>[]> {
  const offset = Math.floor(Math.random() * cfg.maxOffset);
  const url = `${cfg.endpoint}?where=${encodeURIComponent(cfg.filter)}&outFields=${cfg.outFields ?? "*"}&resultRecordCount=${cfg.limit}&resultOffset=${offset}&f=json`;
  try {
    const res = await fetch(url, { signal: AbortSignal.timeout(15000) });
    if (!res.ok) return [];
    const json = (await res.json()) as {
      features?: Array<{ attributes: Record<string, unknown> }>;
    };
    return (json.features ?? []).map((f) => f.attributes);
  } catch {
    return [];
  }
}

async function fetchCarto(
  cfg: CityConfig
): Promise<Record<string, unknown>[]> {
  const offset = Math.floor(Math.random() * cfg.maxOffset);
  const selectFields = cfg.select ?? "*";
  const sql = `SELECT ${selectFields} FROM ${cfg.table} WHERE ${cfg.filter} ORDER BY random() LIMIT ${cfg.limit} OFFSET ${offset}`;
  const url = `${cfg.endpoint}?q=${encodeURIComponent(sql)}`;
  try {
    const res = await fetch(url, { signal: AbortSignal.timeout(15000) });
    if (!res.ok) return [];
    const json = (await res.json()) as {
      rows?: Record<string, unknown>[];
    };
    return json.rows ?? [];
  } catch {
    return [];
  }
}

async function fetchRecords(
  cfg: CityConfig
): Promise<Record<string, unknown>[]> {
  switch (cfg.platform) {
    case "socrata":
      return fetchSocrata(cfg);
    case "arcgis":
      return fetchArcGIS(cfg);
    case "carto":
      return fetchCarto(cfg);
  }
}

// ─── Generic normalizer ─────────────────────────────────────────────────────

function getField(
  r: Record<string, unknown>,
  field: string | undefined
): string {
  if (!field) return "";
  return String(r[field] ?? "");
}

function getNumField(
  r: Record<string, unknown>,
  field: string | undefined
): number {
  if (!field) return 0;
  const raw = String(r[field] ?? "0").replace(/[^0-9.]/g, "");
  return parseFloat(raw) || 0;
}

interface NormalizedRecord {
  address: string;
  fileKey: string;
  year: number;
  sqft: number;
  beds?: number;
  baths?: number;
  floors?: number;
  lotSqft?: number;
  style: string;
  neighborhood?: string;
  features: string[];
}

function resolveStyle(
  year: number,
  styleRaw: string,
  constructionRaw: string,
  classRaw: string,
  floors: number
): string {
  const s = styleRaw.toLowerCase();
  const c = constructionRaw.toLowerCase();

  // Try to match known style keywords
  if (s.includes("colonial")) return "Colonial home";
  if (s.includes("cape cod") || s.includes("cape")) return "Cape Cod";
  if (s.includes("ranch")) return s.includes("raised") ? "Raised ranch" : "Ranch home";
  if (s.includes("split")) return "Split-level home";
  if (s.includes("bungalow")) return "Bungalow";
  if (s.includes("craftsman")) return "Craftsman home";
  if (s.includes("victorian")) return "Victorian home";
  if (s.includes("tudor")) return "Tudor home";
  if (s.includes("contemporary") || s.includes("modern")) return "Contemporary home";
  if (s.includes("cottage")) return "Cottage";
  if (s.includes("townhouse") || s.includes("town")) return "Townhouse";
  if (s.includes("row")) return "Rowhouse";
  if (s.includes("duplex") || s.includes("two fam") || s.includes("2 fam")) return "Duplex";
  if (s.includes("multi")) return "Multi-family dwelling";
  if (s.includes("condo")) return year < 1940 ? "Converted condominium" : "Condominium";
  if (s.includes("mediterranean")) return "Mediterranean-style home";
  if (s.includes("spanish")) return "Spanish Colonial home";

  // Try construction material
  const material = c.includes("brick")
    ? "Brick"
    : c.includes("stone")
      ? "Stone"
      : c.includes("stucco")
        ? "Stucco"
        : c.includes("frame") || c.includes("wood")
          ? "Frame"
          : "";

  // Floor-based description
  const floorDesc =
    floors > 2
      ? "three-story home"
      : floors > 1
        ? "two-story home"
        : "single-story home";

  if (material) return `${material} ${floorDesc}`;

  // Year-based fallback
  if (year < 1870) return "Historic residence";
  if (year < 1900) return "Victorian-era home";
  if (year < 1920) return "Edwardian-era home";
  if (year < 1940) return "Pre-war home";
  if (year < 1960) return "Postwar home";
  if (year < 1980) return "Mid-century home";
  return "Single-family home";
}

function normalizeRecord(
  r: Record<string, unknown>,
  cfg: CityConfig
): NormalizedRecord | null {
  const f = cfg.fields;
  const year = Math.floor(getNumField(r, f.year_built));
  const sqft = Math.floor(getNumField(r, f.sqft));
  const minYear = cfg.minYear ?? 1700;
  const minSqft = cfg.minSqft ?? 500;

  if (!year || year < minYear || year > 2026 || sqft < minSqft) return null;

  // Build address
  let address: string;
  if (cfg.addressFormat === "single" && f.address) {
    const raw = getField(r, f.address).trim();
    if (!raw) return null;
    address = toTitleCase(raw);
    // Append city/state suffix if not already present
    if (cfg.addressSuffix && !raw.includes(",")) {
      address += cfg.addressSuffix;
    } else if (cfg.addressSuffix && !address.toLowerCase().includes(cfg.state.toLowerCase())) {
      address += cfg.addressSuffix;
    }
  } else if (cfg.addressFormat === "components") {
    const parts = [
      getField(r, f.street_num),
      toTitleCase(getField(r, f.street_name)),
      (getField(r, f.street_type) ?? "").toUpperCase(),
    ]
      .filter(Boolean)
      .join(" ");
    if (!parts) return null;
    const city = getField(r, f.city) || cfg.name;
    const zip = getField(r, f.zip);
    address = `${parts}, ${toTitleCase(city)}, ${cfg.state}${zip ? " " + zip : ""}`;
  } else if (cfg.addressFormat === "multi" && cfg.addressParts) {
    const parts = cfg.addressParts
      .map((p) => getField(r, p)?.trim())
      .filter(Boolean)
      .join(" ");
    if (!parts) return null;
    address = toTitleCase(parts);
    if (cfg.addressSuffix) address += cfg.addressSuffix;
  } else {
    return null;
  }

  const beds = getNumField(r, f.bedrooms) || undefined;
  const fbath = getNumField(r, f.full_baths);
  const hbath = getNumField(r, f.half_baths);
  const combinedBath = getNumField(r, f.bathrooms);
  const baths =
    combinedBath > 0
      ? combinedBath
      : fbath + (hbath ? hbath * 0.5 : 0) || undefined;
  const floors = getNumField(r, f.floors) || undefined;
  const lotSqft = getNumField(r, f.lot_sqft) || undefined;

  const styleRaw = getField(r, f.style);
  const constructionRaw = getField(r, f.construction);
  const classRaw = getField(r, f.property_class);
  const style = resolveStyle(
    year,
    styleRaw,
    constructionRaw,
    classRaw,
    floors ?? 1
  );

  const neighborhood = getField(r, f.neighborhood) || undefined;

  const features: string[] = [];
  if (beds && beds > 0) features.push(`${beds} bed`);
  if (baths && baths > 0) features.push(`${baths} bath`);
  if (floors && floors > 1) features.push(`${floors} stories`);
  if (lotSqft && lotSqft > 0)
    features.push(`${lotSqft.toLocaleString()} sq ft lot`);

  return {
    address,
    fileKey: addressToKey(address),
    year,
    sqft,
    beds,
    baths,
    floors,
    lotSqft,
    style,
    neighborhood,
    features,
  };
}

// ─── Content builder ─────────────────────────────────────────────────────────

function getEraNote(
  year: number,
  eras: EraNote[],
  defaultNote: string
): string {
  for (const e of eras) {
    if (year < e.maxYear) return e.note;
  }
  return defaultNote;
}

function buildContent(rec: NormalizedRecord, cfg: CityConfig): string {
  const eraNote = getEraNote(rec.year, cfg.eras, cfg.eraDefault);
  const neighborhoodStr = rec.neighborhood ? ` in ${rec.neighborhood}` : "";
  const parts = [
    `${rec.style} at ${rec.address}. Built ${rec.year} · ${rec.sqft.toLocaleString()} sq ft${rec.lotSqft ? ` on ${rec.lotSqft.toLocaleString()} sq ft lot` : ""}.`,
    rec.features.length
      ? rec.features
          .join(" · ")
          .replace(/^\w/, (c) => c.toUpperCase()) + "."
      : "",
    `Located${neighborhoodStr}. ${eraNote}`,
    `Source: ${cfg.source}.`,
  ].filter(Boolean);
  return parts.join(" ");
}

// ─── Google Street View (shared) ─────────────────────────────────────────────

async function resolvePropertyImages(
  address: string,
  fileKey: string,
  apiKey: string,
  sb: ReturnType<typeof createClient>
): Promise<{
  url1: string | null;
  url2: string | null;
  url3: string | null;
}> {
  const empty = { url1: null, url2: null, url3: null };
  try {
    const encoded = encodeURIComponent(address);
    const metaRes = await fetch(
      `https://maps.googleapis.com/maps/api/streetview/metadata?location=${encoded}&key=${apiKey}`,
      { signal: AbortSignal.timeout(8000) }
    );
    if (!metaRes.ok) return empty;
    const meta = (await metaRes.json()) as {
      status: string;
      pano_id?: string;
    };
    if (meta.status !== "OK") return empty;
    const panoId = meta.pano_id;
    const requests: Array<{ suffix: string; params: string }> = [
      { suffix: "", params: `location=${encoded}&fov=80&pitch=5` },
      {
        suffix: "-2",
        params: panoId
          ? `pano=${encodeURIComponent(panoId)}&heading=90&fov=90&pitch=5`
          : `location=${encoded}&heading=90&fov=90&pitch=5`,
      },
      {
        suffix: "-3",
        params: panoId
          ? `pano=${encodeURIComponent(panoId)}&heading=270&fov=90&pitch=5`
          : `location=${encoded}&heading=270&fov=90&pitch=5`,
      },
    ];
    const urls: [string | null, string | null, string | null] = [
      null,
      null,
      null,
    ];
    for (let i = 0; i < requests.length; i++) {
      const { suffix, params } = requests[i];
      const imgRes = await fetch(
        `https://maps.googleapis.com/maps/api/streetview?size=800x450&${params}&key=${apiKey}&return_error_code=true`,
        { signal: AbortSignal.timeout(15000) }
      );
      if (!imgRes.ok) continue;
      const buf = await imgRes.arrayBuffer();
      if (buf.byteLength < 5000) continue;
      const fileName = `${fileKey}${suffix}.jpg`;
      const { error } = await sb.storage
        .from("homes-images")
        .upload(fileName, buf, { contentType: "image/jpeg", upsert: true });
      if (error) continue;
      const {
        data: { publicUrl },
      } = sb.storage.from("homes-images").getPublicUrl(fileName);
      urls[i] = publicUrl;
    }
    return { url1: urls[0], url2: urls[1], url3: urls[2] };
  } catch {
    return empty;
  }
}

// ─── Row builder ─────────────────────────────────────────────────────────────

type Row = {
  date: string;
  content: string;
  county: string;
  image_url?: string | null;
  image_url2?: string | null;
  image_url3?: string | null;
  listing_url?: string | null;
};

async function buildCityRow(
  date: string,
  cfg: CityConfig,
  existingContents: Set<string>,
  mapsApiKey: string,
  sb: ReturnType<typeof createClient>
): Promise<Row | null> {
  const raw = await fetchRecords(cfg);
  if (raw.length === 0) return null;

  const records = raw
    .map((r) => normalizeRecord(r, cfg))
    .filter(Boolean) as NormalizedRecord[];
  const shuffled = records.sort(() => Math.random() - 0.5);

  for (const rec of shuffled) {
    const content = buildContent(rec, cfg);
    if (existingContents.has(content)) continue;

    const images = await resolvePropertyImages(
      rec.address,
      rec.fileKey,
      mapsApiKey,
      sb
    );
    if (!images.url1) continue;

    existingContents.add(content);
    return {
      date,
      content,
      county: cfg.name,
      image_url: images.url1,
      image_url2: images.url2,
      image_url3: images.url3,
      listing_url: null,
    };
  }
  return null;
}

// ─── Handler ─────────────────────────────────────────────────────────────────

// ─── Auto-discover: find new cities from public datasets each run ────────────

interface DiscoverySource {
  state: string;
  source: string;
  listCities: () => Promise<string[]>;
  buildConfig: (cityName: string) => CityConfig;
}

function titleCase(s: string): string {
  return s.split(" ").map((w) => w.charAt(0).toUpperCase() + w.slice(1).toLowerCase()).join(" ");
}

const DISCOVERY_SOURCES: DiscoverySource[] = [
  // ── Connecticut (statewide CAMA dataset, ~170 towns) ──
  {
    state: "CT",
    source: "ct-cama",
    listCities: async () => {
      const url = `https://data.ct.gov/resource/rny9-6ak2.json?$select=property_city&$group=property_city&$where=living_area > '500' AND ayb > '1700' AND number_of_bedroom > '0'&$limit=500`;
      const res = await fetch(url, { signal: AbortSignal.timeout(12000) });
      if (!res.ok) return [];
      const data = (await res.json()) as Array<{ property_city: string }>;
      return data
        .map((r) => r.property_city)
        .filter((c): c is string => !!c && c.length > 1)
        .map(titleCase);
    },
    buildConfig: (cityName: string) =>
      ctCity(
        cityName,
        [
          { maxYear: 1800, note: `A Colonial-era home from ${cityName}, Connecticut — one of the original 13 colonies.` },
          { maxYear: 1920, note: `A Victorian-era home from ${cityName}'s industrial period in Connecticut.` },
        ],
        `A home in ${cityName}, Connecticut.`,
        10_000
      ),
  },

  // ── Cook County, Illinois (separate char + address tables, joined by PIN) ──
  {
    state: "IL",
    source: "cook-county-il",
    listCities: async () => {
      const url = `https://datacatalog.cookcountyil.gov/resource/3723-97qp.json?$select=prop_address_city_name&$group=prop_address_city_name&$limit=200`;
      const res = await fetch(url, { signal: AbortSignal.timeout(12000) });
      if (!res.ok) return [];
      const data = (await res.json()) as Array<{ prop_address_city_name: string }>;
      const seen = new Set<string>();
      const result: string[] = [];
      for (const r of data) {
        const name = titleCase((r.prop_address_city_name ?? "").trim());
        if (name.length > 2 && !seen.has(name.toLowerCase())) {
          seen.add(name.toLowerCase());
          result.push(name);
        }
      }
      return result;
    },
    buildConfig: (cityName: string): CityConfig => ({
      name: cityName,
      state: "IL",
      platform: "socrata",
      endpoint: "https://datacatalog.cookcountyil.gov/resource/x54s-btds.json",
      select: "pin,char_yrblt,char_bldg_sf,char_beds,char_fbath,char_hbath,char_type_resd",
      filter: `char_beds > '0' AND char_bldg_sf > '500' AND char_yrblt > '1700'`,
      maxOffset: 5_000,
      limit: 200,
      fields: {
        address: "pin",
        city: "pin",
        year_built: "char_yrblt",
        sqft: "char_bldg_sf",
        bedrooms: "char_beds",
        full_baths: "char_fbath",
        half_baths: "char_hbath",
        style: "char_type_resd",
      },
      addressFormat: "single",
      addressSuffix: `, ${cityName}, IL`,
      source: "Cook County Assessor (public record)",
      eras: [
        { maxYear: 1900, note: `A 19th-century home from ${cityName}'s early settlement days in Cook County, Illinois.` },
        { maxYear: 1940, note: `A pre-war home from ${cityName}, built during Cook County's suburban expansion.` },
      ],
      eraDefault: `A home in ${cityName}, Illinois — part of the greater Chicago metropolitan area.`,
      cookCountyCity: cityName,
    }),
  },

  // ── Norfolk, Virginia (city-level Socrata property data) ──
  {
    state: "VA",
    source: "norfolk-va",
    listCities: async () => ["Norfolk"],
    buildConfig: (cityName: string): CityConfig => ({
      name: cityName,
      state: "VA",
      platform: "socrata",
      endpoint: "https://data.norfolk.gov/resource/g7sg-tivf.json",
      select: "property_street_number,property_street_name,property_street_type,property_city,property_zip,improvement_year_built,residential_finished_living,property_use",
      filter: `residential_finished_living > '500' AND improvement_year_built > '1700' AND property_use = 'Single Family - Detached'`,
      maxOffset: 10_000,
      limit: 200,
      fields: {
        address: "property_street_number",
        city: "property_city",
        year_built: "improvement_year_built",
        sqft: "residential_finished_living",
        style: "property_use",
      },
      addressFormat: "multi",
      addressParts: ["property_street_number", "property_street_name", "property_street_type"],
      addressSuffix: `, Norfolk, VA`,
      source: "City of Norfolk Property Assessment (public record)",
      eras: [
        { maxYear: 1850, note: `An antebellum home from Norfolk — one of Virginia's oldest port cities, founded in 1682.` },
        { maxYear: 1920, note: `A Victorian-era home from Norfolk's naval expansion period.` },
      ],
      eraDefault: `A home in Norfolk, Virginia — home of the world's largest naval base.`,
    }),
  },

  // ── Los Angeles County, California (ArcGIS, 80+ cities) ──
  {
    state: "CA",
    source: "la-county-arcgis",
    listCities: async () => {
      const url = `https://services.arcgis.com/RmCCgQtiZLDCtblq/arcgis/rest/services/Parcel_Data_2021_Table/FeatureServer/0/query?where=Bedrooms>0+AND+SQFTmain>500&outFields=SitusCity&returnDistinctValues=true&resultRecordCount=200&f=json`;
      const res = await fetch(url, { signal: AbortSignal.timeout(15000) });
      if (!res.ok) return [];
      const data = (await res.json()) as { features: Array<{ attributes: { SitusCity: string } }> };
      const seen = new Set<string>();
      const result: string[] = [];
      for (const f of data.features ?? []) {
        const raw = (f.attributes.SitusCity ?? "").replace(/\s*CA\s*$/i, "").trim();
        if (!raw || raw.length < 3 || /^\d/.test(raw)) continue;
        const name = titleCase(raw);
        if (!seen.has(name.toLowerCase())) {
          seen.add(name.toLowerCase());
          result.push(name);
        }
      }
      return result;
    },
    buildConfig: (cityName: string): CityConfig => ({
      name: cityName,
      state: "CA",
      platform: "arcgis",
      endpoint: "https://services.arcgis.com/RmCCgQtiZLDCtblq/arcgis/rest/services/Parcel_Data_2021_Table/FeatureServer/0",
      filter: `Bedrooms>0 AND SQFTmain>500 AND YearBuilt>'1700' AND UseType='SFR' AND SitusCity LIKE '%${cityName.toUpperCase()}%'`,
      outFields: "PropertyLocation,SitusCity,YearBuilt,SQFTmain,Bedrooms,Bathrooms,UseType",
      maxOffset: 5_000,
      limit: 100,
      fields: {
        address: "PropertyLocation",
        city: "SitusCity",
        year_built: "YearBuilt",
        sqft: "SQFTmain",
        bedrooms: "Bedrooms",
        bathrooms: "Bathrooms",
        style: "UseType",
      },
      addressFormat: "single",
      source: "LA County Assessor (public record)",
      eras: [
        { maxYear: 1920, note: `An early 20th-century home from ${cityName}, California — from LA County's formative years.` },
        { maxYear: 1950, note: `A mid-century home from ${cityName}, built during Southern California's post-war boom.` },
      ],
      eraDefault: `A home in ${cityName}, California — part of Los Angeles County.`,
    }),
  },

  // ── Peoria County, Illinois (ArcGIS, single city with excellent data) ──
  {
    state: "IL",
    source: "peoria-county-arcgis",
    listCities: async () => ["Peoria"],
    buildConfig: (cityName: string): CityConfig => ({
      name: cityName,
      state: "IL",
      platform: "arcgis",
      endpoint: "https://gis.peoriacounty.gov/arcgis/rest/services/DP/ResidentialSales/MapServer/0",
      filter: `n_bedrooms>0 AND year_built>1700 AND total_living_area>500`,
      outFields: "prop_street,year_built,total_living_area,n_bedrooms,full_baths,half_baths,story_config_code",
      maxOffset: 5_000,
      limit: 100,
      fields: {
        address: "prop_street",
        year_built: "year_built",
        sqft: "total_living_area",
        bedrooms: "n_bedrooms",
        full_baths: "full_baths",
        half_baths: "half_baths",
        style: "story_config_code",
      },
      addressFormat: "single",
      addressSuffix: `, Peoria, IL`,
      source: "Peoria County Assessor (public record)",
      eras: [
        { maxYear: 1900, note: `A 19th-century home from Peoria — one of Illinois' oldest river cities.` },
        { maxYear: 1940, note: `A pre-war home from Peoria's industrial heyday along the Illinois River.` },
      ],
      eraDefault: `A home in Peoria, Illinois — the heart of central Illinois.`,
    }),
  },
];

async function autoDiscoverCity(
  sb: ReturnType<typeof createClient>,
  today: string,
  existingContents: Set<string>,
  mapsApiKey: string | null
): Promise<string | null> {
  // Skip if we already discovered a city today
  const { data: todayDiscovered } = await sb.from("discovered_cities")
    .select("name")
    .gte("discovered_at", today + "T00:00:00Z")
    .limit(1);
  if (todayDiscovered && todayDiscovered.length > 0) return null;

  const hardcodedNames = new Set(CITY_CONFIGS.map((c) => c.name.toLowerCase()));
  const { data: discoveredRows } = await sb.from("discovered_cities").select("name, state");
  const discoveredKeys = new Set(
    (discoveredRows ?? []).map((r: { name: string; state: string }) => `${r.name.toLowerCase()}|${r.state}`)
  );

  // Shuffle sources so we rotate which state gets a new city each run
  const sources = [...DISCOVERY_SOURCES];
  for (let i = sources.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1));
    [sources[i], sources[j]] = [sources[j], sources[i]];
  }

  for (const src of sources) {
    try {
      const allCities = await src.listCities();

      const candidates = allCities.filter(
        (c) =>
          !hardcodedNames.has(c.toLowerCase()) &&
          !discoveredKeys.has(`${c.toLowerCase()}|${src.state}`)
      );
      if (candidates.length === 0) continue;

      // Shuffle candidates
      for (let i = candidates.length - 1; i > 0; i--) {
        const j = Math.floor(Math.random() * (i + 1));
        [candidates[i], candidates[j]] = [candidates[j], candidates[i]];
      }

      for (const cityName of candidates.slice(0, 3)) {
        const cfg = src.buildConfig(cityName);

        try {
          let row: Row | null;

          if ("cookCountyCity" in cfg && cfg.cookCountyCity) {
            row = await buildCookCountyRow(today, cityName, existingContents, mapsApiKey, sb);
          } else {
            row = await buildCityRow(today, cfg, existingContents, mapsApiKey, sb);
          }

          if (row) {
            const { error: insertErr } = await sb.from("homes").insert([row]);
            if (insertErr) continue;

            await sb.from("discovered_cities").upsert(
              { name: cityName, state: src.state, source: src.source },
              { onConflict: "name,state" }
            );

            return cityName;
          }
        } catch {
          continue;
        }
      }
    } catch {
      continue;
    }
  }

  return null;
}

// Special builder for Cook County IL: join characteristics + addresses by PIN
async function buildCookCountyRow(
  date: string,
  cityName: string,
  existingContents: Set<string>,
  mapsApiKey: string | null,
  sb: ReturnType<typeof createClient>
): Promise<Row | null> {
  const cityUpper = cityName.toUpperCase();

  // 1. Get PINs for this city from the address table
  const addrUrl = `https://datacatalog.cookcountyil.gov/resource/3723-97qp.json?$where=UPPER(prop_address_city_name)='${encodeURIComponent(cityUpper)}'&$select=pin,prop_address_full,prop_address_city_name,prop_address_state,prop_address_zipcode_1&$limit=500&$order=pin`;
  const offset = Math.floor(Math.random() * 3) * 500;
  const addrRes = await fetch(`${addrUrl}&$offset=${offset}`, { signal: AbortSignal.timeout(12000) });
  if (!addrRes.ok) return null;
  const addresses = (await addrRes.json()) as Array<Record<string, string>>;
  if (addresses.length === 0) return null;

  // Shuffle addresses
  for (let i = addresses.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1));
    [addresses[i], addresses[j]] = [addresses[j], addresses[i]];
  }

  // 2. For each address, look up characteristics
  for (const addr of addresses.slice(0, 15)) {
    const pin = addr.pin;
    if (!pin || !addr.prop_address_full) continue;

    const charUrl = `https://datacatalog.cookcountyil.gov/resource/x54s-btds.json?$where=pin='${pin}' AND char_beds>'0' AND char_bldg_sf>'500' AND char_yrblt>'1700'&$limit=1`;
    const charRes = await fetch(charUrl, { signal: AbortSignal.timeout(8000) });
    if (!charRes.ok) continue;
    const chars = (await charRes.json()) as Array<Record<string, string>>;
    if (chars.length === 0) continue;

    const c = chars[0];
    const fullAddr = `${addr.prop_address_full}, ${cityName}, IL`;
    const yearBuilt = Math.round(parseFloat(c.char_yrblt ?? "0"));
    const sqft = Math.round(parseFloat(c.char_bldg_sf ?? "0")).toLocaleString();
    const beds = Math.round(parseFloat(c.char_beds ?? "0"));
    const fbath = Math.round(parseFloat(c.char_fbath ?? "0"));
    const hbath = Math.round(parseFloat(c.char_hbath ?? "0"));
    const style = c.char_type_resd ?? "Residential";

    if (yearBuilt < 1700 || beds < 1) continue;

    let eraNote = `A home in ${cityName}, Illinois — part of the greater Chicago metropolitan area.`;
    if (yearBuilt <= 1900) eraNote = `A 19th-century home from ${cityName}'s early settlement days in Cook County, Illinois.`;
    else if (yearBuilt <= 1940) eraNote = `A pre-war home from ${cityName}, built during Cook County's suburban expansion.`;

    let bathStr = `${fbath} full bath${fbath !== 1 ? "s" : ""}`;
    if (hbath > 0) bathStr += ` and ${hbath} half bath${hbath !== 1 ? "s" : ""}`;

    const content =
      `Historic residence at ${fullAddr}. Built ${yearBuilt} · ${sqft} sq ft · ` +
      `${beds} bed${beds !== 1 ? "s" : ""} · ${bathStr}. ` +
      `Style: ${style}. ${eraNote} ` +
      `Source: Cook County Assessor (public record).`;

    if (existingContents.has(content)) continue;

    // Try to get Street View
    let imageUrl: string | null = null;
    if (mapsApiKey) {
      const svUrl = `https://maps.googleapis.com/maps/api/streetview/metadata?location=${encodeURIComponent(fullAddr)}&key=${mapsApiKey}`;
      const svRes = await fetch(svUrl, { signal: AbortSignal.timeout(5000) });
      if (svRes.ok) {
        const svData = await svRes.json();
        if (svData.status === "OK") {
          imageUrl = `https://maps.googleapis.com/maps/api/streetview?size=800x600&location=${encodeURIComponent(fullAddr)}&key=${mapsApiKey}`;
        }
      }
    }

    if (!imageUrl) continue;

    return {
      date,
      content,
      county: cityName,
      image_url: imageUrl,
      image_url2: null,
      image_url3: null,
      listing_url: null,
    };
  }

  return null;
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS")
    return new Response(null, { status: 200, headers: corsHeaders });

  try {
    const sb = createClient(
      Deno.env.get("SUPABASE_URL")!,
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!
    );
    const mapsApiKey =
      Deno.env.get("GOOGLE_MAPS_API_KEY") ?? "";

    let action = "daily";
    let body: Record<string, unknown> = {};
    if (req.method === "POST") {
      try {
        body = await req.json();
        action = (body.action as string) ?? "daily";
      } catch {
        /* default */
      }
    } else if (req.method === "GET") {
      const params = new URL(req.url).searchParams;
      action = params.get("action") ?? "daily";
      const cityParam = params.get("city");
      if (cityParam) body.city = cityParam;
    }

    const ALL_CITY_NAMES = CITY_CONFIGS.map((c) => c.name);

    function findConfig(name: string): CityConfig | undefined {
      return CITY_CONFIGS.find(
        (c) => c.name.toLowerCase() === name.toLowerCase()
      );
    }

    const { data: allRows } = await sb
      .from("homes")
      .select("content, date, county");
    const existingContents = new Set<string>(
      (allRows ?? []).map((r) => r.content)
    );
    const today = getTodayEST();

    // ─── TEST ──────────────────────────────────────────────────────────────
    if (action === "test") {
      const cityParam = (body.city as string | undefined) ?? null;

      if (cityParam) {
        const cfg = findConfig(cityParam);
        if (!cfg) {
          return new Response(
            JSON.stringify({
              ok: false,
              error: `Unknown city: ${cityParam}. Available: ${ALL_CITY_NAMES.join(", ")}`,
            }),
            {
              status: 400,
              headers: { ...corsHeaders, "Content-Type": "application/json" },
            }
          );
        }
        const raw = await fetchRecords(cfg);
        const normalized = raw
          .map((r) => normalizeRecord(r, cfg))
          .filter(Boolean) as NormalizedRecord[];
        const sample = normalized[0]
          ? buildContent(normalized[0], cfg)
          : null;
        return new Response(
          JSON.stringify({
            ok: true,
            city: cfg.name,
            platform: cfg.platform,
            endpoint: cfg.endpoint,
            rawRecords: raw.length,
            normalizedRecords: normalized.length,
            sampleRawRecord: raw[0] ?? null,
            sampleContent: sample,
            sampleAddress: normalized[0]?.address ?? null,
          }),
          {
            headers: { ...corsHeaders, "Content-Type": "application/json" },
          }
        );
      }

      return new Response(
        JSON.stringify({
          ok: true,
          totalCities: CITY_CONFIGS.length,
          cities: CITY_CONFIGS.map((c) => ({
            name: c.name,
            state: c.state,
            platform: c.platform,
          })),
          mapsKeyConfigured: !!mapsApiKey,
        }),
        { headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    // ─── DISCOVER ───────────────────────────────────────────────────────────
    // Searches Socrata's catalog API to find correct dataset IDs for a given domain
    if (action === "discover") {
      const domain = (body.domain as string | undefined) ?? null;
      const query = (body.query as string | undefined) ?? "property";
      if (!domain) {
        return new Response(
          JSON.stringify({ ok: false, error: "Provide 'domain' (e.g. 'data.baltimorecity.gov')" }),
          { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      }
      try {
        const catalogUrl = `https://api.us.socrata.com/api/catalog/v1?domains=${encodeURIComponent(domain)}&search_context=${encodeURIComponent(domain)}&q=${encodeURIComponent(query)}&limit=10`;
        const catRes = await fetch(catalogUrl, { signal: AbortSignal.timeout(10000) });
        if (!catRes.ok) {
          return new Response(
            JSON.stringify({ ok: false, error: `Catalog API returned ${catRes.status}` }),
            { status: 502, headers: { ...corsHeaders, "Content-Type": "application/json" } }
          );
        }
        const catData = await catRes.json() as { results?: Array<{ resource: Record<string, unknown> }> };
        const datasets = (catData.results ?? []).map(r => {
          const res = r.resource;
          return {
            id: res.id,
            name: res.name,
            description: String(res.description ?? "").slice(0, 200),
            columns: (res.columns_field_name as string[] ?? []).slice(0, 20),
            rowCount: res.count,
          };
        });
        return new Response(
          JSON.stringify({ ok: true, domain, query, datasets }),
          { headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      } catch (e) {
        return new Response(
          JSON.stringify({ ok: false, error: e instanceof Error ? e.message : String(e) }),
          { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      }
    }

    // ─── PROBE ────────────────────────────────────────────────────────────
    // Fetches 1 record from an arbitrary Socrata endpoint to inspect fields
    if (action === "probe") {
      const endpoint = (body.endpoint as string | undefined) ?? null;
      if (!endpoint) {
        return new Response(
          JSON.stringify({ ok: false, error: "Provide 'endpoint' URL" }),
          { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      }
      try {
        const url = `${endpoint}?$limit=2`;
        const res = await fetch(url, { signal: AbortSignal.timeout(10000) });
        if (!res.ok) {
          return new Response(
            JSON.stringify({ ok: false, error: `Endpoint returned ${res.status}` }),
            { status: 502, headers: { ...corsHeaders, "Content-Type": "application/json" } }
          );
        }
        const data = await res.json();
        const records = Array.isArray(data) ? data : [];
        const fields = records.length > 0 ? Object.keys(records[0]) : [];
        return new Response(
          JSON.stringify({ ok: true, endpoint, recordCount: records.length, fields, sample: records[0] ?? null }),
          { headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      } catch (e) {
        return new Response(
          JSON.stringify({ ok: false, error: e instanceof Error ? e.message : String(e) }),
          { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      }
    }

    // ─── DAILY ─────────────────────────────────────────────────────────────
    if (action === "daily") {
      const cityParam = (body.city as string | undefined) ?? null;
      const citiesToProcess = cityParam
        ? [cityParam]
        : ALL_CITY_NAMES;

      const { data: todayRows } = await sb
        .from("homes")
        .select("county")
        .eq("date", today);
      const presentCities = new Set(
        (todayRows ?? []).map((r) => r.county)
      );

      const toInsert: Row[] = [];
      const errors: Record<string, string> = {};

      for (const cityName of citiesToProcess) {
        if (presentCities.has(cityName)) continue;
        const cfg = findConfig(cityName);
        if (!cfg) {
          errors[cityName] = "Unknown city";
          continue;
        }
        try {
          const row = await buildCityRow(
            today,
            cfg,
            existingContents,
            mapsApiKey,
            sb
          );
          if (row) toInsert.push(row);
          else errors[cityName] = "No valid record found (API returned data but no usable property with Street View)";
        } catch (e) {
          errors[cityName] =
            e instanceof Error ? e.message : String(e);
        }
      }

      if (toInsert.length > 0) {
        const { error } = await sb.from("homes").insert(toInsert);
        if (error) throw error;
      }

      // ── Auto-discover: try to add one new CT city each run ──
      let discovered: string | null = null;
      if (!cityParam) {
        try {
          discovered = await autoDiscoverCity(sb, today, existingContents, mapsApiKey);
        } catch (_e) {
          // Non-fatal: discovery is best-effort
        }
      }

      return new Response(
        JSON.stringify({
          ok: true,
          action: "daily",
          date: today,
          inserted: toInsert.length + (discovered ? 1 : 0),
          cities: [...toInsert.map((r) => r.county), ...(discovered ? [discovered] : [])],
          skipped: Object.keys(presentCities).length,
          discovered: discovered ?? undefined,
          errors: Object.keys(errors).length > 0 ? errors : undefined,
        }),
        { headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    // ─── SEED ──────────────────────────────────────────────────────────────
    if (action === "seed") {
      const cityParam = (body.city as string | undefined) ?? null;
      const citiesToSeed = cityParam ? [cityParam] : ALL_CITY_NAMES;
      const results: Record<
        string,
        { deleted: number; inserted: number }
      > = {};

      for (const cityName of citiesToSeed) {
        const cfg = findConfig(cityName);
        if (!cfg) continue;

        const { count: delCount } = await sb
          .from("homes")
          .delete({ count: "exact" })
          .eq("county", cityName)
          .is("image_url", null);

        const { data: remaining } = await sb
          .from("homes")
          .select("content");
        const freshContents = new Set<string>(
          (remaining ?? []).map((r) => r.content)
        );
        const { data: photoDates } = await sb
          .from("homes")
          .select("date")
          .eq("county", cityName)
          .not("image_url", "is", null);
        const photoDateSet = new Set(
          (photoDates ?? []).map((r) => r.date)
        );

        const toInsert: Row[] = [];
        for (let i = 25; i >= 0; i--) {
          const dateStr = addDays(today, -i);
          if (photoDateSet.has(dateStr)) continue;
          const row = await buildCityRow(
            dateStr,
            cfg,
            freshContents,
            mapsApiKey,
            sb
          );
          if (row) toInsert.push(row);
        }

        if (toInsert.length > 0) {
          const { error } = await sb.from("homes").insert(toInsert);
          if (error) throw error;
        }
        results[cityName] = {
          deleted: delCount ?? 0,
          inserted: toInsert.length,
        };
      }

      return new Response(
        JSON.stringify({ ok: true, action: "seed", results }),
        { headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    // ─── BACKFILL ──────────────────────────────────────────────────────────
    if (action === "backfill") {
      const startDate =
        (body.start_date as string | undefined) ?? today;
      const endDate =
        (body.end_date as string | undefined) ?? today;
      const cityParam =
        (body.city as string | undefined) ?? null;
      const citiesToFill = cityParam
        ? [cityParam]
        : ALL_CITY_NAMES;
      const dates: string[] = [];
      let cur = startDate;
      while (cur <= endDate && cur <= today) {
        dates.push(cur);
        cur = addDays(cur, 1);
      }
      const results: Record<
        string,
        { inserted: number; skipped: number }
      > = {};

      for (const cityName of citiesToFill) {
        const cfg = findConfig(cityName);
        if (!cfg) continue;
        const { data: existingRows } = await sb
          .from("homes")
          .select("date, content")
          .eq("county", cityName)
          .in("date", dates);
        const coveredDates = new Set(
          (existingRows ?? [])
            .filter((r) => r.content)
            .map((r) => r.date)
        );
        const { data: allRows2 } = await sb
          .from("homes")
          .select("content");
        const usedContents = new Set<string>(
          (allRows2 ?? []).map((r) => r.content)
        );
        const toInsert: Row[] = [];
        let skipped = 0;
        for (const dateStr of dates) {
          if (coveredDates.has(dateStr)) {
            skipped++;
            continue;
          }
          const row = await buildCityRow(
            dateStr,
            cfg,
            usedContents,
            mapsApiKey,
            sb
          );
          if (row) {
            toInsert.push(row);
            usedContents.add(row.content);
          } else skipped++;
        }
        if (toInsert.length > 0) {
          const { error } = await sb.from("homes").insert(toInsert);
          if (error) throw error;
        }
        results[cityName] = {
          inserted: toInsert.length,
          skipped,
        };
      }

      return new Response(
        JSON.stringify({
          ok: true,
          action: "backfill",
          start_date: startDate,
          end_date: endDate,
          results,
        }),
        { headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    return new Response(
      JSON.stringify({
        ok: false,
        error:
          "Unknown action. Valid: daily | seed | backfill | test",
      }),
      {
        status: 400,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      }
    );
  } catch (err) {
    return new Response(
      JSON.stringify({
        ok: false,
        error: err instanceof Error ? err.message : String(err),
      }),
      {
        status: 500,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      }
    );
  }
});











// redeploy 2026-12-01

// me-deploy-marker 12-01-26

// mt deployment marker 2026-12-09
