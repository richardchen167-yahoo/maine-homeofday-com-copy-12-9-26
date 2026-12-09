import { useEffect, useState, useRef } from 'react';
import { Compass, BarChart3, MapPin, Sunrise, Sunset, Waves, Wind } from 'lucide-react';
import { HomeEntry } from '../lib/supabase';
import DemographicsPanel, { type DemographicsInfo, type CensusScope } from './DemographicsPanel';

interface PriceHistoryEntry {
  date: string;
  event: string;
  price: number | null;
  priceChangeRate: number | null;
}

interface PropertySales {
  zpid: string | null;
  address: string;
  zestimate: number | null;
  rent_zestimate: number | null;
  tax_assessed_value: number | null;
  last_sold_price: number | null;
  price_history: PriceHistoryEntry[];
  bedrooms: number | null;
  bathrooms: number | null;
  living_area: number | null;
  year_built: number | null;
  home_type: string | null;
  cached: boolean;
}

interface NearbyPlace {
  name: string;
  category: string;
  distance_m: number;
  icon: string;
  lat: number;
  lon: number;
  website: string | null;
}

interface WeatherInfo {
  temp: number;
  unit: string;
  description: string;
  icon: string;
  sunrise: string | null;
  sunset: string | null;
}

interface WikipediaInfo {
  title: string;
  extract: string;
  url: string;
  thumbnail: string | null;
}

interface SchoolInfo {
  level: 'Elementary' | 'Middle' | 'High';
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

interface AreaPublicData {
  flood: { zone: string; subtype: string | null } | null;
  schools: SchoolInfo[];
  crime: CrimeInfo | null;
  radon: { county: string; zone: string } | null;
  benchmarks?: SchoolBenchmarks;
}

interface CategoryConfig {
  query: string;
  category: string;
  icon: string;
}

const CATEGORY_CONFIG: CategoryConfig[] = [
  { query: 'school', category: 'Schools', icon: '\u{1F3EB}' },
  { query: 'gas station', category: 'Gas Stations', icon: '\u26FD' },
  { query: 'hospital', category: 'Health', icon: '\u{1F3E5}' },
  { query: 'supermarket', category: 'Grocery', icon: '\u{1F6D2}' },
  { query: 'restaurant', category: 'Restaurants', icon: '\u{1F37D}' },
  { query: 'park', category: 'Parks & Recreation', icon: '\u{1F3DE}' },
  { query: 'pharmacy', category: 'Pharmacy', icon: '\u{1F48A}' },
  { query: 'library', category: 'Library', icon: '\u{1F4DA}' },
  { query: 'bank', category: 'Bank', icon: '\u{1F3E6}' },
  { query: 'coffee shop', category: 'Coffee', icon: '\u2615' },
  { query: 'gym', category: 'Fitness', icon: '\u{1F3CB}' },
  { query: 'hotel', category: 'Hotels', icon: '\u{1F3E8}' },
];

const SEARCH_RADIUS_DEG = 0.08;
const RESULTS_PER_CATEGORY = 3;
const NOMINATIM_DELAY_MS = 1100;

function delay(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function haversine(lat1: number, lon1: number, lat2: number, lon2: number): number {
  const R = 6371000;
  const dLat = ((lat2 - lat1) * Math.PI) / 180;
  const dLon = ((lon2 - lon1) * Math.PI) / 180;
  const a =
    Math.sin(dLat / 2) ** 2 +
    Math.cos((lat1 * Math.PI) / 180) * Math.cos((lat2 * Math.PI) / 180) * Math.sin(dLon / 2) ** 2;
  return R * 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
}

async function fetchCategory(
  lat: number,
  lon: number,
  config: CategoryConfig,
): Promise<NearbyPlace[]> {
  const halfBox = SEARCH_RADIUS_DEG;
  const viewbox = `${lon - halfBox},${lat + halfBox},${lon + halfBox},${lat - halfBox}`;
  const url = `https://nominatim.openstreetmap.org/search?q=${encodeURIComponent(config.query)}&format=json&limit=${RESULTS_PER_CATEGORY}&viewbox=${encodeURIComponent(viewbox)}&bounded=1&addressdetails=0&countrycodes=us&extratags=1`;

  try {
    const res = await fetch(url, { headers: { Accept: 'application/json' } });
    if (!res.ok) return [];
    const items = await res.json() as Array<{ display_name?: string; lat?: string; lon?: string; extratags?: Record<string, string> }>;
    return items
      .filter((item) => item.lat && item.lon)
      .map((item) => {
        const placeLat = parseFloat(item.lat!);
        const placeLon = parseFloat(item.lon!);
        const name = (item.display_name ?? config.category).split(',')[0];
        const rawSite = item.extratags?.website ?? item.extratags?.url ?? item.extratags?.['contact:website'] ?? null;
        const website = rawSite ? (rawSite.startsWith('http') ? rawSite : `https://${rawSite}`) : null;
        return {
          name,
          category: config.category,
          distance_m: haversine(lat, lon, placeLat, placeLon),
          icon: config.icon,
          lat: placeLat,
          lon: placeLon,
          website,
        };
      })
      .sort((a, b) => a.distance_m - b.distance_m);
  } catch {
    return [];
  }
}

async function fetchWeather(lat: number, lon: number): Promise<WeatherInfo | null> {
  try {
    const url = `https://api.open-meteo.com/v1/forecast?latitude=${lat}&longitude=${lon}&current_weather=true&daily=sunrise,sunset&temperature_unit=fahrenheit&timezone=auto`;
    const res = await fetch(url);
    if (!res.ok) return null;
    const json = await res.json();
    const cw = json.current_weather;
    if (!cw) return null;

    const code = cw.weathercode ?? 0;
    const sunrise = Array.isArray(json.daily?.sunrise) ? json.daily.sunrise[0] : null;
    const sunset = Array.isArray(json.daily?.sunset) ? json.daily.sunset[0] : null;
    const formatTime = (value: unknown): string | null => {
      if (typeof value !== 'string') return null;
      const time = new Date(value);
      return Number.isNaN(time.getTime()) ? null : time.toLocaleTimeString('en-US', { hour: 'numeric', minute: '2-digit' });
    };
    return {
      temp: Math.round(cw.temperature),
      unit: '\u00B0F',
      description: weatherCodeToString(code),
      icon: weatherCodeToIcon(code),
      sunrise: formatTime(sunrise),
      sunset: formatTime(sunset),
    };
  } catch {
    return null;
  }
}

function weatherCodeToString(code: number): string {
  if (code === 0) return 'Clear sky';
  if (code <= 3) return 'Partly cloudy';
  if (code <= 48) return 'Foggy';
  if (code <= 67) return 'Rainy';
  if (code <= 77) return 'Snowy';
  if (code <= 82) return 'Showers';
  if (code <= 99) return 'Thunderstorm';
  return 'Unknown';
}

function weatherCodeToIcon(code: number): string {
  if (code === 0) return '\u2600\uFE0F';
  if (code <= 3) return '\u26C5';
  if (code <= 48) return '\u{1F32B}';
  if (code <= 67) return '\u{1F327}';
  if (code <= 77) return '\u{1F328}';
  if (code <= 82) return '\u{1F326}';
  if (code <= 99) return '\u26C8\uFE0F';
  return '\u{1F327}';
}

function formatDistance(m: number): string {
  if (m < 1000) return `${Math.round(m)} m`;
  return `${(m / 1609.34).toFixed(1)} mi`;
}

async function fetchDemographics(
  lat: number,
  lon: number,
  city: string | undefined,
  county: string | undefined,
  state: string | undefined,
): Promise<DemographicsInfo | null> {
  const supabaseUrl = import.meta.env.VITE_SUPABASE_URL as string;
  const anonKey = import.meta.env.VITE_SUPABASE_ANON_KEY as string;
  try {
    const response = await fetch(`${supabaseUrl}/functions/v1/area-demographics?lat=${encodeURIComponent(lat)}&lon=${encodeURIComponent(lon)}&city=${encodeURIComponent(city ?? '')}&county=${encodeURIComponent(county ?? '')}&state=${encodeURIComponent(state ?? '')}`, {
      headers: { Authorization: `Bearer ${anonKey}` },
    });
    if (!response.ok) return null;
    const data = await response.json() as DemographicsInfo & { error?: string };
    if (data.error || !('neighborhood' in data) || !('county' in data)) return null;
    return data;
  } catch {
    return null;
  }
}

async function fetchWikipedia(city: string, county: string | undefined, state: string | undefined): Promise<WikipediaInfo | null> {
  const supabaseUrl = import.meta.env.VITE_SUPABASE_URL as string;
  const anonKey = import.meta.env.VITE_SUPABASE_ANON_KEY as string;
  const candidates = [city, county].filter((value, index, values): value is string => Boolean(value?.trim()) && values.indexOf(value) === index);
  for (const candidate of candidates) {
    try {
      const response = await fetch(`${supabaseUrl}/functions/v1/wikipedia-summary?city=${encodeURIComponent(candidate)}&state=${encodeURIComponent(state ?? '')}`, {
        headers: { Authorization: `Bearer ${anonKey}` },
      });
      if (!response.ok) continue;
      const data = await response.json() as WikipediaInfo & { error?: string };
      if (!data.error && typeof data.title === 'string' && typeof data.extract === 'string') return data;
    } catch {
      continue;
    }
  }
  return null;
}

async function fetchAreaPublicData(lat: number, lon: number, city: string, county: string | undefined, state: string | undefined): Promise<AreaPublicData | null> {
  const supabaseUrl = import.meta.env.VITE_SUPABASE_URL as string;
  const anonKey = import.meta.env.VITE_SUPABASE_ANON_KEY as string;
  if (!state) return null;
  try {
    const response = await fetch(`${supabaseUrl}/functions/v1/area-public-data?lat=${encodeURIComponent(lat)}&lon=${encodeURIComponent(lon)}&city=${encodeURIComponent(city)}&county=${encodeURIComponent(county ?? '')}&state=${encodeURIComponent(state)}`, {
      headers: { Authorization: `Bearer ${anonKey}` },
    });
    if (!response.ok) return null;
    const data = await response.json() as AreaPublicData & { error?: string };
    if (data.error || !Array.isArray(data.schools)) return null;
    return data;
  } catch {
    return null;
  }
}

interface Props {
  entry: HomeEntry | null;
}

function cityFromAddress(address: string | undefined): string {
  const parts = (address ?? '').split(',').map((p) => p.trim()).filter(Boolean);
  if (parts.length > 0 && /^usa?$|^united states$/i.test(parts[parts.length - 1])) parts.pop();
  return parts.length >= 3 ? parts[parts.length - 2] : '';
}

type AreaTab = 'overview' | 'demographics' | 'nearby';

function formatCurrency(value: number | null): string {
  if (value == null) return 'N/A';
  if (value >= 1000000) return `${(value / 1000000).toFixed(2)}M`;
  if (value >= 1000) return `${Math.round(value / 1000)}K`;
  return `${value}`;
}

function formatAcsCurrency(value: number | null): string {
  if (value == null) return '';
  if (value >= 1000) return `${Math.round(value / 1000)}K`;
  return `${Math.round(value)}`;
}

function floodExplanation(zone: string): string {
  if (/^X$/i.test(zone)) return 'Area of minimal flood hazard';
  if (/^(A|AE|AH|AO|A1-A30)$/i.test(zone)) return 'High-risk area with a 1% annual chance of flooding';
  if (/^(V|VE|V1-V30)$/i.test(zone)) return 'Coastal high-risk area with flood and wave hazards';
  if (/^D$/i.test(zone)) return 'Area with possible flood hazards that have not been determined';
  return 'Flood hazard area classification from FEMA';
}

function formatDate(dateStr: string): string {
  try {
    const d = new Date(dateStr);
    return d.toLocaleDateString('en-US', { year: 'numeric', month: 'short', day: 'numeric' });
  } catch {
    return dateStr;
  }
}

async function fetchPropertySales(address: string): Promise<PropertySales | null> {
  try {
    const supabaseUrl = import.meta.env.VITE_SUPABASE_URL;
    const anonKey = import.meta.env.VITE_SUPABASE_ANON_KEY;
    if (!supabaseUrl || !anonKey) return null;
    const apiUrl = `${supabaseUrl}/functions/v1/property-sales?address=${encodeURIComponent(address)}`;
    const res = await fetch(apiUrl, {
      headers: {
        Authorization: `Bearer ${anonKey}`,
      },
    });
    if (!res.ok) return null;
    const data = await res.json() as PropertySales;
    if (!data || (data as unknown as Record<string, unknown>).error) return null;
    return data;
  } catch {
    return null;
  }
}

export default function AreaInfo({ entry }: Props) {
  const [weather, setWeather] = useState<WeatherInfo | null>(null);
  const [areaPublicData, setAreaPublicData] = useState<AreaPublicData | null>(null);
  const [nearby, setNearby] = useState<NearbyPlace[]>([]);
  const [currentCategory, setCurrentCategory] = useState<string | null>(null);
  const [currentIcon, setCurrentIcon] = useState<string>('');
  const [loadedCount, setLoadedCount] = useState(0);
  const [done, setDone] = useState(false);
  const [propertySales, setPropertySales] = useState<PropertySales | null>(null);
  const [salesLoading, setSalesLoading] = useState(false);
  const [demographics, setDemographics] = useState<DemographicsInfo | null>(null);
  const [demographicsLoading, setDemographicsLoading] = useState(false);
  const [wikipedia, setWikipedia] = useState<WikipediaInfo | null>(null);
  const [wikipediaLoading, setWikipediaLoading] = useState(false);
  const [activeTab, setActiveTab] = useState<AreaTab>('overview');
  const reqId = useRef(0);

  useEffect(() => {
    const lat = entry?.latitude;
    const lon = entry?.longitude;

    setWeather(null);
    setAreaPublicData(null);
    setNearby([]);
    setCurrentCategory(null);
    setCurrentIcon('');
    setLoadedCount(0);
    setDone(false);
    setPropertySales(null);
    setSalesLoading(false);
    setDemographics(null);
    setDemographicsLoading(false);
    setWikipedia(null);
    setWikipediaLoading(false);
    setActiveTab('overview');

    if (!entry || lat == null || lon == null) return;

    const currentEntry = entry;
    const id = ++reqId.current;
    const listingCity = currentEntry.county?.trim() || cityFromAddress(currentEntry.content) || currentEntry.county_name || '';

    setDemographicsLoading(true);
    fetchDemographics(lat, lon, listingCity, currentEntry.county_name, currentEntry.state).then((data) => {
      if (id !== reqId.current) return;
      setDemographics(data);
      setDemographicsLoading(false);
    });

    setWikipediaLoading(true);
    fetchWikipedia(listingCity, currentEntry.county_name, currentEntry.state).then((data) => {
      if (id !== reqId.current) return;
      setWikipedia(data);
      setWikipediaLoading(false);
    });

    const addressStr = currentEntry.content ?? '';
    if (addressStr) {
      setSalesLoading(true);
      fetchPropertySales(addressStr).then((sales) => {
        if (id !== reqId.current) return;
        setPropertySales(sales);
        setSalesLoading(false);
      });
    }

    fetchAreaPublicData(lat, lon, listingCity, currentEntry.county_name, currentEntry.state).then((data) => {
      if (id !== reqId.current) return;
      setAreaPublicData(data);
    });

    (async () => {
      const w = await fetchWeather(lat, lon);
      if (id !== reqId.current) return;
      setWeather(w);

      const all: NearbyPlace[] = [];
      for (let i = 0; i < CATEGORY_CONFIG.length; i++) {
        if (i > 0) await delay(NOMINATIM_DELAY_MS);
        if (id !== reqId.current) return;
        setCurrentCategory(CATEGORY_CONFIG[i].category);
        setCurrentIcon(CATEGORY_CONFIG[i].icon);
        const places = await fetchCategory(lat, lon, CATEGORY_CONFIG[i]);
        if (id !== reqId.current) return;
        all.push(...places);
        setNearby([...all]);
        setLoadedCount(i + 1);
      }
      if (id !== reqId.current) return;
      all.sort((a, b) => a.distance_m - b.distance_m);
      setNearby(all.slice(0, 40));
      setCurrentCategory(null);
      setDone(true);
    })();
  }, [entry?.id, entry?.latitude, entry?.longitude]);

  if (!entry?.latitude || !entry?.longitude) return null;

  const categoryGroups: Record<string, NearbyPlace[]> = {};
  for (const p of nearby) {
    if (!categoryGroups[p.category]) categoryGroups[p.category] = [];
    if (categoryGroups[p.category].length < 3) categoryGroups[p.category].push(p);
  }

  const isLoading = !done;
  const city = entry.county || cityFromAddress(entry.content);
  const tractMedian = demographics?.neighborhood?.medianHomeValue ?? null;
  const countyMedian = demographics?.county?.medianHomeValue ?? null;
  const rawCountyLabel = entry.county_name || demographics?.county?.name?.replace(/ County.*$/i, '') || '';
  const countyLabel = rawCountyLabel ? (/\s+County$/i.test(rawCountyLabel) ? rawCountyLabel : `${rawCountyLabel} County`) : 'County';

  return (
    <div style={{ marginTop: '16px', borderTop: '1px solid #f0e6d4', paddingTop: '14px' }}>
      <div style={{ display: 'flex', alignItems: 'center', flexWrap: 'wrap', gap: '6px', marginBottom: '10px' }}>
        <p style={{ margin: '0 8px 0 0', fontSize: 13, fontWeight: 700, color: '#78350f' }}>Area Information</p>
        {city && (
          <span style={{ display: 'inline-flex', alignItems: 'center', gap: '5px', background: '#fffaf3', border: '1px solid #fcd34d', borderRadius: '8px', padding: '5px 9px', fontSize: 11, fontWeight: 700, color: '#92400e' }}>
            <MapPin size={13} /> {city}
          </span>
        )}
        {weather && (
          <span style={{ display: 'inline-flex', alignItems: 'center', gap: '5px', background: '#e0f2fe', border: '1px solid #bae6fd', borderRadius: '8px', padding: '5px 9px', fontSize: 11, fontWeight: 700, color: '#0c4a6e' }}>
            <span>{weather.icon}</span>{weather.temp}{weather.unit} · {weather.description}
          </span>
        )}
        {weather?.sunrise && (
          <span style={{ display: 'inline-flex', alignItems: 'center', gap: '5px', background: '#fff7ed', border: '1px solid #fed7aa', borderRadius: '8px', padding: '5px 9px', fontSize: 11, fontWeight: 700, color: '#9a3412' }}>
            <Sunrise size={13} /> Sunrise {weather.sunrise}
          </span>
        )}
        {weather?.sunset && (
          <span style={{ display: 'inline-flex', alignItems: 'center', gap: '5px', background: '#fff7ed', border: '1px solid #fed7aa', borderRadius: '8px', padding: '5px 9px', fontSize: 11, fontWeight: 700, color: '#9a3412' }}>
            <Sunset size={13} /> Sunset {weather.sunset}
          </span>
        )}
      </div>

      <div role="tablist" aria-label="Area information" style={{
        display: 'grid', gridTemplateColumns: 'repeat(3, 1fr)', gap: '4px',
        padding: '4px', marginBottom: '14px', border: '1px solid #f0e6d4',
        borderRadius: '10px', background: '#fffdf9',
      }}>
        {([
          ['overview', 'Overview', Compass],
          ['demographics', 'Demographics', BarChart3],
          ['nearby', 'Nearby', MapPin],
        ] as const).map(([tab, label, Icon]) => (
          <button
            key={tab}
            type="button"
            role="tab"
            aria-selected={activeTab === tab}
            onClick={() => setActiveTab(tab)}
            style={{
              display: 'inline-flex', alignItems: 'center', justifyContent: 'center', gap: '6px',
              border: 0, borderRadius: '8px', padding: '8px 6px', cursor: 'pointer',
              background: activeTab === tab ? '#92400e' : 'transparent',
              color: activeTab === tab ? '#fff' : '#57534e',
              fontSize: '11px', fontWeight: 700, transition: 'background 160ms ease, color 160ms ease',
            }}
          >
            <Icon size={13} strokeWidth={2.2} />
            {label}
            {tab === 'nearby' && nearby.length > 0 && (
              <span style={{
                minWidth: 16, padding: '0 5px', borderRadius: '999px', fontSize: 9, lineHeight: '16px',
                background: activeTab === tab ? 'rgba(255,255,255,0.25)' : '#fef3c7',
                color: activeTab === tab ? '#fff' : '#92400e',
              }}>
                {nearby.length}
              </span>
            )}
          </button>
        ))}
      </div>

      {activeTab === 'overview' && (
        <div role="tabpanel" aria-label="Overview">
      {(wikipedia || wikipediaLoading) && (
        <div style={{
          background: '#fff', border: '1px solid #f0e6d4', borderRadius: '10px',
          padding: '14px', marginBottom: '10px', overflow: 'hidden',
        }}>
          {wikipediaLoading && !wikipedia && (
            <p style={{ margin: 0, fontSize: 12, color: '#78716c', fontStyle: 'italic' }}>{'\u23F3'} Loading Wikipedia summary...</p>
          )}
          {wikipedia && (
            <div style={{ display: 'flex', gap: '12px', alignItems: 'flex-start' }}>
              {wikipedia.thumbnail && (
                <img
                  src={wikipedia.thumbnail}
                  alt={wikipedia.title}
                  style={{ width: 96, height: 96, objectFit: 'cover', borderRadius: '8px', flexShrink: 0, border: '1px solid #f0e6d4' }}
                />
              )}
              <div style={{ minWidth: 0 }}>
                <p style={{ margin: '0 0 6px', fontSize: 13, fontWeight: 800, color: '#44403c' }}>{wikipedia.title}</p>
                <p style={{ margin: '0 0 6px', fontSize: 12, lineHeight: 1.55, color: '#57534e' }}>
                  {wikipedia.extract.length > 360 ? wikipedia.extract.slice(0, 357) + '…' : wikipedia.extract}
                </p>
                <a
                  href={wikipedia.url}
                  target="_blank"
                  rel="noopener noreferrer"
                  style={{ fontSize: 11, color: '#2563eb', textDecoration: 'none', fontWeight: 600 }}
                  onMouseEnter={(e) => { e.currentTarget.style.textDecoration = 'underline'; }}
                  onMouseLeave={(e) => { e.currentTarget.style.textDecoration = 'none'; }}
                >
                  Read more on Wikipedia
                </a>
              </div>
            </div>
          )}
        </div>
      )}

      {(tractMedian != null || countyMedian != null) && (
        <div style={{ display: 'grid', gridTemplateColumns: 'repeat(2, minmax(0, 1fr))', gap: '10px', marginBottom: '10px' }}>
          <div style={{ background: '#ecfdf5', border: '1px solid #a7f3d0', borderRadius: '10px', padding: '12px' }}>
            <p style={{ margin: '0 0 2px', fontSize: 10, fontWeight: 800, letterSpacing: '0.04em', textTransform: 'uppercase', color: '#047857' }}>Median Home Value</p>
            <p style={{ margin: '0 0 6px', fontSize: 11, fontWeight: 600, color: '#047857' }}>Neighborhood (Census Tract)</p>
            <p style={{ margin: 0, fontSize: 22, lineHeight: 1.2, fontWeight: 800, color: '#065f46' }}>
              {tractMedian != null ? `${formatAcsCurrency(tractMedian)}` : '—'}
            </p>
            {tractMedian != null && countyMedian != null && countyMedian !== 0 && (
              <span style={{ display: 'inline-block', marginTop: '7px', borderRadius: '999px', padding: '3px 8px', background: '#d1fae5', color: '#065f46', fontSize: 10, fontWeight: 800 }}>
                {formatDifference(tractMedian, countyMedian)}
              </span>
            )}
          </div>
          <div style={{ background: '#eff8ff', border: '1px solid #bfdbfe', borderRadius: '10px', padding: '12px' }}>
            <p style={{ margin: '0 0 2px', fontSize: 10, fontWeight: 800, letterSpacing: '0.04em', textTransform: 'uppercase', color: '#1d4ed8' }}>County Median</p>
            <p style={{ margin: '0 0 6px', fontSize: 11, fontWeight: 600, color: '#1d4ed8' }}>{countyLabel}</p>
            <p style={{ margin: 0, fontSize: 22, lineHeight: 1.2, fontWeight: 800, color: '#1e3a8a' }}>
              {countyMedian != null ? `${formatAcsCurrency(countyMedian)}` : '—'}
            </p>
            {demographics?.city?.medianHomeValue != null && city && (
              <span style={{ display: 'inline-block', marginTop: '7px', borderRadius: '999px', padding: '3px 8px', background: '#dbeafe', color: '#1e3a8a', fontSize: 10, fontWeight: 800 }}>
                {city}: ${formatAcsCurrency(demographics.city.medianHomeValue)}
              </span>
            )}
          </div>
        </div>
      )}

      {areaPublicData?.flood && (
        <div style={{ display: 'flex', flexWrap: 'wrap', gap: '6px', marginBottom: '6px' }}>
          <span style={{ display: 'inline-flex', alignItems: 'center', gap: '5px', background: '#ecfeff', border: '1px solid #99f6e4', borderRadius: '8px', padding: '5px 9px', fontSize: 11, fontWeight: 700, color: '#115e59' }}>
            <Waves size={13} /> FEMA Flood Zone {areaPublicData.flood.zone}
          </span>
        </div>
      )}

      {areaPublicData?.flood && (
        <p style={{ margin: '0 0 10px', fontSize: 11, color: '#57534e' }}>
          <strong style={{ color: '#115e59' }}>Flood zone {areaPublicData.flood.zone}:</strong> {floodExplanation(areaPublicData.flood.zone)}.
        </p>
      )}

      {areaPublicData?.radon && (
        <div style={{ background: '#fff', border: '1px solid #f0e6d4', borderRadius: '10px', padding: '12px', marginBottom: '10px' }}>
          <div style={{ display: 'flex', alignItems: 'center', gap: '7px', marginBottom: '5px' }}>
            <Wind size={15} color="#0f766e" />
            <span style={{ fontSize: 12, fontWeight: 800, color: '#44403c' }}>Radon</span>
            <span style={{ marginLeft: 'auto', fontSize: 9, color: '#78716c' }}>Source: EPA Map of Radon Zones</span>
          </div>
          <p style={{ margin: 0, fontSize: 11, color: '#44403c' }}>
            {areaPublicData.radon.county}: <strong style={{ color: '#0f766e' }}>Zone {areaPublicData.radon.zone}</strong> — {areaPublicData.radon.zone === '1' ? 'highest potential' : areaPublicData.radon.zone === '2' ? 'moderate potential' : 'lowest potential'}.
          </p>
          <p style={{ margin: '5px 0 0', fontSize: 10, lineHeight: 1.5, color: '#78716c' }}>Radon can occur in every zone, so EPA recommends testing every home.</p>
        </div>
      )}

      {(propertySales || salesLoading) && (
        <div style={{
          background: '#f0f7ff', borderRadius: '8px', padding: '10px 12px',
          border: '1px solid #c5d9e8', marginBottom: '10px',
        }}>
          <p style={{ fontSize: 11, fontWeight: 700, color: '#1e40af', marginBottom: '6px' }}>
            {'\u{1F3E1}'} Property Valuation & Sales History
          </p>

          {salesLoading && !propertySales && (
            <p style={{ fontSize: 12, color: '#64748b', fontStyle: 'italic' }}>
              {'\u23F3'} Loading property data...
            </p>
          )}

          {propertySales && (
            <>
              <div style={{ display: 'flex', flexWrap: 'wrap', gap: '8px', marginBottom: '8px' }}>
                {propertySales.zestimate != null && (
                  <div style={{ background: '#fff', borderRadius: '6px', padding: '4px 8px', border: '1px solid #dbeafe' }}>
                    <span style={{ fontSize: 10, color: '#64748b' }}>Zestimate </span>
                    <span style={{ fontSize: 12, fontWeight: 700, color: '#1e40af' }}>{formatCurrency(propertySales.zestimate)}</span>
                  </div>
                )}
                {propertySales.last_sold_price != null && (
                  <div style={{ background: '#fff', borderRadius: '6px', padding: '4px 8px', border: '1px solid #dbeafe' }}>
                    <span style={{ fontSize: 10, color: '#64748b' }}>Last Sold </span>
                    <span style={{ fontSize: 12, fontWeight: 700, color: '#1e40af' }}>{formatCurrency(propertySales.last_sold_price)}</span>
                  </div>
                )}
                {propertySales.tax_assessed_value != null && (
                  <div style={{ background: '#fff', borderRadius: '6px', padding: '4px 8px', border: '1px solid #dbeafe' }}>
                    <span style={{ fontSize: 10, color: '#64748b' }}>Assessed </span>
                    <span style={{ fontSize: 12, fontWeight: 700, color: '#1e40af' }}>{formatCurrency(propertySales.tax_assessed_value)}</span>
                  </div>
                )}
                {propertySales.rent_zestimate != null && (
                  <div style={{ background: '#fff', borderRadius: '6px', padding: '4px 8px', border: '1px solid #dbeafe' }}>
                    <span style={{ fontSize: 10, color: '#64748b' }}>Rent Est. </span>
                    <span style={{ fontSize: 12, fontWeight: 700, color: '#1e40af' }}>{formatCurrency(propertySales.rent_zestimate)}/mo</span>
                  </div>
                )}
              </div>

              {(propertySales.bedrooms != null || propertySales.bathrooms != null || propertySales.living_area != null || propertySales.year_built != null) && (
                <div style={{ display: 'flex', flexWrap: 'wrap', gap: '6px', marginBottom: '8px', fontSize: 11, color: '#475569' }}>
                  {propertySales.bedrooms != null && <span>{propertySales.bedrooms} bd</span>}
                  {propertySales.bathrooms != null && <span>{propertySales.bathrooms} ba</span>}
                  {propertySales.living_area != null && <span>{propertySales.living_area.toLocaleString()} sqft</span>}
                  {propertySales.year_built != null && <span>Built {propertySales.year_built}</span>}
                  {propertySales.home_type && <span>{propertySales.home_type}</span>}
                </div>
              )}

              {propertySales.price_history.length > 0 && (
                <div style={{ marginTop: '4px' }}>
                  <p style={{ fontSize: 10, fontWeight: 600, color: '#64748b', marginBottom: '4px' }}>Price History</p>
                  {propertySales.price_history.slice(0, 8).map((h, i) => (
                    <div key={i} style={{
                      display: 'flex', justifyContent: 'space-between', alignItems: 'center',
                      padding: '2px 0', fontSize: 11, color: '#44403c',
                    }}>
                      <span style={{ overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                        {h.event}
                      </span>
                      <span style={{ display: 'flex', gap: '8px', flexShrink: 0, marginLeft: '8px' }}>
                        <span style={{ color: '#64748b' }}>{formatDate(h.date)}</span>
                        {h.price != null && (
                          <span style={{ fontWeight: 600, color: '#1e40af' }}>{formatCurrency(h.price)}</span>
                        )}
                      </span>
                    </div>
                  ))}
                </div>
              )}

              <p style={{ fontSize: 9, color: '#94a3b8', marginTop: '6px' }}>
                Data from Zillow via ZillAPI{propertySales.cached ? ' (cached)' : ''}
              </p>
            </>
          )}
        </div>
      )}

        </div>
      )}

      {activeTab === 'demographics' && (
        <div role="tabpanel" aria-label="Demographics">
          <DemographicsPanel data={demographics} publicData={areaPublicData} loading={demographicsLoading} />
        </div>
      )}

      {activeTab === 'nearby' && (
        <div role="tabpanel" aria-label="Nearby">
      {done && nearby.length > 0 && (
        <p style={{ fontSize: 11, fontWeight: 700, color: '#78350f', margin: '0 0 8px' }}>
          {nearby.length} nearby places across {Object.keys(categoryGroups).length} categories
        </p>
      )}
      {Object.keys(categoryGroups).length > 0 && (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '8px' }}>
          {Object.entries(categoryGroups).map(([cat, places]) => (
            <div key={cat} style={{
              background: '#fdf8f2', borderRadius: '8px', padding: '8px 10px',
              border: '1px solid #f0e6d4',
            }}>
              <p style={{ fontSize: 11, fontWeight: 700, color: '#78350f', marginBottom: '4px' }}>
                {places[0].icon} {cat}
              </p>
              {places.map((p, i) => (
                <div key={i} style={{
                  fontSize: 12, color: '#44403c', display: 'flex',
                  justifyContent: 'space-between', alignItems: 'center',
                  padding: '2px 0',
                }}>
                  <span style={{ display: 'flex', alignItems: 'center', gap: '6px', overflow: 'hidden', minWidth: 0 }}>
                    {p.website ? (
                      <a
                        href={p.website}
                        target="_blank"
                        rel="noopener noreferrer"
                        style={{
                          overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap',
                          maxWidth: '160px', color: '#2563eb', textDecoration: 'none',
                          fontWeight: 500,
                        }}
                        onMouseEnter={(e) => { e.currentTarget.style.textDecoration = 'underline'; }}
                        onMouseLeave={(e) => { e.currentTarget.style.textDecoration = 'none'; }}
                        title={`Visit ${p.name} website`}
                      >
                        {p.name}
                      </a>
                    ) : (
                      <span style={{
                        overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap',
                        maxWidth: '160px',
                      }} title={p.name}>
                        {p.name}
                      </span>
                    )}
                    <a
                      href={`https://www.google.com/maps/search/?api=1&query=${p.lat},${p.lon}`}
                      target="_blank"
                      rel="noopener noreferrer"
                      style={{
                        color: '#16a34a', textDecoration: 'none', fontSize: 11,
                        fontWeight: 600, flexShrink: 0,
                      }}
                      onMouseEnter={(e) => { e.currentTarget.style.textDecoration = 'underline'; }}
                      onMouseLeave={(e) => { e.currentTarget.style.textDecoration = 'none'; }}
                      title={`Open ${p.name} in Google Maps`}
                    >
                      Map
                    </a>
                  </span>
                  <span style={{ fontSize: 11, color: '#a16207', fontWeight: 600, flexShrink: 0, marginLeft: '8px' }}>
                    {formatDistance(p.distance_m)}
                  </span>
                </div>
              ))}
            </div>
          ))}
        </div>
      )}

      {isLoading && currentCategory && (
        <div style={{
          display: 'flex', alignItems: 'center', gap: '8px',
          padding: '8px 10px', background: '#fef3c7', borderRadius: '8px',
          border: '1px solid #f0e6d4', marginBottom: '8px',
        }}>
          <span style={{ fontSize: 14 }}>{'\u23F3'}</span>
          <span style={{ fontSize: 12, fontWeight: 600, color: '#78350f' }}>
            Retrieving {currentIcon} {currentCategory} info...
          </span>
          <span style={{ fontSize: 11, color: '#a16207', marginLeft: 'auto' }}>
            ({loadedCount}/{CATEGORY_CONFIG.length})
          </span>
        </div>
      )}

      {done && nearby.length === 0 && !weather && (
        <p style={{ fontSize: 12, color: '#b91c1c', fontStyle: 'italic' }}>
          Unable to load area data
        </p>
      )}

      {done && nearby.length === 0 && weather && (
        <p style={{ fontSize: 12, color: '#a16207', fontStyle: 'italic' }}>
          No nearby amenities found within 5 miles.
        </p>
      )}

      <p style={{ fontSize: 10, color: '#a8a29e', marginTop: '8px', textAlign: 'center' }}>
        Data from OpenStreetMap, Open-Meteo. Distances are approximate.
      </p>
        </div>
      )}
    </div>
  );
}

function formatDifference(value: number, countyValue: number): string {
  const difference = Math.round(((value - countyValue) / countyValue) * 100);
  return `${difference >= 0 ? '↑' : '↓'} ${Math.abs(difference)}% vs county`;
}
