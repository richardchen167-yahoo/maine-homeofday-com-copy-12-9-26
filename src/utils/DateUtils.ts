export function getTodayEST(): string {
  const now = new Date();
  const estStr = now.toLocaleString('en-US', { timeZone: 'America/New_York' });
  const estDate = new Date(estStr);
  const y = estDate.getFullYear();
  const m = String(estDate.getMonth() + 1).padStart(2, '0');
  const d = String(estDate.getDate()).padStart(2, '0');
  return `${y}-${m}-${d}`;
}

export function formatDateDisplay(dateStr: string): string {
  const [y, mo, d] = dateStr.split('-').map(Number);
  const date = new Date(y, mo - 1, d);
  return date.toLocaleDateString('en-US', {
    weekday: 'long',
    year: 'numeric',
    month: 'long',
    day: 'numeric',
  });
}

export function formatDateShort(dateStr: string): string {
  return formatDateMobile(dateStr);
}

export function formatDateMobile(dateStr: string): string {
  const [y, mo, d] = dateStr.split('-').map(Number);
  return `${String(mo).padStart(2, '0')}/${String(d).padStart(2, '0')}/${String(y).slice(2)}`;
}

export function addDays(dateStr: string, days: number): string {
  const [y, mo, d] = dateStr.split('-').map(Number);
  const date = new Date(y, mo - 1, d);
  date.setDate(date.getDate() + days);
  return `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}-${String(date.getDate()).padStart(2, '0')}`;
}

export function getTimeUntilMidnightEST(): { h: number; m: number; s: number } {
  const now = new Date();
  const estNow = new Date(now.toLocaleString('en-US', { timeZone: 'America/New_York' }));
  const midnight = new Date(estNow);
  midnight.setDate(midnight.getDate() + 1);
  midnight.setHours(0, 0, 0, 0);
  const diff = midnight.getTime() - estNow.getTime();
  return {
    h: Math.floor(diff / 3_600_000),
    m: Math.floor((diff % 3_600_000) / 60_000),
    s: Math.floor((diff % 60_000) / 1_000),
  };
}

export function isDateOnOrBeforeToday(dateStr: string): boolean {
  return dateStr <= getTodayEST();
}

/** Case/space/special-char tolerant subcategory match */
export function normalizeSubcat(s: string): string {
  return s.toLowerCase().replace(/[^a-z0-9]/g, '');
}

const CITY_STATE: Record<string, string> = {
  'Chicago': 'IL',
  'San Francisco': 'CA',
  'New York': 'NY',
  'Philadelphia': 'PA',
  'Los Angeles': 'CA',
  'Phoenix': 'AZ',
  'Seattle': 'WA',
  'Detroit': 'MI',
  'St. Paul': 'MN',
  'Norfolk': 'VA',
  'Hartford': 'CT',
  'New Haven': 'CT',
  'Bridgeport': 'CT',
  'Stamford': 'CT',
  'Waterbury': 'CT',
  'Norwalk': 'CT',
  'Danbury': 'CT',
  'New London': 'CT',
  'Middletown': 'CT',
  'Meriden': 'CT',
  'Bristol': 'CT',
  'Anchorage': 'AK',
  'Girdwood': 'AK',
  'Indian': 'AK',
  'PROVO': 'UT',
  'EAGLE MOUNTAIN': 'UT',
  'SARATOGA SPRINGS': 'UT',
  'CEDAR CITY': 'UT',
  'LEHI': 'UT',
  'OREM': 'UT',
  'PAYSON': 'UT',
  'SANTAQUIN CITY (UTAH CO)': 'UT',
  'SPANISH FORK': 'UT',
};

export function registerCityState(city: string, state: string) {
  CITY_STATE[city] = state;
}

export function cityWithState(city: string, state?: string, countyName?: string): string {
  const label = city.toLowerCase() === 'unincorporated' && countyName ? countyName : city;
  const st = state ?? CITY_STATE[city];
  return st ? `${label}, ${st}` : label;
}

export function getStateForCity(city: string): string {
  return CITY_STATE[city] ?? '';
}

export function getStatesFromCities(cities: string[]): string[] {
  const seen = new Set<string>();
  const states: string[] = [];
  for (const city of cities) {
    const st = CITY_STATE[city] || 'Other';
    if (!seen.has(st)) {
      seen.add(st);
      states.push(st);
    }
  }
  return states;
}
