import { createClient } from '@supabase/supabase-js';

export const supabaseUrl = import.meta.env.VITE_SUPABASE_URL as string;
export const supabaseAnonKey = import.meta.env.VITE_SUPABASE_ANON_KEY as string;
const masterSupabaseUrl = (import.meta.env.VITE_MASTER_SUPABASE_URL as string | undefined) ?? supabaseUrl;
const masterSupabaseAnonKey = (import.meta.env.VITE_MASTER_SUPABASE_ANON_KEY as string | undefined) ?? supabaseAnonKey;

export const supabase = createClient(supabaseUrl, supabaseAnonKey);export const masterSupabase = createClient(masterSupabaseUrl, masterSupabaseAnonKey);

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
  number?: string | number | null;
  street?: string | null;
  unit?: string | null;
  postcode?: string | number | null;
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

interface StateListingRow {
  id: number | string;
  date: string | null;
  number: string | number | null;
  street: string | null;
  unit: string | null;
  city: string | null;
  source_county: string | null;
  postcode: string | number | null;
  latitude: number | null;
  longitude: number | null;
}

async function fetchStateListingRow(
  stateTable: string,
  date: string,
  countyName: string,
  city: string | null,
  currentOid: string | null,
  direction: number | null,
): Promise<StateListingRow | null> {
  let query = supabase
    .from(stateTable)
    .select('id, date, number, street, unit, city, source_county, postcode, latitude, longitude')
    .eq('date', date)
    .eq('source_county', countyName)
    .not('latitude', 'is', null)
    .not('longitude', 'is', null);

  if (city) query = query.eq('city', city);
  if (currentOid && direction !== null) {
    query = direction >= 0
      ? query.gt('id', currentOid).order('id', { ascending: true })
      : query.lt('id', currentOid).order('id', { ascending: false });
  } else {
    query = query.order('id', { ascending: true });
  }

  const { data, error } = await query.limit(1).maybeSingle();
  if (error || !data) return null;
  return data as StateListingRow;
}

function composeListingAddress(row: Pick<StateListingRow, 'number' | 'street' | 'unit' | 'city' | 'postcode'>, state: string): string {
  const streetLine = [row.number, row.street, row.unit ? `Unit ${row.unit}` : null]
    .map((part) => String(part ?? '').trim())
    .filter(Boolean)
    .join(' ');
  return [streetLine, row.city, state, row.postcode]
    .map((part) => String(part ?? '').trim())
    .filter(Boolean)
    .join(', ');
}

function stateListingToHome(row: StateListingRow, state: string, date: string, fallbackCity: string | null = null): HomeEntry {
  const city = row.city?.trim() || fallbackCity?.trim() || null;
  return {
    id: String(row.id),
    date: row.date || date,
    content: composeListingAddress({ ...row, city }, state),
    county: city ?? '',
    state,
    county_name: row.source_county ?? undefined,
    image_url: null,
    image_url2: null,
    image_url3: null,
    listing_url: null,
    created_at: new Date().toISOString(),
    source: state,
    number: row.number,
    street: row.street,
    unit: row.unit,
    postcode: row.postcode,
    latitude: row.latitude,
    longitude: row.longitude,
  };
}

export interface UndatedHomeResult {
  home: HomeEntry;
  totalCount: number;
  cityScope: string | null;
}

export async function fetchUndatedHome(
  date: string,
  state: string,
  countyName: string | null,
  city: string | null,
  offset: number,
  allowCountyFallback = false,
): Promise<UndatedHomeResult | null> {
  const requestedCity = city?.trim() || null;
  const { data, error } = await supabase.rpc('get_undated_home', {
    p_date: date,
    p_state: state.trim().toUpperCase(),
    p_county_name: countyName?.trim() ?? null,
    p_city: requestedCity,
    p_offset: Math.max(0, offset),
  }).maybeSingle();

  if (error) console.warn('get_undated_home failed:', error.message);

  if (!error && data) {
    const row = data as StateListingRow & { total_count: number };
    return {
      home: stateListingToHome(row, state.trim().toUpperCase(), date, requestedCity),
      totalCount: Number(row.total_count ?? 0),
      cityScope: requestedCity,
    };
  }

  if (!allowCountyFallback || !requestedCity) return null;
  const fallback = await supabase.rpc('get_undated_home', {
    p_date: date,
    p_state: state.trim().toUpperCase(),
    p_county_name: countyName?.trim() ?? null,
    p_city: null,
    p_offset: Math.max(0, offset),
  }).maybeSingle();
  if (fallback.error) console.warn('get_undated_home county fallback failed:', fallback.error.message);
  if (fallback.error || !fallback.data) return null;

  const row = fallback.data as StateListingRow & { total_count: number };
  return {
    home: stateListingToHome(row, state.trim().toUpperCase(), date, requestedCity),
    totalCount: Number(row.total_count ?? 0),
    cityScope: null,
  };
}

export async function fetchNeighborHome(
  date: string,
  state: string,
  countyName: string | null,
  city: string | null,
  currentOid: string | null,
  direction: number,
): Promise<HomeEntry | null> {
  const stateTable = state.trim().toUpperCase();
  const county = countyName?.trim();
  if (!stateTable || !county) return null;

  const requestedCity = city?.trim() || null;
  const row = await fetchStateListingRow(stateTable, date, county, requestedCity, currentOid, direction)
    ?? (requestedCity
      ? await fetchStateListingRow(stateTable, date, county, null, currentOid, direction)
      : null);

  return row ? stateListingToHome(row, stateTable, date, requestedCity) : null;
}

export interface GeocodeResult {
  lat: number | null;
  lon: number | null;
  display_name: string | null;
}

export async function reverseGeocodeZip(lat: number, lon: number): Promise<string | null> {
  if (!Number.isFinite(lat) || !Number.isFinite(lon)) return null;
  const fnUrl = `${supabaseUrl}/functions/v1/geocode-address?lat=${lat}&lon=${lon}`;
  try {
    const resp = await fetch(fnUrl, {
      headers: { Authorization: `Bearer ${supabaseAnonKey}` },
    });
    if (!resp.ok) return null;
    const data = await resp.json() as { postcode?: string | null; error?: string };
    if (data.error || !data.postcode) return null;
    return String(data.postcode).trim() || null;
  } catch {
    return null;
  }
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
  location: LocationFilter,
): Promise<HomeEntry | null> {
  const stateTable = (location.state?.trim() ?? '').toUpperCase();
  const county = location.county_name?.trim();
  if (!stateTable || !county) return null;

  const requestedCity = location.city?.trim() || null;
  const row = await fetchStateListingRow(stateTable, date, county, requestedCity, null, null)
    ?? (requestedCity
      ? await fetchStateListingRow(stateTable, date, county, null, null, null)
      : null);

  return row ? stateListingToHome(row, stateTable, date, requestedCity) : null;
}

export async function fetchAlternativeDatedHome(
  date: string,
  state: string,
  countyName: string | null,
  city: string | null,
  currentId: string,
): Promise<HomeEntry | null> {
  const stateTable = state.trim().toUpperCase();
  const county = countyName?.trim() || '';
  if (!stateTable || !county) return null;

  const requestedCity = city?.trim() || null;

  async function findAlternative(cityScope: string | null): Promise<HomeEntry | null> {
    const next = await fetchStateListingRow(stateTable, date, county, cityScope, currentId, 1);
    if (next && String(next.id) !== currentId) {
      return stateListingToHome(next, stateTable, date, requestedCity);
    }

    const first = await fetchStateListingRow(stateTable, date, county, cityScope, null, null);
    if (!first || String(first.id) === currentId) return null;
    return stateListingToHome(first, stateTable, date, requestedCity);
  }

  return await findAlternative(requestedCity) ?? (requestedCity ? await findAlternative(null) : null);
}

function addFeatureCity(content: string, state: string, city: string | null): string {
  const parts = content.split(',').map((part) => part.trim()).filter(Boolean);
  if (!city || parts.some((part) => part.toLowerCase() === city.toLowerCase())) return parts.join(', ');
  const stateIndex = parts.findIndex((part) => part.toUpperCase() === state.toUpperCase() || part.toUpperCase().startsWith(`${state.toUpperCase()} `));
  if (stateIndex >= 0) parts.splice(stateIndex, 0, city);
  else parts.push(city);
  return parts.join(', ');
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
  const feature = data as HomeEntry;
  const city = location.city?.trim() || feature.county?.trim() || null;
  return {
    ...feature,
    content: addFeatureCity(feature.content, location.state ?? feature.state ?? '', city),
    county: city ?? feature.county,
    date: feature.date || date,
  };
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
