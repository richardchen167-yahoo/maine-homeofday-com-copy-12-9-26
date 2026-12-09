import { masterSupabase, supabase } from '../lib/supabase';

const GOOGLE_MAPS_API_KEY = 'AIzaSyCCYZic5qFuTMPsJgPLaB3_To7IO3na4GQ';
const SUPABASE_URL = import.meta.env.VITE_SUPABASE_URL as string;
const SUPABASE_ANON_KEY = import.meta.env.VITE_SUPABASE_ANON_KEY as string;

export interface StateResolution {
  state: string | null;
  url: string | null;
  redirectTo?: string;
}

export interface StateListingUrl {
  state: string;
  url: string;
}

let stateUrlCache: StateListingUrl[] | null = null;

async function fetchStateUrls(): Promise<StateListingUrl[]> {
  if (stateUrlCache) return stateUrlCache;
  const { data, error } = await masterSupabase
    .from('state_listing_urls')
    .select('state, url');
  if (error || !data) return [];
  stateUrlCache = (data as { state: string; url: string }[]).map((row) => ({
    state: row.state.trim(),
    url: row.url.trim(),
  }));
  return stateUrlCache;
}

function findStateUrl(stateCode: string, urls: StateListingUrl[]): string | null {
  const match = urls.find((u) => u.state === stateCode.toUpperCase());
  if (!match) return null;
  if (match.url === 'homeofday.com') return null;
  return match.url;
}

export async function redirectForResolvedState(
  stateCode: string,
  query: string,
  currentState: string | null,
): Promise<string | null> {
  const normalizedState = stateCode.trim().toUpperCase();
  if (!normalizedState || normalizedState === currentState?.toUpperCase()) return null;
  const url = findStateUrl(normalizedState, await fetchStateUrls());
  return url ? buildRedirectUrl(url, query) : null;
}

/**
 * Resolve a 5-digit ZIP code to a state code using the zip_to_state table.
 * Falls back to 3-digit prefix lookup.
 */
export async function resolveStateFromZip(zip: string): Promise<string | null> {
  const trimmed = zip.trim();
  if (!/^\d{3,5}$/.test(trimmed)) return null;
  const { data, error } = await supabase
    .rpc('resolve_state_from_zip', { p_zip: trimmed });
  if (error || !data) return null;
  return data as string;
}

/**
 * Resolve free-form text to a state using Google Geocoding API via edge function.
 * Returns the 2-letter state code or null.
 */
export async function resolveStateFromAddress(text: string): Promise<string | null> {
  const fnUrl = `${SUPABASE_URL}/functions/v1/resolve-state?q=${encodeURIComponent(text)}`;
  try {
    const resp = await fetch(fnUrl, {
      headers: { Authorization: `Bearer ${SUPABASE_ANON_KEY}` },
    });
    if (!resp.ok) return null;
    const data = await resp.json() as { state?: string | null; error?: string };
    if (data.error || !data.state) return null;
    return data.state.toUpperCase();
  } catch {
    return null;
  }
}

/**
 * Extract a 5-digit ZIP code from a search string.
 */
export function extractZip(text: string): string | null {
  const match = text.match(/\b(\d{5})\b/);
  return match ? match[1] : null;
}

/**
 * Check if text looks like a street address (starts with a number or has street suffixes).
 */
export function looksLikeAddress(text: string): boolean {
  return /^\s*\d+\s+/.test(text) ||
    /\b(st|street|ave|avenue|blvd|boulevard|road|rd|drive|dr|lane|ln|way|court|ct|place|pl)\b/i.test(text);
}

/**
 * Full state resolution pipeline.
 * Tries ZIP lookup first (instant), then Google geocoding fallback.
 * If the resolved state differs from the current state, returns a redirect URL.
 */
export async function resolveSearchState(
  searchText: string,
  currentState: string | null,
): Promise<StateResolution> {
  const trimmed = searchText.trim();
  if (!trimmed) return { state: null, url: null };

  const urls = await fetchStateUrls();

  // Step 1: Try ZIP code lookup
  const zip = extractZip(trimmed);
  if (zip) {
    const stateFromZip = await resolveStateFromZip(zip);
    if (stateFromZip) {
      const url = findStateUrl(stateFromZip, urls);
      if (url && stateFromZip !== currentState) {
        return {
          state: stateFromZip,
          url,
          redirectTo: buildRedirectUrl(url, trimmed),
        };
      }
      return { state: stateFromZip, url };
    }
  }

  // Step 2: Try Google geocoding for address-like queries
  if (looksLikeAddress(trimmed)) {
    const stateFromGeo = await resolveStateFromAddress(trimmed);
    if (stateFromGeo) {
      const url = findStateUrl(stateFromGeo, urls);
      if (url && stateFromGeo !== currentState) {
        return {
          state: stateFromGeo,
          url,
          redirectTo: buildRedirectUrl(url, trimmed),
        };
      }
      return { state: stateFromGeo, url };
    }
  }

  return { state: null, url: null };
}

/**
 * Build a redirect URL with the search query as a parameter.
 */
export function buildRedirectUrl(subdomain: string, query: string): string {
  const target = new URL(
    subdomain.startsWith('http') ? subdomain : `${window.location.protocol}//${subdomain}`,
  );
  target.searchParams.set('q', query.trim());
  return target.toString();
}

// ============ Google Places Autocomplete ============

let placesLibLoaded = false;

export function loadGooglePlacesLibrary(): Promise<void> {
  if (placesLibLoaded) return Promise.resolve();
  if (window.google?.maps?.places) {
    placesLibLoaded = true;
    return Promise.resolve();
  }

  return new Promise((resolve, reject) => {
    const existing = document.querySelector('script[data-google-places]');
    if (existing) {
      existing.addEventListener('load', () => resolve());
      existing.addEventListener('error', () => reject(new Error('Failed to load Google Places')));
      return;
    }

    const script = document.createElement('script');
    script.src = `https://maps.googleapis.com/maps/api/js?key=${GOOGLE_MAPS_API_KEY}&libraries=places`;
    script.async = true;
    script.defer = true;
    script.setAttribute('data-google-places', 'true');
    script.onload = () => {
      placesLibLoaded = true;
      resolve();
    };
    script.onerror = () => reject(new Error('Failed to load Google Places'));
    document.head.appendChild(script);
  });
}

export interface PlacesResult {
  text: string;
  state: string | null;
  lat: number | null;
  lon: number | null;
}

/**
 * Attach Google Places Autocomplete to an input element.
 * Returns a cleanup function and a getter for the last selected place.
 */
export function attachPlacesAutocomplete(
  input: HTMLInputElement,
  onPlaceSelected: (result: PlacesResult) => void,
): { cleanup: () => void; getSelectedPlace: () => PlacesResult | null } {
  let selectedPlace: PlacesResult | null = null;
  let autocomplete: google.maps.places.Autocomplete | null = null;

  loadGooglePlacesLibrary()
    .then(() => {
      if (!input || !window.google?.maps?.places) return;
      autocomplete = new window.google.maps.places.Autocomplete(input, {
        types: ['geocode'],
        componentRestrictions: { country: 'us' },
      });
      autocomplete.addListener('place_changed', () => {
        const place = autocomplete?.getPlace();
        if (!place || !place.address_components) return;
        let stateCode: string | null = null;
        for (const comp of place.address_components) {
          if (comp.types.includes('administrative_area_level_1')) {
            stateCode = comp.short_name;
            break;
          }
        }
        const lat = place.geometry?.location?.lat();
        const lon = place.geometry?.location?.lng();
        selectedPlace = {
          text: place.formatted_address ?? input.value,
          state: stateCode,
          lat: typeof lat === 'number' ? lat : null,
          lon: typeof lon === 'number' ? lon : null,
        };
        onPlaceSelected(selectedPlace);
      });
    })
    .catch(() => { /* library failed to load — search still works without autocomplete */ });

  return {
    cleanup: () => {
      if (autocomplete) {
        window.google?.maps?.event?.clearInstanceListeners(autocomplete);
        autocomplete = null;
      }
    },
    getSelectedPlace: () => selectedPlace,
  };
}

// Type augmentation for Google Maps
declare global {
  interface Window {
    google?: {
      maps?: {
        places?: {
          Autocomplete: new (input: HTMLInputElement, opts?: Record<string, unknown>) => google.maps.places.Autocomplete;
        };
        event?: {
          clearInstanceListeners: (obj: unknown) => void;
        };
      };
    };
  }
}

declare namespace google.maps.places {
  class Autocomplete {
    getPlace(): PlaceResult;
    addListener(event: string, callback: () => void): void;
  }
  interface PlaceResult {
    formatted_address?: string;
    address_components?: AddressComponent[];
    geometry?: {
      location?: {
        lat: () => number;
        lng: () => number;
      };
    };
  }
  interface AddressComponent {
    types: string[];
    short_name: string;
    long_name: string;
  }
}
