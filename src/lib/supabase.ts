import { createClient } from '@supabase/supabase-js';

const supabaseUrl = import.meta.env.VITE_SUPABASE_URL as string;
const supabaseAnonKey = import.meta.env.VITE_SUPABASE_ANON_KEY as string;
const masterSupabaseUrl = (import.meta.env.VITE_MASTER_SUPABASE_URL as string | undefined) ?? supabaseUrl;
const masterSupabaseAnonKey = (import.meta.env.VITE_MASTER_SUPABASE_ANON_KEY as string | undefined) ?? supabaseAnonKey;

export const supabase = createClient(supabaseUrl, supabaseAnonKey);
export const masterSupabase = createClient(masterSupabaseUrl, masterSupabaseAnonKey);

export function generateStreetViewUrls(lat: number, lon: number): string[] {
  const functionBase = `${supabaseUrl}/functions/v1/streetview-image`;
  return [0, 90, 180, 270].map(
    (heading) => `${functionBase}?lat=${encodeURIComponent(lat)}&lon=${encodeURIComponent(lon)}&heading=${heading}`,
  );
}

export interface HomeEntry {
  id: string;
  date: string;
  content: string;
  county: string;
  state?: string;
  county_name?: string;
  image_url: string | null;
  image_url2: string | null;
  image_url3: string | null;
  listing_url: string | null;
  created_at: string;
  source?: string;
  latitude?: number | null;
  longitude?: number | null;
  formattedAddress?: string | null;
  isGoogleAddress?: boolean;
}

export interface LocationEntry {
  state: string;
  county_name: string;
  city: string;
}

export interface RankedLocation {
  state: string;
  county_name: string;
  city: string;
  listing_count: number;
}

export interface LocationFilter {
  state: string | null;
  county_name: string | null;
  city: string | null;
}

export async function fetchAllLocations(state?: string | null): Promise<LocationEntry[]> {
  const { data, error } = await supabase.rpc('get_all_locations', { p_state: state ?? null });
  if (error || !data) return [];
  return data as LocationEntry[];
}

export async function fetchRankedLocations(state?: string | null): Promise<RankedLocation[]> {
  const { data, error } = await supabase.rpc('get_ranked_locations', { p_state: state ?? null });
  if (error || !data) return [];
  return data as RankedLocation[];
}

export async function fetchHomes1StateCounts(): Promise<Record<string, number>> {
  const { data, error } = await supabase.rpc('get_ranked_locations');
  if (error || !data) return {};
  const ranked = data as RankedLocation[];
  const counts: Record<string, number> = {};
  for (const loc of ranked) {
    counts[loc.state] = (counts[loc.state] ?? 0) + loc.listing_count;
  }
  return counts;
}

export interface SearchResult {
  id: string;
  date: string | null;
  content: string;
  county: string;
  state: string;
  county_name: string;
  image_url: string | null;
  image_url2: string | null;
  image_url3: string | null;
  listing_url: string | null;
  created_at: string;
  source: string;
  latitude?: number | null;
  longitude?: number | null;
  distance?: number | null;
  formattedAddress?: string | null;
  isGoogleAddress?: boolean;
}

export function createAddressSearchResult(
  address: string,
  lat: number,
  lon: number,
  state: string | null,
): SearchResult {
  return {
    id: `google-${lat}-${lon}`,
    date: null,
    content: address,
    county: '',
    state: state ?? '',
    county_name: '',
    image_url: null,
    image_url2: null,
    image_url3: null,
    listing_url: null,
    created_at: new Date().toISOString(),
    source: 'google',
    latitude: lat,
    longitude: lon,
    formattedAddress: address,
    isGoogleAddress: true,
  };
}

export async function searchHomes(
  term: string,
  state?: string | null,
  limit = 12,
  lat?: number | null,
  lon?: number | null,
): Promise<SearchResult[]> {
  if (!term.trim()) return [];

  // Try the 5-param version first (supports proximity search via lat/lon)
  const { data: data5, error: error5 } = await supabase
    .rpc('search_homes', {
      p_term: term.trim(),
      p_state: state ?? null,
      p_limit: limit,
      p_lat: lat ?? null,
      p_lon: lon ?? null,
    });
  if (!error5 && data5) return data5 as SearchResult[];

  // Fallback to 3-param version (no lat/lon support)
  const { data: data3, error: error3 } = await supabase
    .rpc('search_homes', {
      p_term: term.trim(),
      p_state: state ?? null,
      p_limit: limit,
    });
  if (error3) throw new Error('Search is temporarily unavailable');
  if (!data3) return [];
  return data3 as SearchResult[];
}

export async function findNearestHome(
  state: string,
  lat: number,
  lon: number,
): Promise<SearchResult | null> {
  const { data, error } = await supabase
    .rpc('find_nearest_home', {
      p_state: state,
      p_lat: lat,
      p_lon: lon,
      p_limit: 1,
    })
    .maybeSingle();
  if (error || !data) return null;
  return data as SearchResult;
}

export async function fetchNeighborHome(
  state: string,
  countyName: string | null,
  city: string | null,
  currentOid: string | null,
  direction: number,
): Promise<HomeEntry | null> {
  const { data, error } = await supabase
    .rpc('get_neighbor_home', {
      p_state: state,
      p_county_name: countyName,
      p_city: city?.trim() || null,
      p_current_oid: currentOid,
      p_direction: direction,
    })
    .maybeSingle();
  if (error || !data) return null;
  return {
    ...data,
    date: (data as { date?: string }).date || getTodayFallback(),
  } as HomeEntry;
}

function getTodayFallback(): string {
  const d = new Date();
  const est = new Date(d.getTime() - d.getTimezoneOffset() * 60000);
  return est.toISOString().slice(0, 10);
}

export interface GeocodeResult {
  lat: number | null;
  lon: number | null;
  display_name: string | null;
}

export async function geocodeAddress(address: string): Promise<GeocodeResult | null> {
  const fnUrl = `${supabaseUrl}/functions/v1/geocode-address?q=${encodeURIComponent(address)}`;
  try {
    const resp = await fetch(fnUrl, {
      headers: { Authorization: `Bearer ${supabaseAnonKey}` },
    });
    if (!resp.ok) return null;
    const data = await resp.json() as GeocodeResult & { error?: string };
    if (data.error || data.lat == null || data.lon == null) return null;
    return { lat: data.lat, lon: data.lon, display_name: data.display_name };
  } catch {
    return null;
  }
}

export async function countHomesForLocation(location: LocationFilter): Promise<number> {
  const { data, error } = await supabase
    .rpc('count_homes_for_location', {
      p_state: location.state,
      p_county_name: location.county_name,
      p_city: location.city?.trim() || null,
    });
  if (error || !data) return 0;
  const rows = data as { source: string; total_count: number }[];
  return rows.reduce((sum, r) => sum + (r.total_count || 0), 0);
}

export async function fetchRandomHome(
  date: string,
  location: LocationFilter
): Promise<HomeEntry | null> {
  const { data, error } = await supabase
    .rpc('get_random_home', {
      p_date: date,
      p_state: location.state?.trim() ?? null,
      p_county_name: location.county_name?.trim() ?? null,
      p_city: location.city?.trim() || null,
    })
    .maybeSingle();

  if (data) {
    return {
      ...data,
      date: (data as { date?: string }).date || date,
    } as HomeEntry;
  }

  if (!error) return null;

  const stateTable = (location.state?.trim() ?? '').toUpperCase();
  if (!stateTable) return null;

  let fallbackQuery = supabase
    .from(stateTable)
    .select('id, number, street, city, source_county, postcode, latitude, longitude')
    .eq('source_county', location.county_name?.trim() ?? '');

  if (location.city?.trim()) {
    fallbackQuery = fallbackQuery.eq('city', location.city.trim());
  }

  const fallback = await fallbackQuery
    .not('latitude', 'is', null)
    .not('longitude', 'is', null)
    .limit(1)
    .maybeSingle();

  if (fallback.error || !fallback.data) return null;

  const row = fallback.data;
  const stateCode = stateTable;
  return {
    id: String(row.id),
    date,
    content: `${row.number ?? ''} ${row.street ?? ''}, ${row.city ?? ''}, ${stateCode} ${row.postcode ?? ''}`.trim(),
    county: row.city ?? '',
    state: stateCode,
    county_name: row.source_county ?? undefined,
    image_url: null,
    image_url2: null,
    image_url3: null,
    listing_url: null,
    created_at: new Date().toISOString(),
    source: stateTable,
    latitude: row.latitude,
    longitude: row.longitude,
  };
}

export async function fetchDailyStateFeature(
  date: string,
  location: LocationFilter,
): Promise<HomeEntry | null> {
  const { data, error } = await supabase
    .rpc('get_daily_state_feature', {
      p_date: date,
      p_state: location.state,
      p_county_name: location.county_name,
      p_city: location.city?.trim() || null,
    })
    .maybeSingle();

  if (error || !data) return null;
  return {
    ...data,
    date: (data as { date?: string }).date || date,
  } as HomeEntry;
}

export async function fetchTotalHomesCount(state?: string | null): Promise<number> {
  const { data, error } = await supabase.rpc('get_total_homes_count', { p_state: state ?? null });
  if (error || data === null) return 0;
  return data as number;
}

export interface StateListingUrl {
  state: string;
  state_full: string;
  listings: string;
  url: string;
  parsedCount: number;
  hasData: boolean;
}

function parseListingCount(raw: string): number {
  if (!raw) return 0;
  const cleaned = raw.trim().replace(/,/g, '');
  const n = parseInt(cleaned, 10);
  return isNaN(n) ? 0 : n;
}

export async function fetchStateListingUrls(): Promise<StateListingUrl[]> {
  const { data, error } = await masterSupabase
    .from('state_listing_urls')
    .select('state, state_full, listings, url')
    .order('state', { ascending: true });
  if (error || !data) return [];
  return (data as { state: string; state_full: string; listings: string; url: string }[]).map((row) => {
    const count = parseListingCount(row.listings);
    return {
      state: row.state.trim(),
      state_full: row.state_full.trim(),
      listings: row.listings.trim(),
      url: row.url.trim(),
      parsedCount: count,
      hasData: count > 0,
    };
  });
}
