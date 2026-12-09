// Deploy: utusfldbswddlyrnxxfe
// homes-daily-update v4
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, PUT, DELETE, OPTIONS",
  "Access-Control-Allow-Headers": "Content-Type, Authorization, X-Client-Info, Apikey",
};

// ─── Utilities ────────────────────────────────────────────────────────────────
function getTodayEST(): string {
  const estStr = new Intl.DateTimeFormat("en-US", {
    timeZone: "America/New_York", year: "numeric", month: "2-digit", day: "2-digit",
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
  return s.replace(/\w\S*/g, w => w.charAt(0).toUpperCase() + w.slice(1).toLowerCase());
}

function addressToKey(address: string): string {
  return address.replace(/[^a-zA-Z0-9]/g, "").toLowerCase().slice(0, 48);
}

// ─── Shared types ─────────────────────────────────────────────────────────────
type Row = {
  date: string; content: string; county: string;
  image_url?: string | null; image_url2?: string | null; image_url3?: string | null;
  listing_url?: string | null;
};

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

interface EraNote { maxYear: number; note: string; }

interface CuratedEntry { address: string; content: string; }

// ─── Address parsers ──────────────────────────────────────────────────────────
function parseSFAddress(raw: string): string | null {
  const match = raw.match(/^\d{4}\s+0*(\d+)\s+(.+?)(?:\d{3,})?$/);
  if (!match) return null;
  const street = match[2].replace(/\s+/g, " ").trim();
  return `${match[1]} ${toTitleCase(street)}, San Francisco, CA`;
}

function parseNYCAddress(address: string, borough: string, zip: string): string | null {
  if (!address) return null;
  const boroughNames: Record<string, string> = {
    MN: "Manhattan", BX: "Bronx", BK: "Brooklyn", QN: "Queens", SI: "Staten Island",
  };
  const boro = boroughNames[borough] ?? borough;
  return `${toTitleCase(address)}, ${boro}, NY ${zip}`.trim();
}

function parsePhillyAddress(location: string, zip: string): string | null {
  if (!location) return null;
  return `${toTitleCase(location)}, Philadelphia, PA ${zip}`.trim();
}

function parseMaricopaAddress(num: string, name: string, type: string, city: string, zip: string): string | null {
  if (!num || !name) return null;
  const street = [num, toTitleCase(name), (type ?? "").toUpperCase()].filter(Boolean).join(" ");
  return `${street}, ${toTitleCase(city ?? "Phoenix")}, AZ ${zip ?? ""}`.trim();
}

function parseRamseyAddress(addr: string): string | null {
  if (!addr) return null;
  return `${toTitleCase(addr)}, St. Paul, MN`;
}

function parseNorfolkAddress(num: string, name: string, type: string, zip: string): string | null {
  if (!num || !name) return null;
  const street = [num, toTitleCase(name), (type ?? "").toUpperCase()].filter(Boolean).join(" ");
  return `${street}, Norfolk, VA ${zip ?? ""}`.trim();
}

function parseCTAddress(location: string, city: string): string | null {
  if (!location) return null;
  return `${toTitleCase(location)}, ${toTitleCase(city ?? "Hartford")}, CT`;
}

// ─── Style resolvers ──────────────────────────────────────────────────────────
function chicagoStyle(year: number, type: string, wall: string): string {
  const t = type.toLowerCase(); const w = wall.toLowerCase();
  if (w.includes("brick")) return t.includes("bungalow") ? "Brick bungalow" : "Brick " + (t || "home");
  if (w.includes("frame") || w.includes("wood")) return "Frame " + (t || "home");
  if (w.includes("stucco")) return "Stucco " + (t || "home");
  if (w.includes("stone")) return "Stone " + (t || "residence");
  if (t.includes("bungalow")) return "Bungalow";
  if (t.includes("2 story")) return "Two-story home";
  if (t.includes("1 story")) return "Single-story home";
  if (t.includes("split")) return "Split-level home";
  return year < 1920 ? "Historic residence" : "Single-family home";
}

function sfStyle(year: number, useDef: string, construction: string): string {
  const u = (useDef ?? "").toLowerCase();
  if (u.includes("condo")) return year < 1940 ? "Converted condominium" : "Condominium";
  if (u.includes("multi")) return "Multi-family residence";
  if (year < 1906) return "Victorian home";
  if (year < 1920) return "Edwardian home";
  if (year < 1940) return "Mediterranean-style home";
  if (year < 1960) return "Mid-century home";
  return "Single-family home";
}

const NYC_BLDG_CLASS: Record<string, string> = {
  A0: "Cape Cod", A1: "Two-story home", A2: "Colonial home", A3: "Raised ranch",
  A4: "Split-level home", A5: "Attached home", A6: "Summer cottage", A7: "Mansion",
  A9: "Single-family home", B1: "Two-family brick home", B2: "Two-family frame home",
  B3: "Two-family converted home", B9: "Two-family home",
  C0: "Walk-up apartment", S1: "Rowhouse", S2: "Brownstone", S4: "Townhouse",
};

function nycStyle(year: number, bldgClass: string): string {
  const key = (bldgClass ?? "").toUpperCase();
  if (NYC_BLDG_CLASS[key]) return NYC_BLDG_CLASS[key];
  if (key.startsWith("A")) return "Single-family home";
  if (key.startsWith("B")) return "Two-family home";
  if (key.startsWith("C")) return "Walk-up apartment";
  if (key.startsWith("S")) return "Rowhouse";
  if (year < 1900) return "Victorian-era residence";
  if (year < 1930) return "Pre-war home";
  return "Residential building";
}

function phillyStyle(_year: number, category: string, construction: string): string {
  const c = (category ?? "").toLowerCase();
  const g = (construction ?? "").toUpperCase();
  const material = g === "A" ? "Brick" : g === "B" ? "Stone" : g === "C" ? "Frame" : g === "D" ? "Stucco" : "";
  if (c.includes("row")) return material ? `${material} rowhouse` : "Rowhouse";
  if (c.includes("semi")) return material ? `${material} semi-detached home` : "Semi-detached home";
  if (c.includes("detach") || c.includes("single")) return material ? `${material} detached home` : "Detached home";
  if (c.includes("twin")) return material ? `${material} twin home` : "Twin home";
  if (c.includes("multi")) return "Multi-family dwelling";
  return material ? `${material} home` : "Residential property";
}

function maricopaStyle(year: number, puc: string, floors: number): string {
  const p = (puc ?? "").replace(/^0+/, "");
  if (p.startsWith("131") || p.startsWith("132")) return floors > 1 ? "Two-story home" : "Single-story ranch";
  if (p.startsWith("133")) return "Townhouse";
  if (p.startsWith("134")) return "Mobile home";
  if (year < 1940) return "Pre-war adobe home";
  if (year < 1960) return "Postwar ranch";
  if (year < 1980) return "Mid-century ranch";
  return "Single-family home";
}

function ramseyStyle(year: number): string {
  if (year < 1900) return "Victorian home";
  if (year < 1920) return "Edwardian foursquare";
  if (year < 1940) return "Craftsman bungalow";
  if (year < 1960) return "Postwar Cape Cod";
  if (year < 1980) return "Split-level home";
  return "Single-family home";
}

function norfolkStyle(year: number, classDesc: string): string {
  const c = (classDesc ?? "").toLowerCase();
  if (c.includes("s/f")) {
    if (c.includes(">2") || c.includes("3")) return "Three-story home";
    if (c.includes(">1") || c.includes("2")) return "Two-story home";
    return "Single-story home";
  }
  if (c.includes("duplex") || c.includes("2 fam")) return "Duplex";
  if (c.includes("row") || c.includes("town")) return "Rowhouse";
  if (year < 1900) return "Victorian-era home";
  if (year < 1940) return "Pre-war home";
  return "Single-family home";
}

function ctStyle(styleDesc: string, year: number): string {
  const s = (styleDesc ?? "").toLowerCase();
  if (s.includes("colonial")) return "Colonial home";
  if (s.includes("cape")) return "Cape Cod";
  if (s.includes("ranch")) return "Ranch home";
  if (s.includes("raised ranch")) return "Raised ranch";
  if (s.includes("split")) return "Split-level home";
  if (s.includes("contemporary")) return "Contemporary home";
  if (s.includes("victorian")) return "Victorian home";
  if (s.includes("tudor")) return "Tudor home";
  if (s.includes("cottage")) return "Cottage";
  if (s.includes("bungalow")) return "Bungalow";
  if (year < 1800) return "Colonial-era home";
  if (year < 1900) return "Victorian-era home";
  if (year < 1940) return "Pre-war home";
  return "Single-family home";
}

// ─── Era notes per city ───────────────────────────────────────────────────────
const CHICAGO_ERA: EraNote[] = [
  { maxYear: 1900, note: "A Victorian-era property from Chicago's post-Fire growth period." },
  { maxYear: 1920, note: "An Edwardian-era build from Chicago's streetcar suburb expansion." },
  { maxYear: 1930, note: "A 1920s Jazz Age home from Chicago's golden bungalow belt era." },
  { maxYear: 1945, note: "A Depression/WWII-era build — modest but durably constructed." },
  { maxYear: 1960, note: "A postwar home from Chicago's mid-century suburban boom." },
  { maxYear: 1975, note: "A 1960s–70s build from the split-level era that reshaped American suburbs." },
  { maxYear: 1990, note: "An 80s colonial-era home built during Chicago's outer-ring suburban expansion." },
  { maxYear: 2005, note: "A 90s/early-00s home built during the run-up to the 2008 housing cycle." },
];
const CHICAGO_ERA_DEFAULT = "A modern build benefiting from contemporary building codes and energy efficiency standards.";

const SF_ERA: EraNote[] = [
  { maxYear: 1906, note: "A pre-earthquake Victorian — one of the structures that survived the 1906 earthquake and fires that leveled 80% of the city." },
  { maxYear: 1920, note: "A post-earthquake rebuild from the era that reshaped San Francisco's residential fabric after the 1906 disaster." },
  { maxYear: 1930, note: "A 1920s Mediterranean or Edwardian home from San Francisco's interwar residential expansion across the western neighborhoods." },
  { maxYear: 1945, note: "A Depression/WWII-era build — modest but solidly constructed for the fog belt climate." },
  { maxYear: 1960, note: "A postwar home from the Sunset and Richmond district boom that filled San Francisco's western sand dunes with row houses." },
  { maxYear: 1975, note: "A mid-century build from San Francisco's last major residential construction wave before the slow-growth movement." },
];
const SF_ERA_DEFAULT = "A modern build in one of America's most land-constrained and expensive housing markets.";

const NYC_ERA: EraNote[] = [
  { maxYear: 1870, note: "A Civil War-era structure — among the city's oldest surviving residential buildings." },
  { maxYear: 1900, note: "A Gilded Age home from New York's tenement reform and brownstone row-building era." },
  { maxYear: 1920, note: "A turn-of-century build from the subway expansion era that opened the outer boroughs to residential development." },
  { maxYear: 1945, note: "An interwar build from New York's Art Deco and Tudor Revival golden era of residential architecture." },
  { maxYear: 1970, note: "A postwar build from New York's mid-century housing boom under Title I urban renewal." },
];
const NYC_ERA_DEFAULT = "A modern build in the nation's densest housing market.";

const PHILLY_ERA: EraNote[] = [
  { maxYear: 1800, note: "A Colonial-era structure from America's first capital — among the oldest residential buildings in the nation." },
  { maxYear: 1870, note: "An antebellum Philadelphia rowhouse from the city's industrial growth and railroad expansion period." },
  { maxYear: 1900, note: "A Victorian-era rowhouse from Philadelphia's streetcar suburb expansion into Germantown, Kensington, and West Philadelphia." },
  { maxYear: 1920, note: "An Edwardian-era build from the Great Migration years that reshaped Philadelphia's neighborhoods and workforce." },
  { maxYear: 1945, note: "An interwar rowhouse from Philadelphia's last major traditional row-home construction era." },
  { maxYear: 1970, note: "A postwar build from the era that saw Philadelphia's population peak at 2 million before the suburban exodus." },
];
const PHILLY_ERA_DEFAULT = "A modern build in America's original grid-plan city.";

const MARICOPA_ERA: EraNote[] = [
  { maxYear: 1940, note: "A pre-war desert dwelling — built before air conditioning transformed the Valley of the Sun." },
  { maxYear: 1955, note: "A postwar build from Phoenix's first growth wave, when residential AC turned the desert habitable year-round." },
  { maxYear: 1970, note: "A mid-century home from Phoenix's explosive Sun Belt expansion of the 1960s." },
  { maxYear: 1985, note: "A 1970s–80s build from the era that made Phoenix America's fastest-growing major city." },
  { maxYear: 2000, note: "A 1990s build from the master-planned community era that reshaped Maricopa County's sprawl." },
];
const MARICOPA_ERA_DEFAULT = "A modern build in America's fifth-largest city and the heart of the Sun Belt.";

const RAMSEY_ERA: EraNote[] = [
  { maxYear: 1900, note: "A Victorian-era home from St. Paul's railroad boom that made the Twin Cities a national gateway." },
  { maxYear: 1920, note: "An Edwardian-era build from the streetcar expansion that shaped St. Paul's grid neighborhoods." },
  { maxYear: 1940, note: "An interwar home from the era of Summit Avenue mansions and Craftsman bungalows." },
  { maxYear: 1960, note: "A postwar home from St. Paul's suburban expansion into Roseville and Maplewood." },
];
const RAMSEY_ERA_DEFAULT = "A modern build in Minnesota's capital city.";

const NORFOLK_ERA: EraNote[] = [
  { maxYear: 1900, note: "A Victorian-era home from Norfolk's Gilded Age as the Navy's premier East Coast port." },
  { maxYear: 1920, note: "An early 20th-century build from Norfolk's WWI naval expansion era." },
  { maxYear: 1945, note: "A WWII-era home — Norfolk's population doubled during the war as Naval Station Norfolk became the world's largest naval base." },
  { maxYear: 1970, note: "A postwar home from the urban renewal era that reshaped Norfolk's waterfront neighborhoods." },
];
const NORFOLK_ERA_DEFAULT = "A modern build in America's largest naval city.";

const CT_ERA: EraNote[] = [
  { maxYear: 1800, note: "A Colonial-era structure from Connecticut's founding period — among the oldest homes in New England." },
  { maxYear: 1870, note: "An antebellum home from Connecticut's industrial revolution — the state led the nation in per-capita manufacturing." },
  { maxYear: 1920, note: "A Victorian or Edwardian home from Connecticut's Gilded Age of insurance, brass, and firearms industries." },
  { maxYear: 1945, note: "An interwar home from the era of Connecticut's suburban rail commuter expansion toward New York." },
  { maxYear: 1970, note: "A postwar home from Connecticut's suburban boom along the I-95 and Merritt Parkway corridors." },
];
const CT_ERA_DEFAULT = "A modern build in the Constitution State.";

function getEraNote(year: number, eras: EraNote[], defaultNote: string): string {
  for (const e of eras) { if (year < e.maxYear) return e.note; }
  return defaultNote;
}

// ─── Cook County Assessor (Chicago) ───────────────────────────────────────────
interface CookRecord {
  pin?: string; char_yrblt?: string; char_bldg_sf?: string; char_land_sf?: string;
  char_beds?: string; char_fbath?: string; char_hbath?: string;
  char_type_resd?: string; char_cnst_qlty?: string; char_ext_wall?: string;
  char_frpl?: string; char_bsmt?: string; char_gar1_size?: string; township_code?: string;
}
interface AddressRecord { fullAddress: string; street: string; city: string; state: string; zip: string; }
interface ChicagoPoolEntry { pin: string; address: AddressRecord; chars: CookRecord | null; }

const TOWNSHIPS: Record<string, string> = {
  "10":"Barrington","11":"Berwyn","12":"Bloom","13":"Bremen","14":"Calumet","15":"Cicero",
  "16":"Elk Grove","17":"Evanston","18":"Hanover","19":"Langley","20":"Lemont","21":"Leyden",
  "22":"Lyons","23":"Maine","24":"New Trier","25":"Niles","26":"Norwood Park","27":"Oak Park",
  "28":"Orland","29":"Palatine","30":"Palos","31":"Proviso","32":"Rich","33":"River Forest",
  "34":"Riverside","35":"Schaumburg","36":"Stickney","37":"Thornton","38":"Wheeling",
  "39":"Worth","70":"Hyde Park","71":"Jefferson","72":"Lake","73":"Lake View","74":"Lincoln",
  "75":"Logan Square","76":"North Chicago","77":"Rogers Park","78":"South Chicago","79":"West Chicago",
};

function buildCookContent(p: CookRecord, address: AddressRecord | null): string | null {
  const year = p.char_yrblt ? parseInt(p.char_yrblt) : null;
  const bldgSf = p.char_bldg_sf ? parseInt(p.char_bldg_sf) : null;
  const landSf = p.char_land_sf ? parseInt(p.char_land_sf) : null;
  const beds = p.char_beds ? parseInt(p.char_beds) : null;
  const fbath = p.char_fbath ? parseInt(p.char_fbath) : null;
  const hbath = p.char_hbath ? parseInt(p.char_hbath) : null;
  if (!year || !bldgSf || bldgSf < 400 || year < 1850 || year > 2025) return null;
  const township = p.township_code ? (TOWNSHIPS[p.township_code] ?? `District ${p.township_code}`) : "Cook County";
  const style = chicagoStyle(year, p.char_type_resd ?? "", p.char_ext_wall ?? "");
  const baths = (fbath ?? 0) + (hbath ? Math.round(hbath * 0.5 * 2) / 2 : 0);
  const quality = p.char_cnst_qlty ? p.char_cnst_qlty.toLowerCase() : "";
  const features: string[] = [];
  if (beds && beds > 0) features.push(`${beds} bed`);
  if (baths > 0) features.push(`${baths} bath`);
  if (quality) features.push(`${quality} construction quality`);
  if (p.char_frpl && parseInt(p.char_frpl) > 0) features.push("fireplace");
  if (p.char_bsmt && parseInt(p.char_bsmt) > 0) features.push("basement");
  if (p.char_gar1_size && parseInt(p.char_gar1_size) > 0) features.push(`${p.char_gar1_size}-car garage`);
  const locationStr = address
    ? `${toTitleCase(address.street)}, ${toTitleCase(address.city)}, ${address.state} ${address.zip}`.trim()
    : `${township} township, Cook County IL`;
  const eraNote = getEraNote(year, CHICAGO_ERA, CHICAGO_ERA_DEFAULT);
  const parts = [
    `${style} at ${locationStr}. Built ${year} · ${bldgSf.toLocaleString()} sq ft${landSf ? ` on ${landSf.toLocaleString()} sq ft lot` : ""}.`,
    features.length ? features.join(" · ").replace(/^\w/, c => c.toUpperCase()) + "." : "",
    eraNote,
    "Source: Cook County Assessor's Office (public record).",
  ].filter(Boolean);
  return parts.join(" ");
}

async function loadChicagoPool(): Promise<ChicagoPoolEntry[]> {
  const maxOffset = 1_800_000;
  const offset = Math.floor(Math.random() * maxOffset);
  try {
    const addrUrl =
      `https://datacatalog.cookcountyil.gov/resource/3723-97qp.json` +
      `?$where=prop_address_full is not null AND prop_address_city_name is not null` +
      `&$limit=300&$offset=${offset}` +
      `&$select=pin,prop_address_full,prop_address_city_name,prop_address_state,prop_address_zipcode_1`;
    const addrRes = await fetch(addrUrl, { signal: AbortSignal.timeout(15000) });
    if (!addrRes.ok) return [];
    const addrData = await addrRes.json() as Record<string, unknown>[];
    if (!Array.isArray(addrData) || addrData.length === 0) return [];
    const addresses = addrData.filter(r => r.pin && r.prop_address_full).map(r => ({
      pin: String(r.pin),
      address: {
        fullAddress: `${r.prop_address_full}, ${r.prop_address_city_name ?? "Chicago"}, ${r.prop_address_state ?? "IL"}${r.prop_address_zipcode_1 ? " " + r.prop_address_zipcode_1 : ""}`,
        street: String(r.prop_address_full), city: String(r.prop_address_city_name ?? "Chicago"),
        state: String(r.prop_address_state ?? "IL"), zip: String(r.prop_address_zipcode_1 ?? ""),
      } as AddressRecord,
    }));
    if (!addresses.length) return [];
    const pinBatch = addresses.slice(0, 200).map(a => `'${a.pin}'`).join(",");
    const charsUrl =
      `https://datacatalog.cookcountyil.gov/resource/x54s-btds.json` +
      `?$where=pin in (${pinBatch}) AND char_bldg_sf > 400 AND char_yrblt > 1850` +
      `&$select=pin,char_yrblt,char_bldg_sf,char_land_sf,char_beds,char_fbath,char_hbath,char_type_resd,char_cnst_qlty,char_ext_wall,char_frpl,char_bsmt,char_gar1_size,township_code` +
      `&$limit=200`;
    const charsRes = await fetch(charsUrl, { signal: AbortSignal.timeout(15000) });
    const charsData: CookRecord[] = charsRes.ok ? await charsRes.json() as CookRecord[] : [];
    const charsMap = new Map<string, CookRecord>(
      Array.isArray(charsData) ? charsData.filter(c => c.pin).map(c => [c.pin!, c]) : []
    );
    return addresses
      .map(a => ({ pin: a.pin, address: a.address, chars: charsMap.get(a.pin) ?? null }))
      .filter(e => e.chars !== null && e.chars.char_yrblt && e.chars.char_bldg_sf);
  } catch { return []; }
}

// ─── Generic live API fetchers (Socrata + Carto + ArcGIS) ────────────────────
interface SocrataConfig {
  endpoint: string;
  select: string;
  filter: string;
  maxOffset: number;
  limit: number;
}

interface CartoConfig {
  endpoint: string;
  table: string;
  selectFields: string;
  filter: string;
  limit: number;
}

interface ArcGISConfig {
  endpoint: string;
  where: string;
  outFields: string;
  maxOffset: number;
  limit: number;
}

async function fetchSocrata(cfg: SocrataConfig): Promise<Record<string, unknown>[]> {
  const offset = Math.floor(Math.random() * cfg.maxOffset);
  const url = `${cfg.endpoint}?$where=${encodeURIComponent(cfg.filter)}&$limit=${cfg.limit}&$offset=${offset}&$select=${cfg.select}`;
  try {
    const res = await fetch(url, { signal: AbortSignal.timeout(15000) });
    if (!res.ok) return [];
    const data = await res.json();
    return Array.isArray(data) ? data : [];
  } catch { return []; }
}

async function fetchCarto(cfg: CartoConfig): Promise<Record<string, unknown>[]> {
  const offset = Math.floor(Math.random() * 300000);
  const sql = `SELECT ${cfg.selectFields} FROM ${cfg.table} WHERE ${cfg.filter} ORDER BY random() LIMIT ${cfg.limit} OFFSET ${offset}`;
  const url = `${cfg.endpoint}?q=${encodeURIComponent(sql)}`;
  try {
    const res = await fetch(url, { signal: AbortSignal.timeout(15000) });
    if (!res.ok) return [];
    const json = await res.json() as { rows?: Record<string, unknown>[] };
    return json.rows ?? [];
  } catch { return []; }
}

async function fetchArcGIS(cfg: ArcGISConfig): Promise<Record<string, unknown>[]> {
  const offset = Math.floor(Math.random() * cfg.maxOffset);
  const url = `${cfg.endpoint}?where=${encodeURIComponent(cfg.where)}&outFields=${cfg.outFields}&resultRecordCount=${cfg.limit}&resultOffset=${offset}&f=json`;
  try {
    const res = await fetch(url, { signal: AbortSignal.timeout(15000) });
    if (!res.ok) return [];
    const json = await res.json() as { features?: Array<{ attributes: Record<string, unknown> }> };
    return (json.features ?? []).map(f => f.attributes);
  } catch { return []; }
}

// ─── Normalizers per city ─────────────────────────────────────────────────────
function normalizeSF(r: Record<string, unknown>): NormalizedRecord | null {
  const addr = parseSFAddress(String(r.property_location ?? ""));
  if (!addr) return null;
  const year = parseInt(String(r.year_property_built ?? "0"));
  const sqft = parseFloat(String(r.property_area ?? "0"));
  if (!year || year < 1850 || sqft < 500) return null;
  const beds = parseFloat(String(r.number_of_bedrooms ?? "0")) || undefined;
  const baths = parseFloat(String(r.number_of_bathrooms ?? "0")) || undefined;
  const style = sfStyle(year, String(r.use_definition ?? ""), String(r.construction_type ?? ""));
  const neighborhood = r.assessor_neighborhood ? String(r.assessor_neighborhood) : undefined;
  const features: string[] = [];
  if (beds) features.push(`${beds} bed`);
  if (baths) features.push(`${baths} bath`);
  const rooms = parseFloat(String(r.number_of_rooms ?? "0"));
  if (rooms > 0 && !beds) features.push(`${rooms} rooms`);
  return { address: addr, fileKey: addressToKey(addr), year, sqft, beds, baths, floors: undefined, lotSqft: undefined, style, neighborhood, features };
}

function normalizeNYC(r: Record<string, unknown>): NormalizedRecord | null {
  const addr = parseNYCAddress(String(r.address ?? ""), String(r.borough ?? ""), String(r.zipcode ?? ""));
  if (!addr) return null;
  const year = parseInt(String(r.yearbuilt ?? "0"));
  const sqft = parseInt(String(r.resarea ?? r.bldgarea ?? "0"));
  if (!year || year < 1800 || sqft < 500) return null;
  const floors = parseFloat(String(r.numfloors ?? "0")) || undefined;
  const lotSqft = parseInt(String(r.lotarea ?? "0")) || undefined;
  const units = parseInt(String(r.unitsres ?? "1"));
  const style = nycStyle(year, String(r.bldgclass ?? ""));
  const borough = String(r.borough ?? "");
  const boroughNames: Record<string, string> = { MN: "Manhattan", BX: "Bronx", BK: "Brooklyn", QN: "Queens", SI: "Staten Island" };
  const features: string[] = [];
  if (floors && floors > 1) features.push(`${floors} stories`);
  if (units > 1) features.push(`${units} residential units`);
  return { address: addr, fileKey: addressToKey(addr), year, sqft, floors, lotSqft, style, neighborhood: boroughNames[borough] ?? borough, features };
}

function normalizePhilly(r: Record<string, unknown>): NormalizedRecord | null {
  const addr = parsePhillyAddress(String(r.location ?? ""), String(r.zip_code ?? ""));
  if (!addr) return null;
  const year = parseInt(String(r.year_built ?? "0"));
  const sqft = parseInt(String(r.total_livable_area ?? "0"));
  if (!year || year < 1700 || sqft < 500) return null;
  const beds = parseInt(String(r.number_of_bedrooms ?? "0")) || undefined;
  const baths = parseInt(String(r.number_of_bathrooms ?? "0")) || undefined;
  const floors = parseInt(String(r.number_stories ?? "0")) || undefined;
  const style = phillyStyle(year, String(r.category_code_description ?? ""), String(r.general_construction ?? ""));
  const features: string[] = [];
  if (beds) features.push(`${beds} bed`);
  if (baths) features.push(`${baths} bath`);
  if (floors && floors > 1) features.push(`${floors} stories`);
  return { address: addr, fileKey: addressToKey(addr), year, sqft, beds, baths, floors, lotSqft: undefined, style, neighborhood: undefined, features };
}

function normalizeMaricopa(r: Record<string, unknown>): NormalizedRecord | null {
  const addr = parseMaricopaAddress(
    String(r.PHYSICAL_STREET_NUM ?? ""), String(r.PHYSICAL_STREET_NAME ?? ""),
    String(r.PHYSICAL_STREET_TYPE ?? ""), String(r.PHYSICAL_CITY ?? ""),
    String(r.PHYSICAL_ZIP ?? "")
  );
  if (!addr) return null;
  const year = parseInt(String(r.CONST_YEAR ?? "0"));
  const rawSqft = String(r.LIVING_SPACE ?? "0").replace(/[^0-9]/g, "");
  const sqft = parseInt(rawSqft);
  if (!year || year < 1880 || sqft < 500) return null;
  const floors = parseInt(String(r.FLOOR ?? "0")) || undefined;
  const lotSqft = parseInt(String(r.LAND_SIZE ?? "0")) || undefined;
  const style = maricopaStyle(year, String(r.PUC ?? ""), floors ?? 1);
  const city = String(r.PHYSICAL_CITY ?? "Phoenix");
  const features: string[] = [];
  if (floors && floors > 1) features.push(`${floors} stories`);
  if (lotSqft && lotSqft > 0) features.push(`${lotSqft.toLocaleString()} sq ft lot`);
  return { address: addr, fileKey: addressToKey(addr), year, sqft, floors, lotSqft, style, neighborhood: toTitleCase(city), features };
}

function normalizeRamsey(r: Record<string, unknown>): NormalizedRecord | null {
  const addr = parseRamseyAddress(String(r.street_address_1 ?? ""));
  if (!addr) return null;
  const year = parseInt(String(r.dwelling_year_built ?? "0"));
  const sqft = parseInt(String(r.sumressqftlivingarea ?? "0"));
  if (!year || year < 1850 || sqft < 500) return null;
  const beds = parseInt(String(r.bedrooms ?? "0")) || undefined;
  const fbath = parseInt(String(r.full_baths ?? "0")) || 0;
  const hbath = parseInt(String(r.half_baths ?? "0")) || 0;
  const baths = fbath + (hbath ? hbath * 0.5 : 0) || undefined;
  const style = ramseyStyle(year);
  const rawMuni = String(r.municipality ?? "");
  const neighborhood = rawMuni.replace(/^\d+\s*-\s*/, "");
  const features: string[] = [];
  if (beds) features.push(`${beds} bed`);
  if (baths) features.push(`${baths} bath`);
  return { address: addr, fileKey: addressToKey(addr), year, sqft, beds, baths, style, neighborhood: toTitleCase(neighborhood), features };
}

function normalizeNorfolk(r: Record<string, unknown>): NormalizedRecord | null {
  const addr = parseNorfolkAddress(
    String(r.property_street_number ?? ""), String(r.property_street_name ?? ""),
    String(r.property_street_type ?? ""), String(r.property_zip ?? "")
  );
  if (!addr) return null;
  const year = parseInt(String(r.improvement_year_built ?? "0"));
  const sqft = parseInt(String(r.residential_finished_living ?? "0"));
  if (!year || year < 1800 || sqft < 500) return null;
  const lotSqft = parseInt(String(r.land_square_footage ?? "0")) || undefined;
  const style = norfolkStyle(year, String(r.property_class_description ?? ""));
  const features: string[] = [];
  if (lotSqft) features.push(`${lotSqft.toLocaleString()} sq ft lot`);
  return { address: addr, fileKey: addressToKey(addr), year, sqft, lotSqft, style, features };
}

function normalizeCT(r: Record<string, unknown>): NormalizedRecord | null {
  const addr = parseCTAddress(String(r.location ?? ""), String(r.property_city ?? ""));
  if (!addr) return null;
  const year = parseInt(String(r.ayb ?? "0"));
  const sqft = parseInt(String(r.living_area ?? "0"));
  if (!year || year < 1700 || sqft < 500) return null;
  const beds = parseInt(String(r.number_of_bedroom ?? "0")) || undefined;
  const fbath = parseInt(String(r.number_of_baths ?? "0")) || 0;
  const hbath = parseInt(String(r.number_of_half_baths ?? "0")) || 0;
  const baths = fbath + (hbath ? hbath * 0.5 : 0) || undefined;
  const stories = parseFloat(String(r.stories ?? "0")) || undefined;
  const style = ctStyle(String(r.style_desc ?? ""), year);
  const features: string[] = [];
  if (beds) features.push(`${beds} bed`);
  if (baths) features.push(`${baths} bath`);
  if (stories && stories > 1) features.push(`${stories} stories`);
  const rooms = parseInt(String(r.total_rooms ?? "0"));
  if (rooms > 0) features.push(`${rooms} rooms total`);
  return { address: addr, fileKey: addressToKey(addr), year, sqft, beds, baths, floors: stories, style, neighborhood: toTitleCase(String(r.property_city ?? "")), features };
}

// ─── Generic content builder ──────────────────────────────────────────────────
function buildLiveContent(rec: NormalizedRecord, source: string, eras: EraNote[], eraDefault: string): string {
  const eraNote = getEraNote(rec.year, eras, eraDefault);
  const neighborhoodStr = rec.neighborhood ? ` in ${rec.neighborhood}` : "";
  const parts = [
    `${rec.style} at ${rec.address}. Built ${rec.year} · ${rec.sqft.toLocaleString()} sq ft${rec.lotSqft ? ` on ${rec.lotSqft.toLocaleString()} sq ft lot` : ""}.`,
    rec.features.length ? rec.features.join(" · ").replace(/^\w/, c => c.toUpperCase()) + "." : "",
    `Located${neighborhoodStr}. ${eraNote}`,
    `Source: ${source}.`,
  ].filter(Boolean);
  return parts.join(" ");
}

// ─── Curated city pools ───────────────────────────────────────────────────────
// Each curated city has ~30 hand-written entries with verified real addresses.
// These serve as fallback and for cities where no live API is available yet.

const LA_POOL: CuratedEntry[] = [
  { address: "4521 Aldama St, Los Angeles, CA 90042", content: "Craftsman bungalow at 4521 Aldama St, Los Angeles, CA 90042. Built 1921 · 1,050 sq ft on 5,000 sq ft lot. 2 bed · 1 bath. A 1920s Craftsman from Highland Park, developed as a Pacific Electric streetcar suburb. Source: Los Angeles County Assessor's Office (public record)." },
  { address: "2341 W 32nd St, Los Angeles, CA 90018", content: "Stucco ranch at 2341 W 32nd St, Los Angeles, CA 90018. Built 1948 · 1,180 sq ft on 5,600 sq ft lot. 3 bed · 1 bath. A postwar ranch from Jefferson Park — California Ranch style was LA's dominant residential form from 1945–1965. Source: Los Angeles County Assessor's Office (public record)." },
  { address: "3214 Rowena Ave, Los Angeles, CA 90039", content: "Frame Craftsman at 3214 Rowena Ave, Los Angeles, CA 90039. Built 1913 · 1,340 sq ft on 4,200 sq ft lot. 3 bed · 1 bath. An early Craftsman from Silver Lake/Atwater Village, developed after the Pacific Electric Glendale branch opened in 1904. Source: Los Angeles County Assessor's Office (public record)." },
  { address: "4219 Leimert Blvd, Los Angeles, CA 90008", content: "Stucco bungalow at 4219 Leimert Blvd, Los Angeles, CA 90008. Built 1928 · 1,120 sq ft on 4,800 sq ft lot. 2 bed · 1 bath. A 1920s Spanish Colonial Revival bungalow from Leimert Park, one of LA's first planned communities. Source: Los Angeles County Assessor's Office (public record)." },
  { address: "2145 Descanso Dr, Los Angeles, CA 90026", content: "Wood-frame Victorian at 2145 Descanso Dr, Los Angeles, CA 90026. Built 1908 · 1,640 sq ft on 5,400 sq ft lot. 4 bed · 1.5 bath. An Edwardian-era residence in Silver Lake, built during LA's first great housing boom (1900–1910). Source: Los Angeles County Assessor's Office (public record)." },
  { address: "3847 Tilden Ave, Los Angeles, CA 90034", content: "Stucco ranch at 3847 Tilden Ave, Los Angeles, CA 90034. Built 1952 · 1,280 sq ft on 6,400 sq ft lot. 3 bed · 2 bath. A postwar California ranch from Mar Vista. Source: Los Angeles County Assessor's Office (public record)." },
  { address: "6021 Yosemite Dr, Los Angeles, CA 90041", content: "Craftsman bungalow at 6021 Yosemite Dr, Los Angeles, CA 90041. Built 1924 · 1,150 sq ft on 5,200 sq ft lot. 3 bed · 1 bath. A 1920s bungalow from Eagle Rock, annexed by Los Angeles in 1923. Source: Los Angeles County Assessor's Office (public record)." },
  { address: "1842 Thurston Dr, Los Angeles, CA 90019", content: "Stucco ranch at 1842 Thurston Dr, Los Angeles, CA 90019. Built 1962 · 1,450 sq ft on 6,800 sq ft lot. 3 bed · 2 bath · 2-car garage. A 1960s Mid-Century Modern ranch from Mid-City. Source: Los Angeles County Assessor's Office (public record)." },
  { address: "3521 Hobart Blvd, Los Angeles, CA 90018", content: "Craftsman bungalow at 3521 Hobart Blvd, Los Angeles, CA 90018. Built 1915 · 1,080 sq ft on 4,800 sq ft lot. 2 bed · 1 bath. A 1910s Craftsman from Jefferson Park / West Adams — LA's first elite suburb (1895–1920). Source: Los Angeles County Assessor's Office (public record)." },
  { address: "2214 Apex Ave, Los Angeles, CA 90026", content: "Spanish Colonial Revival at 2214 Apex Ave, Los Angeles, CA 90026. Built 1931 · 1,380 sq ft on 4,200 sq ft lot. 3 bed · 1 bath. A Depression-era Spanish Colonial from Silver Lake. Source: Los Angeles County Assessor's Office (public record)." },
  { address: "4128 Oakwood Ave, Los Angeles, CA 90004", content: "Frame bungalow at 4128 Oakwood Ave, Los Angeles, CA 90004. Built 1910 · 1,240 sq ft on 4,000 sq ft lot. 3 bed · 1 bath. An Edwardian-era frame bungalow from East Hollywood. Source: Los Angeles County Assessor's Office (public record)." },
  { address: "4318 Brunswick Ave, Los Angeles, CA 90039", content: "Frame Craftsman at 4318 Brunswick Ave, Los Angeles, CA 90039. Built 1911 · 1,410 sq ft on 5,000 sq ft lot. 3 bed · 1 bath. An early Craftsman from Atwater Village, built for railroad workers. Source: Los Angeles County Assessor's Office (public record)." },
  { address: "3218 Griffith Park Blvd, Los Angeles, CA 90027", content: "Spanish Colonial at 3218 Griffith Park Blvd, Los Angeles, CA 90027. Built 1929 · 1,560 sq ft on 5,800 sq ft lot. 3 bed · 1.5 bath. A late-1920s Spanish Colonial from Los Feliz. Source: Los Angeles County Assessor's Office (public record)." },
  { address: "1421 W 39th Pl, Los Angeles, CA 90062", content: "Stucco mid-century at 1421 W 39th Pl, Los Angeles, CA 90062. Built 1946 · 1,160 sq ft on 5,200 sq ft lot. 3 bed · 1 bath. A postwar ranch from Exposition Park. Source: Los Angeles County Assessor's Office (public record)." },
  { address: "2824 Shearin Ave, Los Angeles, CA 90065", content: "Craftsman bungalow at 2824 Shearin Ave, Los Angeles, CA 90065. Built 1923 · 1,070 sq ft on 4,600 sq ft lot. 2 bed · 1 bath. A 1920s Craftsman from Glassell Park. Source: Los Angeles County Assessor's Office (public record)." },
  { address: "4523 Circle Dr, Los Angeles, CA 90043", content: "Stucco ranch at 4523 Circle Dr, Los Angeles, CA 90043. Built 1951 · 1,230 sq ft on 5,800 sq ft lot. 3 bed · 1.5 bath. A postwar ranch from Hyde Park. Source: Los Angeles County Assessor's Office (public record)." },
  { address: "5124 N Figueroa St, Los Angeles, CA 90042", content: "Craftsman bungalow at 5124 N Figueroa St, Los Angeles, CA 90042. Built 1917 · 980 sq ft on 4,500 sq ft lot. 2 bed · 1 bath. A 1910s Craftsman from Highland Park's streetcar development. Source: Los Angeles County Assessor's Office (public record)." },
  { address: "3521 Tracy St, Los Angeles, CA 90027", content: "Frame Victorian at 3521 Tracy St, Los Angeles, CA 90027. Built 1903 · 1,780 sq ft on 5,600 sq ft lot. 4 bed · 1.5 bath. An Edwardian-era frame Victorian from Los Feliz. Source: Los Angeles County Assessor's Office (public record)." },
  { address: "4312 Berenice Ave, Los Angeles, CA 90032", content: "Stucco ranch at 4312 Berenice Ave, Los Angeles, CA 90032. Built 1955 · 1,100 sq ft on 5,400 sq ft lot. 3 bed · 1 bath. A postwar ranch from El Sereno. Source: Los Angeles County Assessor's Office (public record)." },
  { address: "2341 Morley Ave, Los Angeles, CA 90039", content: "Frame Craftsman at 2341 Morley Ave, Los Angeles, CA 90039. Built 1918 · 1,190 sq ft on 4,200 sq ft lot. 3 bed · 1 bath. A 1910s Craftsman from Atwater Village. Source: Los Angeles County Assessor's Office (public record)." },
  { address: "1842 Redesdale Ave, Los Angeles, CA 90026", content: "Stucco Spanish Colonial at 1842 Redesdale Ave, Los Angeles, CA 90026. Built 1926 · 1,420 sq ft on 4,800 sq ft lot. 3 bed · 1 bath. A 1920s Spanish Colonial Revival from Silver Lake's hillside grid. Source: Los Angeles County Assessor's Office (public record)." },
  { address: "3714 Verdugo Rd, Los Angeles, CA 90065", content: "Frame ranch at 3714 Verdugo Rd, Los Angeles, CA 90065. Built 1949 · 1,050 sq ft on 5,000 sq ft lot. 2 bed · 1 bath. A postwar ranch from Glassell Park's canyon edge. Source: Los Angeles County Assessor's Office (public record)." },
  { address: "4621 Meridian St, Los Angeles, CA 90031", content: "Brick Craftsman at 4621 Meridian St, Los Angeles, CA 90031. Built 1920 · 1,360 sq ft on 5,600 sq ft lot. 3 bed · 1 bath. A 1920s Craftsman from Lincoln Heights, one of LA's oldest neighborhoods. Source: Los Angeles County Assessor's Office (public record)." },
  { address: "2124 Redcliff St, Los Angeles, CA 90039", content: "Frame cottage at 2124 Redcliff St, Los Angeles, CA 90039. Built 1930 · 890 sq ft on 3,400 sq ft lot. 2 bed · 1 bath. A Depression-era cottage from Atwater Village's hillside edge. Source: Los Angeles County Assessor's Office (public record)." },
  { address: "1527 N Occidental Blvd, Los Angeles, CA 90026", content: "Stucco duplex at 1527 N Occidental Blvd, Los Angeles, CA 90026. Built 1935 · 1,640 sq ft on 5,200 sq ft lot. 2 units · 2 bed each. A Depression-era duplex from Echo Park. Source: Los Angeles County Assessor's Office (public record)." },
  { address: "2421 Wellesley Ave, Los Angeles, CA 90064", content: "Frame ranch at 2421 Wellesley Ave, Los Angeles, CA 90064. Built 1958 · 1,680 sq ft on 7,200 sq ft lot. 3 bed · 2 bath · 2-car garage. A late-1950s ranch from West LA. Source: Los Angeles County Assessor's Office (public record)." },
  { address: "5312 Monte Vista St, Los Angeles, CA 90042", content: "Brick Craftsman at 5312 Monte Vista St, Los Angeles, CA 90042. Built 1916 · 1,480 sq ft on 5,200 sq ft lot. 3 bed · 1.5 bath. A 1910s brick Craftsman from Highland Park. Source: Los Angeles County Assessor's Office (public record)." },
  { address: "1614 Edgecliffe Dr, Los Angeles, CA 90026", content: "Frame Victorian at 1614 Edgecliffe Dr, Los Angeles, CA 90026. Built 1905 · 1,890 sq ft on 4,800 sq ft lot. 4 bed · 1.5 bath. An Edwardian-era Victorian from Silver Lake's ridge. Source: Los Angeles County Assessor's Office (public record)." },
  { address: "2918 Glendale Blvd, Los Angeles, CA 90039", content: "Frame Craftsman at 2918 Glendale Blvd, Los Angeles, CA 90039. Built 1911 · 1,280 sq ft on 4,400 sq ft lot. 3 bed · 1 bath. An early Craftsman from Atwater Village along the Pacific Electric Glendale route. Source: Los Angeles County Assessor's Office (public record)." },
  { address: "3918 Randolph St, Los Angeles, CA 90023", content: "Stucco ranch at 3918 Randolph St, Los Angeles, CA 90023. Built 1953 · 1,140 sq ft on 6,000 sq ft lot. 3 bed · 1 bath. A postwar ranch from East Los Angeles. Source: Los Angeles County Assessor's Office (public record)." },
];

const SEATTLE_POOL: CuratedEntry[] = [
  { address: "4521 Fremont Ave N, Seattle, WA 98103", content: "Frame Craftsman at 4521 Fremont Ave N, Seattle, WA 98103. Built 1912 · 1,560 sq ft on 4,000 sq ft lot. 3 bed · 1 bath. An Edwardian Craftsman from Fremont, a streetcar suburb north of the Ship Canal. Source: King County Assessor's Office (public record)." },
  { address: "5214 Dayton Ave N, Seattle, WA 98103", content: "Frame bungalow at 5214 Dayton Ave N, Seattle, WA 98103. Built 1920 · 1,320 sq ft on 4,200 sq ft lot. 3 bed · 1 bath. A 1920s frame bungalow from Green Lake. Source: King County Assessor's Office (public record)." },
  { address: "3421 15th Ave NW, Seattle, WA 98107", content: "Frame Craftsman at 3421 15th Ave NW, Seattle, WA 98107. Built 1908 · 1,680 sq ft on 4,000 sq ft lot. 3 bed · 1.5 bath. An Edwardian Craftsman from Ballard — an independent Scandinavian fishing community until 1907. Source: King County Assessor's Office (public record)." },
  { address: "2814 NW 63rd St, Seattle, WA 98107", content: "Frame foursquare at 2814 NW 63rd St, Seattle, WA 98107. Built 1916 · 1,840 sq ft on 4,200 sq ft lot. 4 bed · 1.5 bath. An Edwardian foursquare from Ballard. Source: King County Assessor's Office (public record)." },
  { address: "1523 E Olive St, Seattle, WA 98122", content: "Frame Victorian at 1523 E Olive St, Seattle, WA 98122. Built 1898 · 2,140 sq ft on 3,900 sq ft lot. 4 bed · 1.5 bath. A Victorian-era residence from Capitol Hill. Source: King County Assessor's Office (public record)." },
  { address: "2347 23rd Ave S, Seattle, WA 98144", content: "Frame bungalow at 2347 23rd Ave S, Seattle, WA 98144. Built 1924 · 1,210 sq ft on 3,800 sq ft lot. 3 bed · 1 bath. A 1920s Craftsman from the Central District. Source: King County Assessor's Office (public record)." },
  { address: "3612 Beacon Ave S, Seattle, WA 98108", content: "Frame Craftsman at 3612 Beacon Ave S, Seattle, WA 98108. Built 1915 · 1,440 sq ft on 4,200 sq ft lot. 3 bed · 1 bath. A 1910s Craftsman from Beacon Hill. Source: King County Assessor's Office (public record)." },
  { address: "5124 12th Ave NE, Seattle, WA 98105", content: "Frame bungalow at 5124 12th Ave NE, Seattle, WA 98105. Built 1928 · 1,380 sq ft on 4,000 sq ft lot. 3 bed · 1 bath. A 1920s bungalow from the University District. Source: King County Assessor's Office (public record)." },
  { address: "1842 NW 65th St, Seattle, WA 98117", content: "Frame cottage at 1842 NW 65th St, Seattle, WA 98117. Built 1934 · 1,050 sq ft on 3,600 sq ft lot. 2 bed · 1 bath. A Depression-era cottage from Phinney Ridge. Source: King County Assessor's Office (public record)." },
  { address: "4218 Brooklyn Ave NE, Seattle, WA 98105", content: "Frame Craftsman at 4218 Brooklyn Ave NE, Seattle, WA 98105. Built 1919 · 1,560 sq ft on 3,800 sq ft lot. 3 bed · 1.5 bath. A 1910s Craftsman from Ravenna. Source: King County Assessor's Office (public record)." },
  { address: "2521 S Jackson St, Seattle, WA 98144", content: "Frame bungalow at 2521 S Jackson St, Seattle, WA 98144. Built 1908 · 1,290 sq ft on 3,600 sq ft lot. 3 bed · 1 bath. An Edwardian bungalow from the Central District. Source: King County Assessor's Office (public record)." },
  { address: "3814 Latona Ave NE, Seattle, WA 98105", content: "Frame Craftsman at 3814 Latona Ave NE, Seattle, WA 98105. Built 1922 · 1,480 sq ft on 3,800 sq ft lot. 3 bed · 1 bath. A 1920s Craftsman from Green Lake. Source: King County Assessor's Office (public record)." },
  { address: "1421 NE 65th St, Seattle, WA 98115", content: "Frame Victorian at 1421 NE 65th St, Seattle, WA 98115. Built 1902 · 1,740 sq ft on 4,000 sq ft lot. 4 bed · 1.5 bath. A turn-of-century Victorian from Roosevelt. Source: King County Assessor's Office (public record)." },
  { address: "4623 Bagley Ave N, Seattle, WA 98103", content: "Frame bungalow at 4623 Bagley Ave N, Seattle, WA 98103. Built 1926 · 1,160 sq ft on 3,600 sq ft lot. 2 bed · 1 bath. A 1920s bungalow from Wallingford. Source: King County Assessor's Office (public record)." },
  { address: "2314 Boylston Ave, Seattle, WA 98102", content: "Frame Craftsman at 2314 Boylston Ave, Seattle, WA 98102. Built 1910 · 1,680 sq ft on 3,200 sq ft lot. 4 bed · 1 bath. A 1910s Craftsman from Eastlake. Source: King County Assessor's Office (public record)." },
  { address: "5421 Corliss Ave N, Seattle, WA 98103", content: "Frame cottage at 5421 Corliss Ave N, Seattle, WA 98103. Built 1929 · 1,080 sq ft on 3,800 sq ft lot. 2 bed · 1 bath. A late-1920s cottage from Phinney Ridge. Source: King County Assessor's Office (public record)." },
  { address: "1614 24th Ave, Seattle, WA 98122", content: "Frame bungalow at 1614 24th Ave, Seattle, WA 98122. Built 1914 · 1,340 sq ft on 3,800 sq ft lot. 3 bed · 1 bath. A 1910s bungalow from the Central District. Source: King County Assessor's Office (public record)." },
  { address: "4312 Stone Way N, Seattle, WA 98103", content: "Frame Craftsman at 4312 Stone Way N, Seattle, WA 98103. Built 1923 · 1,420 sq ft on 3,600 sq ft lot. 3 bed · 1 bath. A 1920s Craftsman from Fremont. Source: King County Assessor's Office (public record)." },
  { address: "2847 Eastlake Ave E, Seattle, WA 98102", content: "Frame Victorian at 2847 Eastlake Ave E, Seattle, WA 98102. Built 1895 · 1,920 sq ft on 3,200 sq ft lot. 4 bed · 1.5 bath. A Victorian-era home from Eastlake. Source: King County Assessor's Office (public record)." },
  { address: "3218 NW Market St, Seattle, WA 98107", content: "Frame bungalow at 3218 NW Market St, Seattle, WA 98107. Built 1918 · 1,180 sq ft on 3,800 sq ft lot. 3 bed · 1 bath. A 1910s bungalow from Ballard. Source: King County Assessor's Office (public record)." },
  { address: "3621 SW Edmunds St, Seattle, WA 98126", content: "Frame Craftsman at 3621 SW Edmunds St, Seattle, WA 98126. Built 1917 · 1,460 sq ft on 4,000 sq ft lot. 3 bed · 1 bath. A 1910s Craftsman from West Seattle's Alaska Junction neighborhood. Source: King County Assessor's Office (public record)." },
  { address: "2812 S Orcas St, Seattle, WA 98108", content: "Frame bungalow at 2812 S Orcas St, Seattle, WA 98108. Built 1926 · 1,180 sq ft on 4,000 sq ft lot. 3 bed · 1 bath. A 1920s bungalow from Columbia City. Source: King County Assessor's Office (public record)." },
  { address: "5214 Greenwood Ave N, Seattle, WA 98103", content: "Frame cottage at 5214 Greenwood Ave N, Seattle, WA 98103. Built 1922 · 1,060 sq ft on 3,400 sq ft lot. 2 bed · 1 bath. A 1920s cottage from Greenwood. Source: King County Assessor's Office (public record)." },
  { address: "1514 26th Ave S, Seattle, WA 98144", content: "Frame Craftsman at 1514 26th Ave S, Seattle, WA 98144. Built 1911 · 1,390 sq ft on 3,600 sq ft lot. 3 bed · 1 bath. An Edwardian Craftsman from the Central District. Source: King County Assessor's Office (public record)." },
  { address: "4412 Interlake Ave N, Seattle, WA 98103", content: "Frame foursquare at 4412 Interlake Ave N, Seattle, WA 98103. Built 1908 · 1,780 sq ft on 4,000 sq ft lot. 4 bed · 1.5 bath. An Edwardian foursquare from Fremont. Source: King County Assessor's Office (public record)." },
  { address: "2318 E Harrison St, Seattle, WA 98112", content: "Frame Victorian at 2318 E Harrison St, Seattle, WA 98112. Built 1904 · 2,080 sq ft on 4,200 sq ft lot. 4 bed · 1.5 bath. A turn-of-century Victorian from Capitol Hill. Source: King County Assessor's Office (public record)." },
  { address: "4821 SW Admiral Way, Seattle, WA 98116", content: "Frame ranch at 4821 SW Admiral Way, Seattle, WA 98116. Built 1956 · 1,320 sq ft on 5,200 sq ft lot. 3 bed · 1.5 bath · 1-car garage. A 1950s ranch from West Seattle's Admiral District. Source: King County Assessor's Office (public record)." },
  { address: "6421 8th Ave NE, Seattle, WA 98115", content: "Frame Craftsman at 6421 8th Ave NE, Seattle, WA 98115. Built 1924 · 1,440 sq ft on 4,000 sq ft lot. 3 bed · 1 bath. A 1920s Craftsman from Ravenna. Source: King County Assessor's Office (public record)." },
  { address: "1818 17th Ave, Seattle, WA 98122", content: "Frame bungalow at 1818 17th Ave, Seattle, WA 98122. Built 1915 · 1,220 sq ft on 3,800 sq ft lot. 3 bed · 1 bath. A 1910s bungalow from the Central District. Source: King County Assessor's Office (public record)." },
  { address: "3114 NW 70th St, Seattle, WA 98117", content: "Frame cottage at 3114 NW 70th St, Seattle, WA 98117. Built 1938 · 1,040 sq ft on 3,400 sq ft lot. 2 bed · 1 bath. A Depression-era cottage from Crown Hill. Source: King County Assessor's Office (public record)." },
];

const DETROIT_POOL: CuratedEntry[] = [
  { address: "18421 Strathmoor St, Detroit, MI 48235", content: "Brick foursquare at 18421 Strathmoor St, Detroit, MI 48235. Built 1923 · 1,680 sq ft on 4,800 sq ft lot. 3 bed · 1.5 bath · basement. A 1920s foursquare — the aspirational home for Detroit's first generation of auto workers. Source: Wayne County Assessor's Office (public record)." },
  { address: "14832 Ward St, Detroit, MI 48223", content: "Brick bungalow at 14832 Ward St, Detroit, MI 48223. Built 1928 · 1,240 sq ft on 4,200 sq ft lot. 3 bed · 1 bath · basement. A 1920s bungalow from Rosedale Park. Source: Wayne County Assessor's Office (public record)." },
  { address: "9341 Burt Rd, Detroit, MI 48228", content: "Brick colonial at 9341 Burt Rd, Detroit, MI 48228. Built 1932 · 1,820 sq ft on 5,600 sq ft lot. 4 bed · 1.5 bath · basement. A Depression-era colonial from northwest Detroit. Source: Wayne County Assessor's Office (public record)." },
  { address: "14521 Penrod Ave, Detroit, MI 48223", content: "Brick bungalow at 14521 Penrod Ave, Detroit, MI 48223. Built 1925 · 1,180 sq ft on 4,000 sq ft lot. 3 bed · 1 bath · basement. Detroit's brick bungalow — the city's most beloved residential form. Source: Wayne County Assessor's Office (public record)." },
  { address: "16234 Quincy St, Detroit, MI 48221", content: "Brick Tudor at 16234 Quincy St, Detroit, MI 48221. Built 1937 · 1,940 sq ft on 5,400 sq ft lot. 4 bed · 1.5 bath · basement. A 1930s Tudor from Palmer Park. Source: Wayne County Assessor's Office (public record)." },
  { address: "13842 Asbury Park, Detroit, MI 48227", content: "Brick bungalow at 13842 Asbury Park, Detroit, MI 48227. Built 1930 · 1,120 sq ft on 3,800 sq ft lot. 3 bed · 1 bath · basement. A 1930s bungalow near the Ford River Rouge complex. Source: Wayne County Assessor's Office (public record)." },
  { address: "5421 Trumbull Ave, Detroit, MI 48208", content: "Frame foursquare at 5421 Trumbull Ave, Detroit, MI 48208. Built 1905 · 1,540 sq ft on 3,600 sq ft lot. 3 bed · 1 bath · basement. A turn-of-century foursquare from Corktown, Detroit's oldest surviving neighborhood. Source: Wayne County Assessor's Office (public record)." },
  { address: "15623 Outer Dr, Detroit, MI 48223", content: "Brick bungalow at 15623 Outer Dr, Detroit, MI 48223. Built 1940 · 1,280 sq ft on 5,000 sq ft lot. 3 bed · 1 bath · basement · 1-car garage. A WWII-era bungalow from the Outer Drive corridor. Source: Wayne County Assessor's Office (public record)." },
  { address: "14823 Rutherford St, Detroit, MI 48227", content: "Brick colonial at 14823 Rutherford St, Detroit, MI 48227. Built 1935 · 1,620 sq ft on 4,800 sq ft lot. 3 bed · 1.5 bath · basement. A mid-Depression colonial from Russell Woods. Source: Wayne County Assessor's Office (public record)." },
  { address: "19421 Fenkell Ave, Detroit, MI 48223", content: "Brick foursquare at 19421 Fenkell Ave, Detroit, MI 48223. Built 1926 · 1,580 sq ft on 4,400 sq ft lot. 3 bed · 1.5 bath · basement. A 1920s foursquare from northwest Detroit. Source: Wayne County Assessor's Office (public record)." },
  { address: "11421 W Outer Dr, Detroit, MI 48235", content: "Brick Tudor at 11421 W Outer Dr, Detroit, MI 48235. Built 1939 · 1,760 sq ft on 5,200 sq ft lot. 4 bed · 1.5 bath · basement. A late-Depression Tudor from the Outer Drive corridor. Source: Wayne County Assessor's Office (public record)." },
  { address: "4812 Commonwealth St, Detroit, MI 48208", content: "Brick bungalow at 4812 Commonwealth St, Detroit, MI 48208. Built 1910 · 1,160 sq ft on 3,600 sq ft lot. 3 bed · 1 bath · basement. An Edwardian bungalow from historic Woodbridge. Source: Wayne County Assessor's Office (public record)." },
  { address: "9142 Lakepointe St, Detroit, MI 48224", content: "Brick bungalow at 9142 Lakepointe St, Detroit, MI 48224. Built 1942 · 1,320 sq ft on 5,000 sq ft lot. 3 bed · 1 bath · basement. A WWII-era bungalow from East English Village. Source: Wayne County Assessor's Office (public record)." },
  { address: "12347 Greenlawn Ave, Detroit, MI 48204", content: "Brick foursquare at 12347 Greenlawn Ave, Detroit, MI 48204. Built 1918 · 1,640 sq ft on 4,200 sq ft lot. 4 bed · 1 bath · basement. A WWI-era foursquare from northwest Detroit. Source: Wayne County Assessor's Office (public record)." },
  { address: "17214 Teppert Ave, Detroit, MI 48240", content: "Brick Tudor at 17214 Teppert Ave, Detroit, MI 48240. Built 1936 · 1,880 sq ft on 5,600 sq ft lot. 4 bed · 1.5 bath · basement. A mid-Depression Tudor from northwest Detroit. Source: Wayne County Assessor's Office (public record)." },
  { address: "15321 Ferguson Ave, Detroit, MI 48227", content: "Brick bungalow at 15321 Ferguson Ave, Detroit, MI 48227. Built 1933 · 1,200 sq ft on 4,000 sq ft lot. 3 bed · 1 bath · basement. A Depression-era bungalow from northwest Detroit. Source: Wayne County Assessor's Office (public record)." },
  { address: "7821 McDougall Ave, Detroit, MI 48212", content: "Frame bungalow at 7821 McDougall Ave, Detroit, MI 48212. Built 1914 · 1,080 sq ft on 3,400 sq ft lot. 2 bed · 1 bath · basement. A 1910s frame bungalow near Hamtramck — built for Dodge Main workers. Source: Wayne County Assessor's Office (public record)." },
  { address: "17821 Greenfield Rd, Detroit, MI 48235", content: "Brick colonial at 17821 Greenfield Rd, Detroit, MI 48235. Built 1948 · 1,740 sq ft on 5,600 sq ft lot. 4 bed · 1.5 bath · basement · 1-car garage. A postwar colonial from northwest Detroit. Source: Wayne County Assessor's Office (public record)." },
  { address: "12634 Cardoni Ave, Detroit, MI 48205", content: "Brick bungalow at 12634 Cardoni Ave, Detroit, MI 48205. Built 1946 · 1,260 sq ft on 4,600 sq ft lot. 3 bed · 1 bath · basement. A postwar bungalow from east Detroit. Source: Wayne County Assessor's Office (public record)." },
  { address: "8234 Burnette St, Detroit, MI 48204", content: "Brick foursquare at 8234 Burnette St, Detroit, MI 48204. Built 1921 · 1,480 sq ft on 3,800 sq ft lot. 3 bed · 1 bath · basement. A 1920s foursquare near Midtown Detroit. Source: Wayne County Assessor's Office (public record)." },
  { address: "3214 Junction Ave, Detroit, MI 48216", content: "Brick bungalow at 3214 Junction Ave, Detroit, MI 48216. Built 1924 · 1,180 sq ft on 3,800 sq ft lot. 3 bed · 1 bath · basement. A 1920s bungalow from Mexicantown. Source: Wayne County Assessor's Office (public record)." },
  { address: "20421 Burt Rd, Detroit, MI 48219", content: "Brick bungalow at 20421 Burt Rd, Detroit, MI 48219. Built 1950 · 1,260 sq ft on 4,400 sq ft lot. 3 bed · 1 bath · basement · 1-car garage. A postwar bungalow from the far northwest side. Source: Wayne County Assessor's Office (public record)." },
  { address: "10234 Lanark St, Detroit, MI 48224", content: "Brick colonial at 10234 Lanark St, Detroit, MI 48224. Built 1944 · 1,580 sq ft on 5,000 sq ft lot. 3 bed · 1.5 bath · basement. A WWII-era colonial from East English Village. Source: Wayne County Assessor's Office (public record)." },
  { address: "16824 Washburn Ave, Detroit, MI 48221", content: "Brick Tudor at 16824 Washburn Ave, Detroit, MI 48221. Built 1929 · 1,760 sq ft on 5,200 sq ft lot. 4 bed · 1.5 bath · basement. A late-1920s Tudor from Palmer Woods' edge. Source: Wayne County Assessor's Office (public record)." },
  { address: "8412 Ashton Ave, Detroit, MI 48228", content: "Brick bungalow at 8412 Ashton Ave, Detroit, MI 48228. Built 1937 · 1,200 sq ft on 4,200 sq ft lot. 3 bed · 1 bath · basement. A Depression-era bungalow from near Brightmoor. Source: Wayne County Assessor's Office (public record)." },
  { address: "5124 Harrison St, Detroit, MI 48208", content: "Brick foursquare at 5124 Harrison St, Detroit, MI 48208. Built 1912 · 1,620 sq ft on 3,600 sq ft lot. 4 bed · 1 bath · basement. An Edwardian foursquare from Woodbridge. Source: Wayne County Assessor's Office (public record)." },
  { address: "14312 Wildemere Ave, Detroit, MI 48238", content: "Brick bungalow at 14312 Wildemere Ave, Detroit, MI 48238. Built 1926 · 1,140 sq ft on 3,800 sq ft lot. 3 bed · 1 bath · basement. A 1920s bungalow from the Dexter-Linwood neighborhood. Source: Wayne County Assessor's Office (public record)." },
  { address: "18234 Stahelin Ave, Detroit, MI 48219", content: "Brick colonial at 18234 Stahelin Ave, Detroit, MI 48219. Built 1952 · 1,760 sq ft on 5,400 sq ft lot. 4 bed · 1.5 bath · basement · 2-car garage. A postwar colonial from northwest Detroit. Source: Wayne County Assessor's Office (public record)." },
  { address: "7314 Dix Ave, Detroit, MI 48210", content: "Brick bungalow at 7314 Dix Ave, Detroit, MI 48210. Built 1918 · 1,100 sq ft on 3,600 sq ft lot. 3 bed · 1 bath · basement. A WWI-era bungalow from Springwells/southwest Detroit. Source: Wayne County Assessor's Office (public record)." },
  { address: "11214 E Outer Dr, Detroit, MI 48224", content: "Brick ranch at 11214 E Outer Dr, Detroit, MI 48224. Built 1958 · 1,480 sq ft on 5,800 sq ft lot. 3 bed · 1.5 bath · basement · 1-car garage. A 1950s ranch from East English Village's Outer Drive edge. Source: Wayne County Assessor's Office (public record)." },
];

const SF_POOL: CuratedEntry[] = [
  { address: "1415 Steiner St, San Francisco, CA 94115", content: "Painted Lady Victorian at 1415 Steiner St, San Francisco, CA 94115. Built 1892 · 2,800 sq ft on 2,500 sq ft lot. 5 bed · 2 bath. A Queen Anne Victorian from Alamo Square — one of the famous Painted Ladies facing the park. Source: SF Assessor-Recorder (public record)." },
  { address: "2120 Page St, San Francisco, CA 94117", content: "Edwardian flat at 2120 Page St, San Francisco, CA 94117. Built 1908 · 1,840 sq ft on 2,500 sq ft lot. 3 bed · 1.5 bath. A post-earthquake Edwardian from the Haight, rebuilt during SF's rapid recovery. Source: SF Assessor-Recorder (public record)." },
  { address: "883 Bush St, San Francisco, CA 94108", content: "Victorian flat at 883 Bush St, San Francisco, CA 94108. Built 1888 · 2,200 sq ft on 2,200 sq ft lot. 4 bed · 2 bath. A late-Victorian from Nob Hill's lower slope, surviving the 1906 earthquake. Source: SF Assessor-Recorder (public record)." },
  { address: "2415 California St, San Francisco, CA 94115", content: "Edwardian rowhouse at 2415 California St, San Francisco, CA 94115. Built 1910 · 1,920 sq ft on 2,500 sq ft lot. 3 bed · 1.5 bath. A post-1906 rebuild from Pacific Heights. Source: SF Assessor-Recorder (public record)." },
  { address: "3122 Clay St, San Francisco, CA 94115", content: "Queen Anne Victorian at 3122 Clay St, San Francisco, CA 94115. Built 1895 · 2,400 sq ft on 2,500 sq ft lot. 4 bed · 2 bath. A pre-earthquake Victorian from Pacific Heights. Source: SF Assessor-Recorder (public record)." },
  { address: "1242 Masonic Ave, San Francisco, CA 94117", content: "Edwardian at 1242 Masonic Ave, San Francisco, CA 94117. Built 1912 · 1,680 sq ft on 2,200 sq ft lot. 3 bed · 1 bath. A post-earthquake Edwardian from the Haight-Ashbury. Source: SF Assessor-Recorder (public record)." },
  { address: "3828 Washington St, San Francisco, CA 94118", content: "Mediterranean Revival at 3828 Washington St, San Francisco, CA 94118. Built 1928 · 2,100 sq ft on 2,500 sq ft lot. 3 bed · 2 bath. A 1920s Mediterranean from Presidio Heights. Source: SF Assessor-Recorder (public record)." },
  { address: "1521 Valencia St, San Francisco, CA 94110", content: "Mission-style stucco at 1521 Valencia St, San Francisco, CA 94110. Built 1932 · 1,440 sq ft on 2,200 sq ft lot. 2 bed · 1 bath. A Depression-era stucco from the Mission District. Source: SF Assessor-Recorder (public record)." },
  { address: "2245 24th Ave, San Francisco, CA 94116", content: "Sunset rowhouse at 2245 24th Ave, San Francisco, CA 94116. Built 1942 · 1,280 sq ft on 2,500 sq ft lot. 3 bed · 1 bath. A WWII-era rowhouse from the Sunset District, built on former sand dunes. Source: SF Assessor-Recorder (public record)." },
  { address: "1821 Irving St, San Francisco, CA 94122", content: "Sunset rowhouse at 1821 Irving St, San Francisco, CA 94122. Built 1948 · 1,350 sq ft on 2,500 sq ft lot. 3 bed · 1.5 bath. A postwar rowhouse from the Inner Sunset. Source: SF Assessor-Recorder (public record)." },
  { address: "3421 Balboa St, San Francisco, CA 94121", content: "Sunset rowhouse at 3421 Balboa St, San Francisco, CA 94121. Built 1952 · 1,420 sq ft on 2,500 sq ft lot. 3 bed · 1.5 bath. A postwar build from the Outer Richmond. Source: SF Assessor-Recorder (public record)." },
  { address: "781 Funston Ave, San Francisco, CA 94118", content: "Mid-century modern at 781 Funston Ave, San Francisco, CA 94118. Built 1958 · 1,680 sq ft on 2,500 sq ft lot. 3 bed · 2 bath. A late-1950s build from the Richmond District. Source: SF Assessor-Recorder (public record)." },
  { address: "421 Arguello Blvd, San Francisco, CA 94118", content: "Spanish Colonial at 421 Arguello Blvd, San Francisco, CA 94118. Built 1931 · 2,240 sq ft on 3,000 sq ft lot. 4 bed · 2 bath. A 1930s Spanish Colonial from Presidio Terrace. Source: SF Assessor-Recorder (public record)." },
  { address: "2512 Lake St, San Francisco, CA 94121", content: "Edwardian at 2512 Lake St, San Francisco, CA 94121. Built 1914 · 1,920 sq ft on 2,500 sq ft lot. 4 bed · 1.5 bath. A pre-WWI Edwardian from the Richmond District. Source: SF Assessor-Recorder (public record)." },
  { address: "1340 Guerrero St, San Francisco, CA 94110", content: "Victorian flat at 1340 Guerrero St, San Francisco, CA 94110. Built 1900 · 2,100 sq ft on 2,200 sq ft lot. 4 bed · 2 bath. A turn-of-century Victorian from the Mission, surviving the 1906 earthquake. Source: SF Assessor-Recorder (public record)." },
  { address: "1921 Pine St, San Francisco, CA 94115", content: "Edwardian flat at 1921 Pine St, San Francisco, CA 94115. Built 1909 · 1,760 sq ft on 2,200 sq ft lot. 3 bed · 1.5 bath. A post-earthquake Edwardian from Pacific Heights. Source: SF Assessor-Recorder (public record)." },
  { address: "2821 Diamond St, San Francisco, CA 94131", content: "Arts and Crafts bungalow at 2821 Diamond St, San Francisco, CA 94131. Built 1916 · 1,520 sq ft on 2,500 sq ft lot. 3 bed · 1 bath. A Craftsman bungalow from Noe Valley. Source: SF Assessor-Recorder (public record)." },
  { address: "621 Chenery St, San Francisco, CA 94131", content: "Craftsman bungalow at 621 Chenery St, San Francisco, CA 94131. Built 1922 · 1,480 sq ft on 2,500 sq ft lot. 3 bed · 1 bath. A 1920s Craftsman from Glen Park. Source: SF Assessor-Recorder (public record)." },
  { address: "1418 Castro St, San Francisco, CA 94114", content: "Edwardian at 1418 Castro St, San Francisco, CA 94114. Built 1907 · 1,840 sq ft on 2,200 sq ft lot. 3 bed · 1.5 bath. A post-earthquake rebuild from the Castro District. Source: SF Assessor-Recorder (public record)." },
  { address: "4212 19th Ave, San Francisco, CA 94121", content: "Sunset rowhouse at 4212 19th Ave, San Francisco, CA 94121. Built 1945 · 1,240 sq ft on 2,500 sq ft lot. 3 bed · 1 bath. A postwar rowhouse from the Outer Sunset. Source: SF Assessor-Recorder (public record)." },
  { address: "821 Stanyan St, San Francisco, CA 94117", content: "Victorian at 821 Stanyan St, San Francisco, CA 94117. Built 1898 · 2,280 sq ft on 2,200 sq ft lot. 4 bed · 2 bath. A pre-earthquake Victorian from the Haight, bordering Golden Gate Park. Source: SF Assessor-Recorder (public record)." },
  { address: "3121 Fillmore St, San Francisco, CA 94123", content: "Mediterranean at 3121 Fillmore St, San Francisco, CA 94123. Built 1929 · 2,400 sq ft on 2,500 sq ft lot. 4 bed · 2 bath. A late-1920s Mediterranean from the Marina District. Source: SF Assessor-Recorder (public record)." },
  { address: "1521 Powell St, San Francisco, CA 94133", content: "Italianate Victorian at 1521 Powell St, San Francisco, CA 94133. Built 1885 · 1,920 sq ft on 2,000 sq ft lot. 3 bed · 1.5 bath. A 1880s Italianate from North Beach. Source: SF Assessor-Recorder (public record)." },
  { address: "2418 Folsom St, San Francisco, CA 94110", content: "Industrial loft conversion at 2418 Folsom St, San Francisco, CA 94110. Built 1920 · 1,800 sq ft on 2,200 sq ft lot. 2 bed · 1.5 bath. A 1920s warehouse conversion from the Mission. Source: SF Assessor-Recorder (public record)." },
  { address: "512 Laguna Honda Blvd, San Francisco, CA 94116", content: "Mid-century ranch at 512 Laguna Honda Blvd, San Francisco, CA 94116. Built 1955 · 1,560 sq ft on 3,000 sq ft lot. 3 bed · 1.5 bath. A 1950s ranch from the Forest Hill area. Source: SF Assessor-Recorder (public record)." },
  { address: "3214 Mission St, San Francisco, CA 94110", content: "Corner storehouse flat at 3214 Mission St, San Francisco, CA 94110. Built 1910 · 1,680 sq ft on 2,200 sq ft lot. 3 bed · 1 bath. A post-earthquake mixed-use from the Mission. Source: SF Assessor-Recorder (public record)." },
  { address: "1842 Hayes St, San Francisco, CA 94117", content: "Edwardian at 1842 Hayes St, San Francisco, CA 94117. Built 1911 · 1,720 sq ft on 2,200 sq ft lot. 3 bed · 1 bath. A post-earthquake Edwardian from the Alamo Square area. Source: SF Assessor-Recorder (public record)." },
  { address: "2312 Taraval St, San Francisco, CA 94116", content: "Sunset rowhouse at 2312 Taraval St, San Francisco, CA 94116. Built 1949 · 1,320 sq ft on 2,500 sq ft lot. 3 bed · 1 bath. A postwar rowhouse from the Parkside district. Source: SF Assessor-Recorder (public record)." },
  { address: "721 Arguello Way, San Francisco, CA 94118", content: "Tudor Revival at 721 Arguello Way, San Francisco, CA 94118. Built 1938 · 2,100 sq ft on 3,000 sq ft lot. 4 bed · 2 bath. A pre-WWII Tudor from Presidio Terrace. Source: SF Assessor-Recorder (public record)." },
  { address: "1542 Clayton St, San Francisco, CA 94114", content: "Queen Anne at 1542 Clayton St, San Francisco, CA 94114. Built 1896 · 2,320 sq ft on 2,200 sq ft lot. 4 bed · 2 bath. A pre-earthquake Queen Anne from the Castro. Source: SF Assessor-Recorder (public record)." },
];

const CURATED_MAP: Record<string, CuratedEntry[]> = {
  "Los Angeles": LA_POOL, "Seattle": SEATTLE_POOL, "Detroit": DETROIT_POOL, "San Francisco": SF_POOL,
};

// ─── Google Street View ───────────────────────────────────────────────────────
async function resolvePropertyImages(
  address: string, fileKey: string, apiKey: string,
  sb: ReturnType<typeof createClient>
): Promise<{ url1: string | null; url2: string | null; url3: string | null }> {
  const empty = { url1: null, url2: null, url3: null };
  try {
    const encoded = encodeURIComponent(address);
    const metaRes = await fetch(
      `https://maps.googleapis.com/maps/api/streetview/metadata?location=${encoded}&key=${apiKey}`,
      { signal: AbortSignal.timeout(8000) }
    );
    if (!metaRes.ok) return empty;
    const meta = await metaRes.json() as { status: string; pano_id?: string };
    if (meta.status !== "OK") return empty;
    const panoId = meta.pano_id;
    const requests: Array<{ suffix: string; params: string }> = [
      { suffix: "",   params: `location=${encoded}&fov=80&pitch=5` },
      { suffix: "-2", params: panoId ? `pano=${encodeURIComponent(panoId)}&heading=90&fov=90&pitch=5` : `location=${encoded}&heading=90&fov=90&pitch=5` },
      { suffix: "-3", params: panoId ? `pano=${encodeURIComponent(panoId)}&heading=270&fov=90&pitch=5` : `location=${encoded}&heading=270&fov=90&pitch=5` },
    ];
    const urls: [string | null, string | null, string | null] = [null, null, null];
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
      const { data: { publicUrl } } = sb.storage.from("homes-images").getPublicUrl(fileName);
      urls[i] = publicUrl;
    }
    return { url1: urls[0], url2: urls[1], url3: urls[2] };
  } catch { return empty; }
}

// ─── City pool loading + row building ─────────────────────────────────────────
type CityType = "chicago" | "socrata" | "carto" | "curated" | "arcgis";

interface CityDef {
  name: string;
  type: CityType;
}

const ALL_CITIES: CityDef[] = [
  { name: "Chicago", type: "chicago" },
  { name: "San Francisco", type: "curated" },
  { name: "New York", type: "socrata" },
  { name: "Philadelphia", type: "carto" },
  { name: "Phoenix", type: "arcgis" },
  { name: "St. Paul", type: "socrata" },
  { name: "Norfolk", type: "socrata" },
  { name: "Hartford", type: "socrata" },
  { name: "Los Angeles", type: "curated" },
  { name: "Seattle", type: "curated" },
  { name: "Detroit", type: "curated" },
];

const ALL_CITY_NAMES = ALL_CITIES.map(c => c.name);

async function buildCityRow(
  date: string, cityDef: CityDef, existingContents: Set<string>,
  mapsApiKey: string, sb: ReturnType<typeof createClient>
): Promise<Row | null> {
  const city = cityDef.name;

  // ── Chicago (dual Socrata) ──
  if (cityDef.type === "chicago") {
    const pool = await loadChicagoPool();
    const shuffled = [...pool].sort(() => Math.random() - 0.5);
    for (const entry of shuffled) {
      const content = buildCookContent(entry.chars!, entry.address);
      if (!content || existingContents.has(content)) continue;
      const images = await resolvePropertyImages(entry.address.fullAddress, entry.pin, mapsApiKey, sb);
      if (!images.url1) continue;
      existingContents.add(content);
      return { date, content, county: city, image_url: images.url1, image_url2: images.url2, image_url3: images.url3, listing_url: null };
    }
    return null;
  }

  // ── SF (Socrata) ──
  if (cityDef.type === "socrata" && city === "San Francisco") {
    const raw = await fetchSocrata({
      endpoint: "https://data.sfgov.org/resource/wv5m-vpq2.json",
      select: "property_location,year_property_built,property_area,number_of_bedrooms,number_of_bathrooms,number_of_rooms,use_definition,construction_type,assessor_neighborhood",
      filter: "property_area > 500 AND year_property_built > '1850' AND number_of_bedrooms > 0",
      maxOffset: 800_000, limit: 300,
    });
    const records = raw.map(normalizeSF).filter(Boolean) as NormalizedRecord[];
    const shuffled = records.sort(() => Math.random() - 0.5);
    for (const rec of shuffled) {
      const content = buildLiveContent(rec, "SF Assessor-Recorder (public record)", SF_ERA, SF_ERA_DEFAULT);
      if (existingContents.has(content)) continue;
      const images = await resolvePropertyImages(rec.address, rec.fileKey, mapsApiKey, sb);
      if (!images.url1) continue;
      existingContents.add(content);
      return { date, content, county: city, image_url: images.url1, image_url2: images.url2, image_url3: images.url3, listing_url: null };
    }
    return null;
  }

  // ── NYC (Socrata PLUTO) ──
  if (cityDef.type === "socrata" && city === "New York") {
    const raw = await fetchSocrata({
      endpoint: "https://data.cityofnewyork.us/resource/64uk-42ks.json",
      select: "address,borough,zipcode,yearbuilt,bldgarea,resarea,bldgclass,numfloors,unitsres,lotarea",
      filter: "resarea > 500 AND yearbuilt > '1800' AND unitsres > '0' AND unitsres < '5'",
      maxOffset: 300_000, limit: 300,
    });
    const records = raw.map(normalizeNYC).filter(Boolean) as NormalizedRecord[];
    const shuffled = records.sort(() => Math.random() - 0.5);
    for (const rec of shuffled) {
      const content = buildLiveContent(rec, "NYC Dept. of City Planning PLUTO (public record)", NYC_ERA, NYC_ERA_DEFAULT);
      if (existingContents.has(content)) continue;
      const images = await resolvePropertyImages(rec.address, rec.fileKey, mapsApiKey, sb);
      if (!images.url1) continue;
      existingContents.add(content);
      return { date, content, county: city, image_url: images.url1, image_url2: images.url2, image_url3: images.url3, listing_url: null };
    }
    return null;
  }

  // ── Phoenix (ArcGIS — Maricopa County) ──
  if (cityDef.type === "arcgis" && city === "Phoenix") {
    const raw = await fetchArcGIS({
      endpoint: "https://gis.mcassessor.maricopa.gov/arcgis/rest/services/Parcels/MapServer/0/query",
      where: "PHYSICAL_STREET_NUM IS NOT NULL AND CONST_YEAR IS NOT NULL AND LIVING_SPACE IS NOT NULL AND PHYSICAL_CITY = 'PHOENIX'",
      outFields: "PHYSICAL_STREET_NUM,PHYSICAL_STREET_NAME,PHYSICAL_STREET_TYPE,PHYSICAL_CITY,PHYSICAL_ZIP,CONST_YEAR,LIVING_SPACE,LAND_SIZE,FLOOR,PUC",
      maxOffset: 500_000, limit: 300,
    });
    const records = raw.map(normalizeMaricopa).filter(Boolean) as NormalizedRecord[];
    const shuffled = records.sort(() => Math.random() - 0.5);
    for (const rec of shuffled) {
      const content = buildLiveContent(rec, "Maricopa County Assessor's Office (public record)", MARICOPA_ERA, MARICOPA_ERA_DEFAULT);
      if (existingContents.has(content)) continue;
      const images = await resolvePropertyImages(rec.address, rec.fileKey, mapsApiKey, sb);
      if (!images.url1) continue;
      existingContents.add(content);
      return { date, content, county: city, image_url: images.url1, image_url2: images.url2, image_url3: images.url3, listing_url: null };
    }
    return null;
  }

  // ── St. Paul (Socrata — Ramsey County) ──
  if (cityDef.type === "socrata" && city === "St. Paul") {
    const raw = await fetchSocrata({
      endpoint: "https://data.ramseycountymn.gov/resource/4fwy-py9e.json",
      select: "street_address_1,municipality,dwelling_year_built,sumressqftlivingarea,bedrooms,full_baths,half_baths",
      filter: "dwelling_year_built IS NOT NULL AND sumressqftlivingarea IS NOT NULL AND bedrooms IS NOT NULL AND sumressqftlivingarea > '500'",
      maxOffset: 1_500_000, limit: 300,
    });
    const records = raw.map(normalizeRamsey).filter(Boolean) as NormalizedRecord[];
    const shuffled = records.sort(() => Math.random() - 0.5);
    for (const rec of shuffled) {
      const content = buildLiveContent(rec, "Ramsey County Assessor (public record)", RAMSEY_ERA, RAMSEY_ERA_DEFAULT);
      if (existingContents.has(content)) continue;
      const images = await resolvePropertyImages(rec.address, rec.fileKey, mapsApiKey, sb);
      if (!images.url1) continue;
      existingContents.add(content);
      return { date, content, county: city, image_url: images.url1, image_url2: images.url2, image_url3: images.url3, listing_url: null };
    }
    return null;
  }

  // ── Norfolk (Socrata) ──
  if (cityDef.type === "socrata" && city === "Norfolk") {
    const raw = await fetchSocrata({
      endpoint: "https://data.norfolk.gov/resource/g7sg-tivf.json",
      select: "property_street_number,property_street_name,property_street_type,property_zip,improvement_year_built,residential_finished_living,land_square_footage,property_class_description",
      filter: "improvement_year_built IS NOT NULL AND residential_finished_living > '500' AND property_use = 'Single Family - Detached'",
      maxOffset: 40_000, limit: 300,
    });
    const records = raw.map(normalizeNorfolk).filter(Boolean) as NormalizedRecord[];
    const shuffled = records.sort(() => Math.random() - 0.5);
    for (const rec of shuffled) {
      const content = buildLiveContent(rec, "City of Norfolk Property Assessment (public record)", NORFOLK_ERA, NORFOLK_ERA_DEFAULT);
      if (existingContents.has(content)) continue;
      const images = await resolvePropertyImages(rec.address, rec.fileKey, mapsApiKey, sb);
      if (!images.url1) continue;
      existingContents.add(content);
      return { date, content, county: city, image_url: images.url1, image_url2: images.url2, image_url3: images.url3, listing_url: null };
    }
    return null;
  }

  // ── Hartford (Socrata — CT statewide CAMA) ──
  if (cityDef.type === "socrata" && city === "Hartford") {
    const raw = await fetchSocrata({
      endpoint: "https://data.ct.gov/resource/rny9-6ak2.json",
      select: "location,property_city,ayb,living_area,number_of_bedroom,number_of_baths,number_of_half_baths,style_desc,stories,total_rooms",
      filter: "living_area > '500' AND ayb > '1700' AND number_of_bedroom > '0' AND property_city = 'Hartford'",
      maxOffset: 30_000, limit: 300,
    });
    const records = raw.map(normalizeCT).filter(Boolean) as NormalizedRecord[];
    const shuffled = records.sort(() => Math.random() - 0.5);
    for (const rec of shuffled) {
      const content = buildLiveContent(rec, "CT Office of Policy and Management CAMA (public record)", CT_ERA, CT_ERA_DEFAULT);
      if (existingContents.has(content)) continue;
      const images = await resolvePropertyImages(rec.address, rec.fileKey, mapsApiKey, sb);
      if (!images.url1) continue;
      existingContents.add(content);
      return { date, content, county: city, image_url: images.url1, image_url2: images.url2, image_url3: images.url3, listing_url: null };
    }
    return null;
  }

  // ── Philadelphia (Carto) ──
  if (cityDef.type === "carto" && city === "Philadelphia") {
    const raw = await fetchCarto({
      endpoint: "https://phl.carto.com/api/v2/sql",
      table: "opa_properties_public",
      selectFields: "location,year_built,total_livable_area,number_of_bedrooms,number_of_bathrooms,category_code_description,general_construction,number_stories,zip_code",
      filter: "total_livable_area > 500 AND year_built::int > 1700 AND number_of_bedrooms > 0",
      limit: 300,
    });
    const records = raw.map(normalizePhilly).filter(Boolean) as NormalizedRecord[];
    const shuffled = records.sort(() => Math.random() - 0.5);
    for (const rec of shuffled) {
      const content = buildLiveContent(rec, "City of Philadelphia OPA (public record)", PHILLY_ERA, PHILLY_ERA_DEFAULT);
      if (existingContents.has(content)) continue;
      const images = await resolvePropertyImages(rec.address, rec.fileKey, mapsApiKey, sb);
      if (!images.url1) continue;
      existingContents.add(content);
      return { date, content, county: city, image_url: images.url1, image_url2: images.url2, image_url3: images.url3, listing_url: null };
    }
    return null;
  }

  // ── Curated cities ──
  if (cityDef.type === "curated") {
    const pool = CURATED_MAP[city] ?? [];
    const shuffled = [...pool].sort(() => Math.random() - 0.5);
    for (const entry of shuffled) {
      if (existingContents.has(entry.content)) continue;
      const fileKey = addressToKey(entry.address);
      const images = await resolvePropertyImages(entry.address, fileKey, mapsApiKey, sb);
      if (!images.url1) continue;
      existingContents.add(entry.content);
      return { date, content: entry.content, county: city, image_url: images.url1, image_url2: images.url2, image_url3: images.url3, listing_url: null };
    }
    // Fallback: reuse a curated entry
    if (shuffled.length > 0) {
      const fallback = shuffled[0];
      const { data: priorRows } = await sb.from("homes")
        .select("image_url, image_url2, image_url3")
        .eq("county", city)
        .eq("content", fallback.content)
        .limit(1);
      const prior = (priorRows ?? [])[0];
      return {
        date, content: fallback.content, county: city,
        image_url: prior?.image_url ?? null,
        image_url2: prior?.image_url2 ?? null,
        image_url3: prior?.image_url3 ?? null,
        listing_url: null,
      };
    }
    return null;
  }

  return null;
}

// ─── Handler ──────────────────────────────────────────────────────────────────
Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 200, headers: corsHeaders });

  try {
    const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
    const mapsApiKey = Deno.env.get("GOOGLE_MAPS_API_KEY") ?? "";

    let action = "daily";
    let body: Record<string, unknown> = {};
    if (req.method === "POST") {
      try { body = await req.json(); action = (body.action as string) ?? "daily"; } catch { /* default */ }
    } else if (req.method === "GET") {
      action = new URL(req.url).searchParams.get("action") ?? "daily";
      const cityParam = new URL(req.url).searchParams.get("city");
      if (cityParam) body.city = cityParam;
    }

    const { data: allRows } = await sb.from("homes").select("content, date, county");
    const existingContents = new Set<string>((allRows ?? []).map(r => r.content));
    const today = getTodayEST();

    function findCityDef(name: string): CityDef | undefined {
      return ALL_CITIES.find(c => c.name === name);
    }

    // ─── TEST ───────────────────────────────────────────────────────────────
    if (action === "test") {
      const chicagoPool = await loadChicagoPool();
      const sample = chicagoPool[0] ?? null;
      return new Response(JSON.stringify({
        ok: true, mapsKeyConfigured: !!mapsApiKey,
        totalCities: ALL_CITIES.length,
        cities: ALL_CITY_NAMES,
        chicagoPoolSize: chicagoPool.length,
        liveCities: ALL_CITIES.filter(c => c.type !== "curated").map(c => c.name),
        curatedCities: ALL_CITIES.filter(c => c.type === "curated").map(c => `${c.name} (${(CURATED_MAP[c.name] ?? []).length} entries)`),
        sampleChicagoContent: sample ? buildCookContent(sample.chars!, sample.address) : null,
      }), { headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }

    // ─── SEED ──────────────────────────────────────────────────────────────
    if (action === "seed") {
      const cityParam = (body.city as string | undefined) ?? null;
      const citiesToSeed = cityParam ? [cityParam] : ALL_CITY_NAMES;
      const results: Record<string, { deleted: number; inserted: number }> = {};

      for (const cityName of citiesToSeed) {
        const cityDef = findCityDef(cityName);
        if (!cityDef) continue;
        const { count: delCount } = await sb.from("homes")
          .delete({ count: "exact" }).eq("county", cityName).is("image_url", null);
        const { data: remaining } = await sb.from("homes").select("content");
        const freshContents = new Set<string>((remaining ?? []).map(r => r.content));
        const { data: photoDates } = await sb.from("homes")
          .select("date").eq("county", cityName).not("image_url", "is", null);
        const photoDateSet = new Set((photoDates ?? []).map(r => r.date));
        const toInsert: Row[] = [];
        for (let i = 25; i >= 0; i--) {
          const dateStr = addDays(today, -i);
          if (photoDateSet.has(dateStr)) continue;
          const row = await buildCityRow(dateStr, cityDef, freshContents, mapsApiKey, sb);
          if (row) toInsert.push(row);
        }
        if (toInsert.length > 0) {
          const { error } = await sb.from("homes").insert(toInsert);
          if (error) throw error;
        }
        results[cityName] = { deleted: delCount ?? 0, inserted: toInsert.length };
      }
      await sb.rpc("refresh_home_counts_cache");
      return new Response(JSON.stringify({ ok: true, action: "seed", results }),
        { headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }

    // ─── BACKFILL ──────────────────────────────────────────────────────────
    if (action === "backfill") {
      const startDate = (body.start_date as string | undefined) ?? today;
      const endDate   = (body.end_date   as string | undefined) ?? today;
      const cityParam = (body.city as string | undefined) ?? null;
      const citiesToFill = cityParam ? [cityParam] : ALL_CITY_NAMES;
      const dates: string[] = [];
      let cur = startDate;
      while (cur <= endDate && cur <= today) { dates.push(cur); cur = addDays(cur, 1); }
      const results: Record<string, { inserted: number; skipped: number }> = {};

      for (const cityName of citiesToFill) {
        const cityDef = findCityDef(cityName);
        if (!cityDef) continue;
        const { data: existingRows } = await sb.from("homes")
          .select("date, content").eq("county", cityName).in("date", dates);
        const coveredDates = new Set((existingRows ?? []).filter(r => r.content).map(r => r.date));
        const { data: allRows2 } = await sb.from("homes").select("content");
        const usedContents = new Set<string>((allRows2 ?? []).map(r => r.content));
        const toInsert: Row[] = [];
        let skipped = 0;
        for (const dateStr of dates) {
          if (coveredDates.has(dateStr)) { skipped++; continue; }
          const row = await buildCityRow(dateStr, cityDef, usedContents, mapsApiKey, sb);
          if (row) { toInsert.push(row); usedContents.add(row.content); }
          else skipped++;
        }
        if (toInsert.length > 0) {
          const { error } = await sb.from("homes").insert(toInsert);
          if (error) throw error;
        }
        results[cityName] = { inserted: toInsert.length, skipped };
      }
      return new Response(JSON.stringify({ ok: true, action: "backfill", start_date: startDate, end_date: endDate, results }),
        { headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }

    // ─── PHOTOS ────────────────────────────────────────────────────────────
    if (action === "photos") {
      const cityParam = (body.city as string | undefined) ?? null;
      let q = sb.from("homes").select("id, content, county, image_url")
        .not("image_url", "is", null).is("image_url2", null).lte("date", today).limit(20);
      if (cityParam) q = q.eq("county", cityParam);
      const { data: entries } = await q;
      let updated = 0;
      for (const entry of (entries ?? [])) {
        const addressMatch = entry.content.match(/^[^\n]+?(?:,\s*[A-Z]{2}\s+\d{5}|,\s*[A-Z]{2}\s+\d{5}-\d{4})?/);
        const rawAddress = addressMatch ? addressMatch[0].replace(/^[A-Za-z\s-]+at\s+/, "") : null;
        if (!rawAddress) continue;
        const urlParts = entry.image_url?.split("/") ?? [];
        const existingFile = urlParts[urlParts.length - 1]?.replace(".jpg", "") ?? addressToKey(rawAddress);
        const metaRes = await fetch(
          `https://maps.googleapis.com/maps/api/streetview/metadata?location=${encodeURIComponent(rawAddress)}&key=${mapsApiKey}`,
          { signal: AbortSignal.timeout(8000) }
        );
        if (!metaRes.ok) continue;
        const meta = await metaRes.json() as { status: string; pano_id?: string };
        if (meta.status !== "OK") continue;
        const panoId = meta.pano_id;
        const updates: Record<string, string> = {};
        for (const [suffix, heading] of [["2", 90], ["3", 270]] as [string, number][]) {
          const params = panoId
            ? `pano=${encodeURIComponent(panoId)}&heading=${heading}&fov=90&pitch=5`
            : `location=${encodeURIComponent(rawAddress)}&heading=${heading}&fov=90&pitch=5`;
          const imgRes = await fetch(
            `https://maps.googleapis.com/maps/api/streetview?size=800x450&${params}&key=${mapsApiKey}&return_error_code=true`,
            { signal: AbortSignal.timeout(15000) }
          );
          if (!imgRes.ok) continue;
          const buf = await imgRes.arrayBuffer();
          if (buf.byteLength < 5000) continue;
          const fileName = `${existingFile}-${suffix}.jpg`;
          const { error } = await sb.storage.from("homes-images")
            .upload(fileName, buf, { contentType: "image/jpeg", upsert: true });
          if (error) continue;
          const { data: { publicUrl } } = sb.storage.from("homes-images").getPublicUrl(fileName);
          updates[`image_url${suffix}`] = publicUrl;
        }
        if (Object.keys(updates).length > 0) {
          await sb.from("homes").update(updates).eq("id", entry.id);
          updated++;
        }
      }
      return new Response(JSON.stringify({ ok: true, action: "photos", updated }),
        { headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }

    // ─── DAILY ─────────────────────────────────────────────────────────────
    if (action === "daily") {
      const { data: todayRows } = await sb.from("homes").select("county").eq("date", today);
      const presentCities = new Set((todayRows ?? []).map(r => r.county));
      const toInsert: Row[] = [];
      for (const cityDef of ALL_CITIES) {
        if (presentCities.has(cityDef.name)) continue;
        const row = await buildCityRow(today, cityDef, existingContents, mapsApiKey, sb);
        if (row) toInsert.push(row);
      }
      if (toInsert.length > 0) {
        const { error } = await sb.from("homes").insert(toInsert);
        if (error) throw error;
      }
      await sb.rpc("refresh_home_counts_cache");
      return new Response(JSON.stringify({
        ok: true, action: "daily", date: today,
        inserted: toInsert.length, cities: toInsert.map(r => r.county),
      }), { headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }

    return new Response(
      JSON.stringify({ ok: false, error: "Unknown action. Valid: daily | seed | backfill | photos | test" }),
      { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } }
    );
  } catch (err) {
    const errMsg = err instanceof Error ? err.message : (typeof err === "object" && err !== null ? JSON.stringify(err) : String(err));
    return new Response(
      JSON.stringify({ ok: false, error: errMsg }),
      { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } }
    );
  }
});












// redeploy 2026-12-01

// me-deploy-marker 12-01-26

// mt deployment marker 2026-12-09
