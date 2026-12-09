import { useMemo, useState } from 'react';
import type { RankedLocation, StateListingUrl } from '../lib/supabase';
import { ALL_STATE_INITIALS, getStateName } from '../utils/subdomain';

export interface LocationItem {
  state: string;
  county_name: string;
  city: string;
}

interface Props {
  locations: LocationItem[];
  rankedLocations: RankedLocation[];
  homes1StateCounts: Record<string, number>;
  stateListingUrls: StateListingUrl[];
  lockedState: string | null;
  selectedState: string | null;
  selectedCounty: string | null;
  selectedCity: string | null;
  onSelectState: (st: string | null) => void;
  onSelectCounty: (county: string | null) => void;
  onSelectCity: (city: string | null) => void;
}

export default function CityCountySelector({
  locations,
  rankedLocations,
  stateListingUrls,
  lockedState,
  selectedState,
  selectedCounty,
  selectedCity,
  onSelectState,
  onSelectCounty,
  onSelectCity,
}: Props) {
  const [showStatePanel, setShowStatePanel] = useState(false);
  const [focusedDropdown, setFocusedDropdown] = useState<'county' | 'city' | null>(null);

  const stateMap = useMemo(() => {
    const m = new Map<string, StateListingUrl>();
    for (const s of stateListingUrls) m.set(s.state, s);
    return m;
  }, [stateListingUrls]);

  const counties = useMemo(() => {
    const seen = new Set<string>();
    const result: { name: string; count: number }[] = [];
    for (const loc of locations) {
      if (
        loc.state === selectedState &&
        loc.county_name &&
        !seen.has(loc.county_name)
      ) {
        seen.add(loc.county_name);
        const count = rankedLocations
          .filter((r) => r.state === selectedState && r.county_name === loc.county_name)
          .reduce((sum, r) => sum + r.listing_count, 0);
        result.push({ name: loc.county_name, count });
      }
    }
    return result.sort((a, b) => a.name.localeCompare(b.name, undefined, { sensitivity: 'base' }));
  }, [locations, rankedLocations, selectedState]);

  const cities = useMemo(() => {
    const seen = new Set<string>();
    const result: { name: string; count: number }[] = [];
    for (const loc of locations) {
      if (
        loc.state === selectedState &&
        loc.county_name === selectedCounty &&
        loc.city &&
        !seen.has(loc.city)
      ) {
        seen.add(loc.city);
        const match = rankedLocations.find(
          (r) => r.state === selectedState && r.county_name === selectedCounty && r.city === loc.city
        );
        result.push({ name: loc.city, count: match?.listing_count ?? 0 });
      }
    }
    return result.sort((a, b) => a.name.localeCompare(b.name, undefined, { sensitivity: 'base' }));
  }, [locations, rankedLocations, selectedState, selectedCounty]);

  function pickBestCounty(st: string): string | null {
    const candidates = rankedLocations.filter((r) => r.state === st);
    if (candidates.length === 0) return null;
    const best = candidates.reduce((max, r) =>
      r.listing_count > max.listing_count ? r : max
    );
    return best.county_name;
  }

  function pickBestCity(st: string, county: string): string | null {
    const candidates = rankedLocations.filter(
      (r) => r.state === st && r.county_name === county
    );
    if (candidates.length === 0) return null;
    const best = candidates.reduce((max, r) =>
      r.listing_count > max.listing_count ? r : max
    );
    return best.city;
  }

  function handleStateChange(st: string) {
    if (!st) {
      onSelectState(null);
      onSelectCounty(null);
      onSelectCity(null);
      return;
    }
    onSelectState(st);
    const bestCounty = pickBestCounty(st);
    if (bestCounty) {
      onSelectCounty(bestCounty);
      const bestCity = pickBestCity(st, bestCounty);
      onSelectCity(bestCity);
    } else {
      onSelectCounty(null);
      onSelectCity(null);
    }
  }

  function handleCountyChange(county: string) {
    if (!county) {
      onSelectCounty(null);
      onSelectCity(null);
      return;
    }
    onSelectCounty(county);
    if (selectedState) {
      const bestCity = pickBestCity(selectedState, county);
      onSelectCity(bestCity);
    } else {
      onSelectCity(null);
    }
  }

  function handleCityChange(city: string) {
    onSelectCity(city || null);
  }

  const currentStateName = selectedState ? getStateName(selectedState) : 'All States';

  return (
    <div className="ccs-dropdowns">
      {/* State selector button + panel */}
      <div style={{ position: 'relative', flex: '1 1 0', minWidth: 0, display: 'flex' }}>
        <button
          className="ccs-select"
          onClick={() => setShowStatePanel(!showStatePanel)}
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: '4px',
            cursor: 'pointer',
            background: lockedState ? 'rgba(180,83,9,0.08)' : '#fffdf9',
            width: '100%',
          }}
          title={lockedState ? `${getStateName(lockedState)} — locked to this subdomain` : 'Select a state'}
        >
          <span style={{ overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
            {currentStateName}
          </span>
          <span style={{ fontSize: '8px', flexShrink: 0 }}>{'\u25BC'}</span>
        </button>

        {showStatePanel && (
          <div className="state-panel">
            <div className="state-panel-header">
              <span>Select a State</span>
              <button
                className="state-panel-close"
                onClick={() => setShowStatePanel(false)}
              >
                {'\u2715'}
              </button>
            </div>
            <div className="state-panel-list">
              {ALL_STATE_INITIALS.map((code) => {
                const listing = stateMap.get(code);
                const isActive = selectedState === code;
                const isLocked = lockedState === code;

                const rawUrl = listing?.url?.trim() || 'homeofday.com';
                const fullUrl = rawUrl.startsWith('http') ? rawUrl : `https://${rawUrl}`;
                let urlHost: string;
                try { urlHost = new URL(fullUrl).hostname.toLowerCase(); } catch { urlHost = rawUrl; }
                const isCurrentDomain = urlHost === window.location.hostname.toLowerCase();

                const hasNumber = !!listing && listing.parsedCount > 0;

                if (hasNumber && isCurrentDomain) {
                  return (
                    <button
                      key={code}
                      className={`state-panel-item ${isActive ? 'active' : ''}`}
                      onClick={() => {
                        handleStateChange(code);
                        setShowStatePanel(false);
                      }}
                    >
                      <span className="state-panel-name">{getStateName(code)}</span>
                      <span className="state-panel-count">
                        {listing!.parsedCount.toLocaleString()}
                      </span>
                      {isLocked && (
                        <span className="state-panel-locked" title="Current subdomain">{'\u{1F512}'}</span>
                      )}
                    </button>
                  );
                }

                return (
                  <a
                    key={code}
                    className={`state-panel-item ${hasNumber ? '' : 'coming-soon'}`}
                    href={fullUrl}
                    title={`${getStateName(code)}${hasNumber ? '' : ' — Coming Soon'}`}
                  >
                    <span className="state-panel-name">{getStateName(code)}</span>
                    {hasNumber ? (
                      <span className="state-panel-count">
                        {listing!.parsedCount.toLocaleString()}
                      </span>
                    ) : (
                      <span className="state-panel-coming">Coming Soon</span>
                    )}
                  </a>
                );
              })}
            </div>
          </div>
        )}
      </div>

      {/* County dropdown */}
      <select
        className="ccs-select"
        value={selectedCounty ?? ''}
        onChange={(e) => handleCountyChange(e.target.value)}
        onFocus={() => setFocusedDropdown('county')}
        onBlur={() => setFocusedDropdown(null)}
        disabled={!selectedState}
      >
        <option value="">All Counties</option>
        {counties.map((county) => (
          <option key={county.name} value={county.name}>
            {county.name}{focusedDropdown === 'county' ? ` (${county.count.toLocaleString()})` : ''}
          </option>
        ))}
      </select>

      {/* City dropdown */}
      <select
        className="ccs-select ccs-select-city"
        value={selectedCity ?? ''}
        onChange={(e) => handleCityChange(e.target.value)}
        onFocus={() => setFocusedDropdown('city')}
        onBlur={() => setFocusedDropdown(null)}
        disabled={!selectedCounty}
      >
        <option value="">Select City</option>
        {cities.map((city) => (
          <option key={city.name} value={city.name}>
            {city.name}{focusedDropdown === 'city' ? ` (${city.count.toLocaleString()})` : ''}
          </option>
        ))}
      </select>
    </div>
  );
}
