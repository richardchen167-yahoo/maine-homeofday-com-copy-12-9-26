import { useEffect, useState, useCallback, useRef, useMemo } from 'react';
import {
  HomeEntry,
  LocationEntry,
  LocationFilter,
  fetchRandomHome,
  fetchDailyStateFeature,
  fetchRankedLocations,
  fetchHomes1StateCounts,
  fetchStateListingUrls,
  fetchUndatedHome,
  fetchAlternativeDatedHome,
  reverseGeocodeZip,
  RankedLocation,
  StateListingUrl,
  SearchResult,
} from './lib/supabase';
import { detectStateFromSubdomain } from './utils/subdomain';

const LOCATION_STORAGE_KEY = 'homesofday_last_location_v2';

interface SavedLocation {
  state: string | null;
  county: string | null;
  city: string | null;
}

function loadSavedLocation(): SavedLocation | null {
  try {
    const raw = localStorage.getItem(LOCATION_STORAGE_KEY);
    if (!raw) return null;
    return JSON.parse(raw) as SavedLocation;
  } catch {
    return null;
  }
}

function saveLocation(loc: SavedLocation) {
  try {
    localStorage.setItem(LOCATION_STORAGE_KEY, JSON.stringify(loc));
  } catch { /* ignore */ }
}

import { getTodayEST, registerCityState } from './utils/DateUtils';
import ExternalHeader from './components/ExternalHeader';
import ExternalFooter from './components/ExternalFooter';
import Box1 from './components/Box1';
import Box2 from './components/Box2';
import Box3 from './components/Box3';
import Box4 from './components/Box4';
import HomesCalendarModal from './components/HomesCalendarModal';
import ShareModal from './components/ShareModal';
import { useFavorites, FavoriteItem } from './components/favorites';

export default function App() {
  const [selectedDate, setSelectedDate] = useState<string>(getTodayEST);
  const [selectedCity, setSelectedCity] = useState<string | null>(null);
  const [selectedState, setSelectedState] = useState<string | null>(null);
  const [selectedCounty, setSelectedCounty] = useState<string | null>(null);
  const [locations, setLocations] = useState<LocationEntry[]>([]);
  const [rankedLocations, setRankedLocations] = useState<RankedLocation[]>([]);
  const [homes1StateCounts, setHomes1StateCounts] = useState<Record<string, number>>({});
  const [stateListingUrls, setStateListingUrls] = useState<StateListingUrl[]>([]);
  const lockedState = useMemo(() => detectStateFromSubdomain(), []);
  const [displayEntry, setDisplayEntry] = useState<HomeEntry | null>(null);
  const [isLoading, setIsLoading] = useState(true);
  const [calendarOpen, setCalendarOpen] = useState(false);
  const [shareOpen, setShareOpen] = useState(false);
  const [gameMode] = useState(false);
  const [initialLocationReady, setInitialLocationReady] = useState(false);
  const [noDataForState, setNoDataForState] = useState(false);
  const [refreshNonce, setRefreshNonce] = useState(0);
  const [listingBrowsing, setListingBrowsing] = useState(false);
  const [extras, setExtras] = useState<{ total: number; offset: number } | null>(null);
  const [searchNotice, setSearchNotice] = useState<{ query: string; distance: number | null; matchedAddress: string | null } | null>(null);
  const { favorites, isFavorited, toggleFavorite } = useFavorites();
  const fetchRequestId = useRef(0);
  const skipNextLocationFetch = useRef(false);
  const imageryFallbackAttempted = useRef<Set<string>>(new Set());
  const imageryFallbackInProgress = useRef(false);

  useEffect(() => {
    fetchStateListingUrls().then((urls) => {
      setStateListingUrls(urls);
      const activeStates = urls.filter((u) => u.hasData);
      const locked = lockedState;
      if (activeStates.length === 0 && !locked) return;
      let defaultState: string;
      if (locked) {
        defaultState = locked;
      } else {
        const previewState = window.location.hostname.endsWith('bolt.new')
          ? activeStates.find((u) => u.state === 'NY')
          : null;
        const txState = activeStates.find((u) => u.state === 'TX');
        defaultState = previewState?.state
          ?? (txState
            ? 'TX'
            : activeStates.reduce((best, u) =>
                u.parsedCount > best.parsedCount ? u : best
              ).state);
      }
      fetchRankedLocations(defaultState).then((ranked) => {
        setRankedLocations(ranked);
        setLocations(ranked);
        for (const loc of ranked) {
          registerCityState(loc.city, loc.state);
        }
        if (ranked.length === 0) {
          setSelectedState(defaultState);
          setSelectedCounty(null);
          setSelectedCity(null);
          setNoDataForState(true);
          setIsLoading(false);
          setInitialLocationReady(true);
          return;
        }
        setNoDataForState(false);
        const saved = loadSavedLocation();
        const canRestore = !locked && saved?.state === defaultState;
        setSelectedState(defaultState);
        setSelectedCounty(canRestore ? saved?.county ?? null : null);
        setSelectedCity(canRestore ? saved?.city ?? null : null);
        setInitialLocationReady(true);
      });
      fetchHomes1StateCounts().then(setHomes1StateCounts);
    });
  }, [lockedState]);

  useEffect(() => {
    if (selectedState || selectedCounty || selectedCity) {
      saveLocation({
        state: selectedState,
        county: selectedCounty,
        city: selectedCity,
      });
    }
  }, [selectedState, selectedCounty, selectedCity]);

  useEffect(() => {
    imageryFallbackAttempted.current = new Set();
  }, [selectedDate, selectedState, selectedCounty, selectedCity]);

  async function handleNoImagery(entryId: string) {
    if (!selectedState || !selectedCounty) return;
    if (imageryFallbackInProgress.current || displayEntry?.id !== entryId) return;
    if (imageryFallbackAttempted.current.has(entryId)) return;
    imageryFallbackAttempted.current.add(entryId);
    imageryFallbackInProgress.current = true;
    try {
      let currentId = entryId;
      for (let attempt = 0; attempt < 20; attempt += 1) {
        const alternative = await fetchAlternativeDatedHome(
          selectedDate,
          selectedState,
          selectedCounty,
          selectedCity,
          currentId,
        );
        if (!alternative || imageryFallbackAttempted.current.has(alternative.id)) break;
        imageryFallbackAttempted.current.add(alternative.id);
        setDisplayEntry(alternative);
        currentId = alternative.id;
        return;
      }
    } finally {
      imageryFallbackInProgress.current = false;
    }
  }

  useEffect(() => {
    if (!initialLocationReady || rankedLocations.length === 0) return;

    if (!selectedState) {
      const best = rankedLocations[0];
      setSelectedState(best.state);
      setSelectedCounty(best.county_name);
      setSelectedCity(best.city);
      return;
    }

    const stateLocations = rankedLocations.filter((loc) => loc.state === selectedState);
    if (stateLocations.length === 0) return;

    const countyIsValid = stateLocations.some((loc) => loc.county_name === selectedCounty);
    const bestCounty = stateLocations.reduce((best, loc) =>
      loc.listing_count > best.listing_count ? loc : best
    ).county_name;
    const county = countyIsValid ? selectedCounty : bestCounty;
    if (county !== selectedCounty) {
      setSelectedCounty(county);
    }

    const countyLocations = stateLocations.filter((loc) => loc.county_name === county);
    const cityIsValid = countyLocations.some((loc) => loc.city === selectedCity);
    if (!cityIsValid) {
      const bestCity = countyLocations.reduce((best, loc) =>
        loc.listing_count > best.listing_count ? loc : best
      ).city;
      setSelectedCity(bestCity);
    }
  }, [initialLocationReady, rankedLocations, selectedState]);

  const fetchEntries = useCallback(
    async (date: string, location: LocationFilter) => {
      const requestId = ++fetchRequestId.current;
      setIsLoading(true);

      const dailyHome = await fetchDailyStateFeature(date, location);
      const home = dailyHome ?? await fetchRandomHome(date, location);

      if (requestId !== fetchRequestId.current) return;

      if (home) {
        setDisplayEntry(home);
      } else {
        setDisplayEntry(null);
      }
      setIsLoading(false);
    },
    []
  );

  useEffect(() => {
    if (!selectedState) return;
    if (!selectedCounty) return;
    if (skipNextLocationFetch.current) {
      skipNextLocationFetch.current = false;
      return;
    }
    fetchEntries(selectedDate, {
      state: selectedState,
      county_name: selectedCounty,
      city: selectedCity,
    });
  }, [fetchEntries, selectedDate, selectedState, selectedCounty, selectedCity, refreshNonce]);

  useEffect(() => {
    const entry = displayEntry;
    if (!entry) return;
    if (entry.postcode != null && String(entry.postcode).trim() !== '') return;
    if (entry.latitude == null || entry.longitude == null) return;
    let cancelled = false;
    reverseGeocodeZip(entry.latitude, entry.longitude).then((zip) => {
      if (!zip || cancelled) return;
      setDisplayEntry((current) => {
        if (!current || current.id !== entry.id) return current;
        const zipText = String(zip).trim();
        if (!zipText || current.content.includes(zipText)) return { ...current, postcode: zipText };
        const statePart = (current.state ?? '').toUpperCase();
        const content = statePart && current.content.endsWith(`, ${statePart}`)
          ? `${current.content} ${zipText}`
          : `${current.content}, ${zipText}`;
        return { ...current, postcode: zipText, content };
      });
    }).catch(() => {});
    return () => { cancelled = true; };
  }, [displayEntry]);

  function handleDateChange(date: string) {
    setSelectedDate(date);
  }

  function handleToggleFavorite() {
    if (!displayEntry) return;
    toggleFavorite({
      id: displayEntry.id,
      title: displayEntry.content.slice(0, 80),
      subtitle: displayEntry.county_name || displayEntry.county || '',
      category: selectedCity ?? 'Unknown',
      date: selectedDate,
      state: selectedState,
      county: selectedCounty,
      city: selectedCity,
      savedAt: Date.now(),
    });
  }

  function handleNavigateFavorite(fav: FavoriteItem) {
    const nextState = lockedState ?? fav.state ?? selectedState;
    if (nextState !== selectedState) {
      fetchRankedLocations(nextState).then((ranked) => {
        setRankedLocations(ranked);
        setLocations(ranked);
        for (const loc of ranked) {
          registerCityState(loc.city, loc.state);
        }
      });
    }
    setSelectedState(nextState);
    setSelectedCounty(nextState === fav.state ? fav.county : null);
    setSelectedCity(nextState === fav.state ? fav.city : null);
    if (fav.date) setSelectedDate(fav.date);
  }

  function handleStateChange(st: string | null) {
    const nextState = lockedState ?? st;
    if (nextState && nextState !== selectedState) {
      fetchRankedLocations(nextState).then((ranked) => {
        setRankedLocations(ranked);
        setLocations(ranked);
        for (const loc of ranked) {
          registerCityState(loc.city, loc.state);
        }
        setNoDataForState(ranked.length === 0);
        if (ranked.length === 0) {
          setIsLoading(false);
          setDisplayEntry(null);
        }
      });
    }
    setSelectedState(nextState);
    setSelectedCounty(null);
    setSelectedCity(null);
  }

  function handleCountyChange(county: string | null) {
    setSelectedCounty(county);
    setSelectedCity(null);
  }

  function handleCityChange(city: string | null) {
    setSelectedCity(city);
  }

  function handleRefresh() {
    setRefreshNonce((n) => n + 1);
  }

  function handleSearchResult(result: SearchResult | null) {
    skipNextLocationFetch.current = true;
    fetchRequestId.current += 1;
    setDisplayEntry(result ? {
      ...result,
      date: result.date ?? selectedDate,
    } : null);
    setIsLoading(false);
  }

  async function loadExtras(date: string, state: string | null, county: string | null, city: string | null, offset: number, allowCountyFallback = false) {
    const result = await fetchUndatedHome(date, state ?? '', county, city, offset, allowCountyFallback);
    if (!result) {
      setExtras({ total: 0, offset: 0 });
      return null;
    }
    setExtras({ total: result.totalCount, offset });
    return result.home;
  }

  useEffect(() => {
    let cancelled = false;
    async function primeExtras() {
      if (!selectedState || !selectedCounty || !initialLocationReady) return;
      const first = await fetchUndatedHome(selectedDate, selectedState, selectedCounty, selectedCity, 0, true);
      if (cancelled) return;
      setExtras(first ? { total: first.totalCount, offset: 0 } : { total: 0, offset: 0 });
    }
    primeExtras();
    return () => { cancelled = true; };
  }, [initialLocationReady, selectedDate, selectedState, selectedCounty, selectedCity]);

  async function handlePrevListing() {
    if (!selectedState || listingBrowsing || !extras || extras.total === 0) return;
    setListingBrowsing(true);
    try {
      const nextOffset = extras.offset <= 0 ? extras.total - 1 : extras.offset - 1;
      const home = await loadExtras(selectedDate, selectedState, selectedCounty, selectedCity, nextOffset, true);
      if (home) setDisplayEntry(home);
    } catch {
      setExtras({ total: 0, offset: 0 });
    } finally {
      setListingBrowsing(false);
    }
  }

  async function handleNextListing() {
    if (!selectedState || listingBrowsing || !extras || extras.total === 0) return;
    setListingBrowsing(true);
    try {
      const nextOffset = extras.offset + 1 >= extras.total ? 0 : extras.offset + 1;
      const home = await loadExtras(selectedDate, selectedState, selectedCounty, selectedCity, nextOffset, true);
      if (home) setDisplayEntry(home);
    } catch {
      setExtras({ total: 0, offset: 0 });
    } finally {
      setListingBrowsing(false);
    }
  }

  return (
    <div
      style={{
        minHeight: '100vh',
        display: 'flex',
        flexDirection: 'column',
        background: '#f5f0e8',
      }}
    >
      <ExternalHeader />

      <main
        style={{
          flex: 1,
          maxWidth: '720px',
          width: '100%',
          margin: '0 auto',
          padding: '8px 12px 20px',
        }}
      >
        <Box1
          selectedDate={selectedDate}
          stateListingUrls={stateListingUrls}
          rankedLocations={rankedLocations}
        />
        <Box2
          selectedDate={selectedDate}
          selectedCity={selectedCity}
          selectedState={selectedState}
          selectedCounty={selectedCounty}
          locations={locations}
          rankedLocations={rankedLocations}
          homes1StateCounts={homes1StateCounts}
          stateListingUrls={stateListingUrls}
          lockedState={lockedState}
          initialLocationReady={initialLocationReady}
          onDateChange={handleDateChange}
          onStateChange={handleStateChange}
          onCountyChange={handleCountyChange}
          onCityChange={handleCityChange}
          onSearchResult={handleSearchResult}
          onSearchNotice={setSearchNotice}
          onCalendarOpen={() => setCalendarOpen(true)}
          onRefresh={handleRefresh}
          favorites={favorites}
          isCurrentFavorited={displayEntry ? isFavorited(displayEntry.id) : false}
          onToggleFavorite={handleToggleFavorite}
          onShare={() => setShareOpen(true)}
          onNavigateFavorite={handleNavigateFavorite}
        />

        <div className="box34-wrapper">
          <Box3
            entry={displayEntry}
            selectedDate={selectedDate}
            selectedState={selectedState}
            selectedCounty={selectedCounty}
            selectedCity={selectedCity}
            isLoading={isLoading}
            gameMode={gameMode}
            noDataForState={noDataForState}
            onPrevListing={handlePrevListing}
            onNextListing={handleNextListing}
            onNoImagery={handleNoImagery}
            listingBrowsing={listingBrowsing}
            hasExtraHomes={!!extras && extras.total > 0}
            searchNotice={searchNotice}
          />
          <Box4 selectedDate={selectedDate} selectedCity={selectedCity} />
        </div>
      </main>

      <ExternalFooter />

      {calendarOpen && (
        <HomesCalendarModal
          selectedDate={selectedDate}
          onSelectDate={handleDateChange}
          onClose={() => setCalendarOpen(false)}
        />
      )}

      {shareOpen && displayEntry && (
        <ShareModal entry={displayEntry} onClose={() => setShareOpen(false)} />
      )}
    </div>
  );
}
