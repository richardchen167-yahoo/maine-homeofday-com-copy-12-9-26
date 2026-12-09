import { useEffect, useRef, useState } from 'react';
import { LocationEntry, RankedLocation, searchHomes, SearchResult, StateListingUrl, geocodeAddress, createAddressSearchResult } from '../lib/supabase';
import {
  isDateOnOrBeforeToday,
  getTodayEST,
  cityWithState,
  formatDateShort,
  addDays,
} from '../utils/DateUtils';
import CityCountySelector from './CityCountySelector';
import type { FavoriteItem } from './favorites';
import {
  resolveSearchState,
  redirectForResolvedState,
  attachPlacesAutocomplete,
  extractZip,
  looksLikeAddress,
} from '../utils/stateResolver';

/*
const DEBUG_NEAREST_ADDRESS = {
  state: 'NY',
  lat: 40.7447,
  lon: -73.9845,
};
*/

const STATE_CODES: Record<string, string> = {
  alabama: 'AL', alaska: 'AK', arizona: 'AZ', arkansas: 'AR', california: 'CA', colorado: 'CO',
  connecticut: 'CT', delaware: 'DE', florida: 'FL', georgia: 'GA', hawaii: 'HI', idaho: 'ID',
  illinois: 'IL', indiana: 'IN', iowa: 'IA', kansas: 'KS', kentucky: 'KY', louisiana: 'LA',
  maine: 'ME', maryland: 'MD', massachusetts: 'MA', michigan: 'MI', minnesota: 'MN',
  mississippi: 'MS', missouri: 'MO', montana: 'MT', nebraska: 'NE', nevada: 'NV',
  'new hampshire': 'NH', 'new jersey': 'NJ', 'new mexico': 'NM', 'new york': 'NY',
  'north carolina': 'NC', 'north dakota': 'ND', ohio: 'OH', oklahoma: 'OK', oregon: 'OR',
  pennsylvania: 'PA', 'rhode island': 'RI', 'south carolina': 'SC', 'south dakota': 'SD',
  tennessee: 'TN', texas: 'TX', utah: 'UT', vermont: 'VT', virginia: 'VA', washington: 'WA',
  'west virginia': 'WV', wisconsin: 'WI', wyoming: 'WY',
};

function getExactStateCode(value: string): string | null {
  const normalized = value.trim().toLowerCase();
  if (STATE_CODES[normalized]) return STATE_CODES[normalized];
  if (normalized.length === 2 && Object.values(STATE_CODES).includes(normalized.toUpperCase())) {
    return normalized.toUpperCase();
  }
  return null;
}

function normalizeIncomingSearch(value: string): string {
  return value
    .replace(/\s+/g, ' ')
    .replace(/\s*,\s*/g, ', ')
    .replace(/,\s*USA\s*$/i, '')
    .trim();
}

interface Props {
  selectedDate: string;
  selectedCity: string | null;
  selectedState: string | null;
  selectedCounty: string | null;
  locations: LocationEntry[];
  rankedLocations: RankedLocation[];
  homes1StateCounts: Record<string, number>;
  stateListingUrls: StateListingUrl[];
  lockedState: string | null;
  initialLocationReady: boolean;
  onDateChange: (date: string) => void;
  onStateChange: (st: string | null) => void;
  onCountyChange: (county: string | null) => void;
  onCityChange: (city: string | null) => void;
  onSearchResult: (result: SearchResult | null) => void;
  onSearchNotice: (notice: { query: string; distance: number | null; matchedAddress: string | null } | null) => void;
  onCalendarOpen: () => void;
  onRefresh: () => void;
  favorites: FavoriteItem[];
  isCurrentFavorited: boolean;
  onToggleFavorite: () => void;
  onShare: () => void;
  onNavigateFavorite: (fav: FavoriteItem) => void;
}

export default function Box2({
  selectedDate,
  selectedCity,
  selectedState,
  selectedCounty,
  locations,
  rankedLocations,
  homes1StateCounts,
  stateListingUrls,
  lockedState,
  initialLocationReady,
  onDateChange,
  onStateChange,
  onCountyChange,
  onCityChange,
  onSearchResult,
  onSearchNotice,
  onCalendarOpen,
  onRefresh,
  favorites,
  isCurrentFavorited,
  onToggleFavorite,
  onShare,
  onNavigateFavorite,
}: Props) {
  const [searchVal, setSearchVal] = useState(() => {
    return new URLSearchParams(window.location.search).get('q') ?? '';
  });
  const [searchResults, setSearchResults] = useState<SearchResult[]>([]);
  const [showDropdown, setShowDropdown] = useState(false);
  const [searchError, setSearchError] = useState(false);
  const [showFavDropdown, setShowFavDropdown] = useState(false);
  const [searching, setSearching] = useState(false);
  const [highlightIndex, setHighlightIndex] = useState(-1);
  const searchRef = useRef<HTMLDivElement>(null);
  const favRef = useRef<HTMLDivElement>(null);
  const debounceRef = useRef<ReturnType<typeof setTimeout> | null>(null);
  const abortRef = useRef<AbortController | null>(null);
  const searchInputRef = useRef<HTMLInputElement>(null);
  const placesPlaceRef = useRef<{ state: string | null; text: string; lat: number | null; lon: number | null } | null>(null);
  const queryHandledRef = useRef(false);
  const redirectingRef = useRef(false);

  useEffect(() => {
    function handler(e: MouseEvent) {
      if (searchRef.current && !searchRef.current.contains(e.target as Node)) {
        setShowDropdown(false);
      }
      if (favRef.current && !favRef.current.contains(e.target as Node)) {
        setShowFavDropdown(false);
      }
    }
    document.addEventListener('mousedown', handler);
    return () => document.removeEventListener('mousedown', handler);
  }, []);

  useEffect(() => {
    if (!searchInputRef.current) return;
    const { cleanup } = attachPlacesAutocomplete(
      searchInputRef.current,
      (place) => {
        if (debounceRef.current) clearTimeout(debounceRef.current);
        if (abortRef.current) abortRef.current.abort();
        setSearchResults([]);
        setShowDropdown(false);
        placesPlaceRef.current = place;
        setSearchVal(place.text);
        void routeSelectedPlace(place.text, place.state);
      },
    );
    return () => { cleanup(); };
  }, [selectedState, lockedState]);

  // Set the search value from ?q= URL param after the destination state is ready.
  useEffect(() => {
    const params = new URLSearchParams(window.location.search);
    const q = params.get('q');
    if (!q || queryHandledRef.current || redirectingRef.current) return;
    if (!initialLocationReady || searching) return;

    const formattedQuery = normalizeIncomingSearch(q);
    if (!formattedQuery) return;

    queryHandledRef.current = true;
    setSearchVal(formattedQuery);
    const cleanUrl = window.location.pathname + window.location.hash;
    window.history.replaceState({}, '', cleanUrl);
    void handleSearchSubmit(formattedQuery);
  }, [initialLocationReady, searching]);

  async function goToPrev() {
    const d = addDays(selectedDate, -1);
    onDateChange(d);
  }

  async function goToNext() {
    const today = getTodayEST();
    const d = addDays(selectedDate, 1);
    if (d <= today) onDateChange(d);
  }

  function goRandom() {
    onRefresh();
  }

  function applyStateSearch(state: string): boolean {
    onStateChange(state);
    setSearchResults([]);
    setSearchVal('');
    setShowDropdown(false);
    return true;
  }

  async function routeSelectedPlace(text: string, placeState: string | null): Promise<void> {
    if (looksLikeAddress(text)) {
      await handleSearchSubmit(text);
      return;
    }
    if (!placeState) return;
    setSearching(true);
    setSearchError(false);
    try {
      const redirectTo = await redirectForResolvedState(placeState, text, lockedState);
      if (redirectTo) {
        redirectingRef.current = true;
        window.location.assign(redirectTo);
        return;
      }
      await handleSearchSubmit(text);
    } catch {
      setSearchError(true);
      setShowDropdown(true);
    } finally {
      setSearching(false);
    }
  }

  async function performSearch(val: string): Promise<SearchResult[]> {
    const trimmed = val.trim();
    if (!trimmed) return [];
    const stateCode = getExactStateCode(trimmed);
    if (stateCode) {
      applyStateSearch(stateCode);
      return [];
    }

    /*
    if (stateCode === null) {
      const nearestResult = await findNearestHome(
        DEBUG_NEAREST_ADDRESS.state,
        DEBUG_NEAREST_ADDRESS.lat,
        DEBUG_NEAREST_ADDRESS.lon,
      );
      if (!nearestResult) return [];
      return [{
        ...nearestResult,
        distance: nearestResult.distance != null
          ? nearestResult.distance
          : nearestResult.latitude != null && nearestResult.longitude != null
            ? getDistanceMiles(DEBUG_NEAREST_ADDRESS.lat, DEBUG_NEAREST_ADDRESS.lon, nearestResult.latitude, nearestResult.longitude)
            : null,
      }];
    }
    */

    const zip = extractZip(trimmed);
    const isAddr = looksLikeAddress(trimmed);

    // Check if Google Places autocomplete selected a non-address place with a state
    const selectedPlace = placesPlaceRef.current;
    if (!isAddr && selectedPlace && selectedPlace.state) {
      const resolvedState = selectedPlace.state.toUpperCase();
      if (resolvedState !== selectedState && !lockedState) {
        const resolution = await resolveSearchState(selectedPlace.text, selectedState);
        if (resolution.redirectTo) {
          redirectingRef.current = true;
          window.location.href = resolution.redirectTo;
          return [];
        }
      }
      placesPlaceRef.current = null;
    }

    // ZIP and location searches may redirect to the matching state site; addresses stay here.
    if (zip && !isAddr && !lockedState) {
      const resolution = await resolveSearchState(trimmed, selectedState);
      if (resolution.redirectTo) {
        redirectingRef.current = true;
        window.location.href = resolution.redirectTo;
        return [];
      }
    }

    const searchState = lockedState ?? selectedState;
    const searchStateCode = searchState ? (getExactStateCode(searchState) ?? searchState) : null;
    if (isAddr) {
      const geo = selectedPlace?.lat != null && selectedPlace?.lon != null
        ? { lat: selectedPlace.lat, lon: selectedPlace.lon, display_name: selectedPlace.text }
        : await geocodeAddress(trimmed);
      if (geo && geo.lat != null && geo.lon != null) {
        const addressState = selectedPlace?.state ?? searchStateCode ?? null;
        const result = createAddressSearchResult(
          geo.display_name ?? trimmed,
          geo.lat,
          geo.lon,
          addressState,
        );
        placesPlaceRef.current = null;
        return [result];
      }
      placesPlaceRef.current = null;
      return [];
    }
    return await searchHomes(trimmed, searchState, 12);
  }

  function handleSearchChange(val: string) {
    setSearchVal(val);
    setSearchError(false);
    setHighlightIndex(-1);
    if (debounceRef.current) clearTimeout(debounceRef.current);
    if (!val.trim()) {
      setSearchResults([]);
      setShowDropdown(false);
      return;
    }
    // Debounce: wait 350ms after user stops typing before searching
    debounceRef.current = setTimeout(() => {
      runAutocomplete(val);
    }, 350);
  }

  async function runAutocomplete(val: string) {
    const trimmed = val.trim();
    if (!trimmed || trimmed.length < 2) return;

    // Google Places owns address suggestions; local results are for locations and listings.
    if (looksLikeAddress(trimmed)) {
      setSearchResults([]);
      setShowDropdown(false);
      return;
    }

    // Cancel any in-flight search
    if (abortRef.current) abortRef.current.abort();
    abortRef.current = new AbortController();

    setSearching(true);
    try {
      const stateCode = getExactStateCode(trimmed);
      if (stateCode) {
        applyStateSearch(stateCode);
        return;
      }
      const results = await performSearch(trimmed);
      if (abortRef.current?.signal.aborted) return;
      setSearchResults(results);
      setShowDropdown(true);
    } catch {
      if (abortRef.current?.signal.aborted) return;
      setSearchResults([]);
      setSearchError(true);
      setShowDropdown(true);
    } finally {
      setSearching(false);
    }
  }

  function handleResultClick(item: SearchResult) {
    if (item.date) onDateChange(item.date);
    if (item.state) onStateChange(item.state);
    if (item.county_name) onCountyChange(item.county_name);
    onCityChange(item.county);
    onSearchResult(item);
    setSearchVal('');
    setSearchResults([]);
    setShowDropdown(false);
    setHighlightIndex(-1);
  }

  async function handleSearchSubmit(val: string) {
    if (!val.trim()) return;
    onSearchNotice(null);
    onSearchResult(null);
    if (debounceRef.current) clearTimeout(debounceRef.current);
    if (abortRef.current) abortRef.current.abort();
    setSearching(true);
    try {
      const results = await performSearch(val);
      setSearchError(false);
      setSearchResults(results);
      const stateCode = getExactStateCode(val);
      if (stateCode) {
        applyStateSearch(stateCode);
        return;
      }
      if (results.length > 0) {
        const result = results[0];
        if (result.distance != null) {
          onSearchNotice({
            query: val.trim(),
            distance: result.distance,
            matchedAddress: result.content,
          });
        }
        handleResultClick(result);
      } else {
        onSearchNotice({ query: val.trim(), distance: null, matchedAddress: null });
        setShowDropdown(true);
      }
    } catch {
      setSearchResults([]);
      setSearchError(true);
      setShowDropdown(true);
    } finally {
      setSearching(false);
    }
  }

  const dateLabel = formatDateShort(selectedDate);

  return (
    <div className="aod-box mb-2">
      <div className="box2-inner">
        {/* ===== ROW 1: Non-date features ===== */}
        <div className="box2-row">
          {/* Favorites section (thin border) */}
          <div className="box2-subsection favorites" ref={favRef}>
            <button
              className="box2-btn"
              title={isCurrentFavorited ? 'Remove from Favorites' : 'Add to Favorites'}
              onClick={onToggleFavorite}
              style={isCurrentFavorited ? { background: 'rgba(180,83,9,0.15)' } : undefined}
            >
              {isCurrentFavorited ? '\u2B50' : '\u2606'}
            </button>

            <div style={{ position: 'relative' }}>
              <button
                className="box2-btn"
                title="Favorites Tracker"
                onClick={() => setShowFavDropdown(!showFavDropdown)}
              >
                {'\u{1F4CB}'}
              </button>
              {favorites.length > 0 && (
                <span className="box2-fav-badge">{favorites.length}</span>
              )}
              {showFavDropdown && (
                <div className="box2-fav-dropdown">
                  {favorites.length === 0 ? (
                    <div style={{ padding: '12px 16px', fontSize: 12, color: '#a16207', fontStyle: 'italic', textAlign: 'center' }}>
                      No favorites yet
                    </div>
                  ) : (
                    <>
                      <div style={{ padding: '6px 12px', fontSize: 10, fontWeight: 800, textTransform: 'uppercase', letterSpacing: '0.04em', color: '#b45309', borderBottom: '1px solid #f0e6d4' }}>
                        Favorites ({favorites.length})
                      </div>
                      {favorites.map((fav) => (
                        <button
                          key={fav.id}
                          className="box2-fav-item"
                          onClick={() => {
                            onNavigateFavorite(fav);
                            setShowFavDropdown(false);
                          }}
                        >
                          <span className="box2-fav-title">{fav.title}</span>
                          <span className="box2-fav-meta">{fav.category} · {fav.date}</span>
                        </button>
                      ))}
                    </>
                  )}
                </div>
              )}
            </div>

            <button
              className="box2-btn"
              title="Share"
              onClick={onShare}
            >
              {'\u{1F4E4}'}
            </button>
          </div>

          {/* Subcategories section (thin border) */}
          <div className="box2-subsection subcats">
            <CityCountySelector
              locations={locations}
              rankedLocations={rankedLocations}
              homes1StateCounts={homes1StateCounts}
              stateListingUrls={stateListingUrls}
              lockedState={lockedState}
              selectedState={selectedState}
              selectedCounty={selectedCounty}
              selectedCity={selectedCity}
              onSelectState={onStateChange}
              onSelectCounty={onCountyChange}
              onSelectCity={onCityChange}
            />
          </div>
        </div>

        {/* ===== ROW 2: Date-related features ===== */}
        <div className="box2-row">
          <div className="box2-subsection daterow" ref={searchRef}>
            {/* Previous arrow */}
            <button className="box2-btn" title="Previous" onClick={goToPrev}>
              {'\u25C0'}
            </button>

            {/* Calendar with date label */}
            <button
              className="box2-btn"
              title="Calendar"
              onClick={onCalendarOpen}
              style={{ gap: '4px' }}
            >
              {'\u{1F4C5}'}
              <span style={{ fontSize: 11, fontWeight: 700, color: '#78350f' }}>{dateLabel}</span>
            </button>

            {/* Next arrow */}
            <button
              className="box2-btn"
              title="Next"
              onClick={goToNext}
              disabled={!isDateOnOrBeforeToday(selectedDate) || selectedDate >= getTodayEST()}
            >
              {'\u25B6'}
            </button>

            {/* Search input */}
            <div style={{ display: 'flex', flex: '1 1 0', position: 'relative', minWidth: 0, alignItems: 'center' }}>
              <input
                ref={searchInputRef}
                className="box2-search"
                type="text"
                placeholder="Search any address, city, or ZIP nationwide..."
                value={searchVal}
                onChange={(e) => handleSearchChange(e.target.value)}
                onFocus={() => {
                  if (searchResults.length > 0) setShowDropdown(true);
                }}
                onKeyDown={(e) => {
                  if (e.key === 'Enter') {
                    e.preventDefault();
                    if (highlightIndex >= 0 && highlightIndex < searchResults.length) {
                      handleResultClick(searchResults[highlightIndex]);
                    } else {
                      handleSearchSubmit(searchVal);
                    }
                  } else if (e.key === 'ArrowDown' && searchResults.length > 0) {
                    e.preventDefault();
                    setHighlightIndex((prev) => Math.min(prev + 1, searchResults.length - 1));
                    setShowDropdown(true);
                  } else if (e.key === 'ArrowUp' && searchResults.length > 0) {
                    e.preventDefault();
                    setHighlightIndex((prev) => Math.max(prev - 1, -1));
                  } else if (e.key === 'Escape') {
                    setShowDropdown(false);
                    setHighlightIndex(-1);
                  }
                }}
                style={{ minWidth: 0, flex: '1 1 0' }}
              />
              <button
                className="box2-btn"
                title="Search"
                onClick={() => handleSearchSubmit(searchVal)}
                disabled={searching || !searchVal.trim()}
                style={{ flex: '0 0 auto', marginLeft: '2px' }}
              >
                {searching ? '\u23F3' : '\u{1F50E}'}
              </button>
              {showDropdown && searchResults.length === 0 && searchVal.trim() && (
                <div className="search-dropdown">
                  <div className="search-dropdown-item" style={{ color: searchError ? '#b91c1c' : '#a16207', fontStyle: 'italic' }}>
                    {searchError ? 'Search is temporarily unavailable. Please try again.' : `No homes found for "${searchVal}"`}
                  </div>
                </div>
              )}
              {showDropdown && searchResults.length > 0 && (
                <div className="search-dropdown">
                  {searchResults.map((item, i) => (
                    <div
                      key={i}
                      className={`search-dropdown-item ${highlightIndex === i ? 'search-dropdown-item-active' : ''}`}
                      onClick={() => handleResultClick(item)}
                      onMouseEnter={() => setHighlightIndex(i)}
                    >
                      {item.date && (
                        <span style={{ color: '#b45309', fontWeight: 600, marginRight: 6 }}>
                          {item.date}
                        </span>
                      )}
                      <span style={{ fontSize: 11, fontWeight: 700, marginRight: 6, color: '#78350f' }}>
                        {'\u{1F4CD}'} {cityWithState(item.county, item.state, item.county_name)}
                      </span>
                      {item.source && item.source !== 'homes1' && (
                        <span style={{ fontSize: 9, fontWeight: 700, marginRight: 6, color: '#0369a1', background: '#e0f2fe', borderRadius: 3, padding: '1px 4px' }}>
                          {item.source.toUpperCase()}
                        </span>
                      )}
                      {item.content.slice(0, 55)}...
                    </div>
                  ))}
                </div>
              )}
            </div>

            {/* Random date */}
            <button className="box2-btn" title="Random Date" onClick={goRandom}>
              {'\u{1F3B2}'}
            </button>
          </div>
        </div>
      </div>
    </div>
  );
}
