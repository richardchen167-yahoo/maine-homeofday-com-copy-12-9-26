import { useState, useEffect, useRef } from 'react';
import { HomeEntry, LocationFilter, countHomesForLocation, generateStreetViewUrls, supabaseUrl, supabaseAnonKey } from '../lib/supabase';
import { normalizeSubcat, cityWithState } from '../utils/DateUtils';
import AreaInfo from './AreaInfo';
import StateMap from './StateMap';
import PanoramaViewer from './PanoramaViewer';

const CITY_COLORS: Record<string, string> = {
  chicago:     '#0369a1',
  losangeles:  '#dc2626',
  phoenix:     '#d97706',
  seattle:     '#059669',
  detroit:     '#1e40af',
};

function getCityColor(city: string) {
  return CITY_COLORS[normalizeSubcat(city)] ?? '#b45309';
}

interface Props {
  entry: HomeEntry | null;
  selectedDate: string;
  selectedState: string | null;
  selectedCounty: string | null;
  selectedCity: string | null;
  isLoading: boolean;
  noImageryForDate: boolean;
  gameMode: boolean;
  noDataForState: boolean;
  onPrevListing: () => void;
  onNextListing: () => void;
  onNoImagery: (entryId: string) => void;
  listingBrowsing: boolean;
  hasDatedListings: boolean;
  searchNotice: { query: string; distance: number | null; matchedAddress: string | null } | null;
}

const STATIC_HEADINGS = [
  { heading: 0, label: 'North' },
  { heading: 90, label: 'East' },
  { heading: 180, label: 'South' },
  { heading: 270, label: 'West' },
];

type CoordStatus = 'loading' | 'streetview' | 'map' | 'error';

interface StreetViewMetadata {
  status?: string;
}

async function fetchCoordinateImageryStatus(lat: number, lng: number): Promise<CoordStatus> {
  try {
    const response = await fetch(
      `${supabaseUrl}/functions/v1/streetview-image?metadata=1&lat=${encodeURIComponent(lat)}&lon=${encodeURIComponent(lng)}`,
      { headers: { Authorization: `Bearer ${supabaseAnonKey}` } },
    );
    if (!response.ok) return 'error';
    const data = await response.json() as StreetViewMetadata;
    return data.status === 'OK' ? 'streetview' : 'map';
  } catch {
    return 'error';
  }
}

function StaticMap({ lat, lng, entryId, onUnavailable }: { lat: number; lng: number; entryId: string; onUnavailable: () => void }) {
  const [ready, setReady] = useState(false);
  const [failed, setFailed] = useState(false);
  const requestId = useRef(0);

  useEffect(() => {
    const id = ++requestId.current;
    setReady(false);
    setFailed(false);
    const frame = requestAnimationFrame(() => {
      if (id === requestId.current) setReady(true);
    });
    return () => cancelAnimationFrame(frame);
  }, [entryId, lat, lng]);

  return (
    <div style={{ position: 'relative' }}>
      <img
        src={`https://maps.googleapis.com/maps/api/staticmap?center=${lat},${lng}&zoom=16&size=640x360&scale=2&maptype=roadmap&markers=color:red%7C${lat},${lng}`}
        alt={`Map centered on the property coordinates ${lat.toFixed(5)}, ${lng.toFixed(5)}`}
        style={{ width: '100%', height: '120px', objectFit: 'cover', display: failed ? 'none' : 'block', opacity: ready ? 1 : 0 }}
        onLoad={() => setReady(true)}
        onError={() => { setFailed(true); onUnavailable(); }}
      />
      {(!ready || failed) && (
        <div style={{
          height: '120px', display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center',
          gap: 4, background: '#f5f0e8', fontSize: 12, color: '#a16207',
        }}>
          <span>{failed ? 'Map image unavailable' : 'Loading map…'}</span>
          <span style={{ fontSize: 10, color: '#a8a29e' }}>{lat.toFixed(5)}, {lng.toFixed(5)}</span>
        </div>
      )}
      <div style={{
        position: 'absolute', top: 6, left: 8,
        background: 'rgba(0,0,0,0.55)', color: '#fff',
        fontSize: 10, fontWeight: 600, padding: '2px 8px', borderRadius: 4,
      }}>
        Map · no Street View imagery at these coordinates
      </div>
    </div>
  );
}

function StaticCarousel({ lat, lng, entryId, onUnavailable }: { lat: number; lng: number; entryId: string; onUnavailable: () => void }) {
  const [coordStatus, setCoordStatus] = useState<CoordStatus>('loading');
  const [shown, setShown] = useState<number[]>(STATIC_HEADINGS.map((_, i) => i));
  const [idx, setIdx] = useState(0);
  const failedRef = useRef<Set<number>>(new Set());
  const requestId = useRef(0);

  useEffect(() => {
    const id = ++requestId.current;
    setIdx(0);
    failedRef.current = new Set();
    setShown(STATIC_HEADINGS.map((_, i) => i));
    fetchCoordinateImageryStatus(lat, lng).then((status) => {
      if (id === requestId.current) setCoordStatus(status);
    });
  }, [entryId, lat, lng]);

  const urls = generateStreetViewUrls(lat, lng);

  function handleImgError(headingIndex: number) {
    if (failedRef.current.has(headingIndex)) return;
    failedRef.current.add(headingIndex);
    setShown((currentShown) => {
      const remaining = currentShown.filter((i) => i !== headingIndex);
      if (remaining.length === 0) {
        setCoordStatus((s) => (s === 'streetview' ? 'map' : s));
        return currentShown;
      }
      setIdx((currentIdx) => currentIdx >= remaining.length ? 0 : currentIdx);
      return remaining;
    });
  }

  if (coordStatus === 'loading') {
    return (
      <div style={{ height: '120px', display: 'flex', alignItems: 'center', justifyContent: 'center', background: '#fdf8f2' }}>  
        <span style={{ fontSize: 28 }}>⏳</span>
      </div>
    );
  }

  if (coordStatus === 'map' || coordStatus === 'error' || shown.length === 0) {
    return <StaticMap lat={lat} lng={lng} entryId={entryId} onUnavailable={onUnavailable} />;
  }

  const current = STATIC_HEADINGS[shown[idx]];

  return (
    <div style={{ position: 'relative' }}>
      <img
        src={urls[shown[idx]]}
        alt={`Street View facing ${current.label}`}
        style={{ width: '100%', height: '220px', objectFit: 'cover', display: 'block' }}
        onError={() => handleImgError(shown[idx])}
      />
      {shown.length > 1 && (
        <>
          <button
            onClick={() => setIdx(i => (i - 1 + shown.length) % shown.length)}
            style={{
              position: 'absolute', left: 8, top: '50%', transform: 'translateY(-50%)',
              background: 'rgba(0,0,0,0.55)', color: '#fff', border: 'none',
              borderRadius: '50%', width: 34, height: 34, cursor: 'pointer',
              display: 'flex', alignItems: 'center', justifyContent: 'center',
              fontSize: 18, fontWeight: 700, lineHeight: 1,
            }}
            aria-label="Previous street view photo"
          >{'\u2039'}</button>
          <button
            onClick={() => setIdx(i => (i + 1) % shown.length)}
            style={{
              position: 'absolute', right: 8, top: '50%', transform: 'translateY(-50%)',
              background: 'rgba(0,0,0,0.55)', color: '#fff', border: 'none',
              borderRadius: '50%', width: 34, height: 34, cursor: 'pointer',
              display: 'flex', alignItems: 'center', justifyContent: 'center',
              fontSize: 18, fontWeight: 700, lineHeight: 1,
            }}
            aria-label="Next street view photo"
          >{'\u203A'}</button>
        </>
      )}
      <div style={{
        position: 'absolute', bottom: 8, left: 0, right: 0,
        display: 'flex', justifyContent: 'center', gap: 5,
      }}>
        {shown.map((headingIndex) => (
          <button
            key={headingIndex}
            onClick={() => setIdx(shown.indexOf(headingIndex))}
            style={{
              width: 8, height: 8, borderRadius: '50%', border: 'none',
              cursor: 'pointer', padding: 0,
              background: shown[idx] === headingIndex ? 'white' : 'rgba(255,255,255,0.5)',
            }}
            aria-label={`Show ${STATIC_HEADINGS[headingIndex].label} view`}
          />
        ))}
      </div>
      <div style={{
        position: 'absolute', bottom: 8, right: 12,
        background: 'rgba(0,0,0,0.55)', color: '#fff',
        fontSize: 10, fontWeight: 600, padding: '2px 8px', borderRadius: 4,
      }}>
        {current.label} · {idx + 1}/{shown.length}
      </div>
    </div>
  );
}

function PhotoSlider({ urls, entryId }: { urls: (string | null)[]; entryId: string }) {
  const [idx, setIdx] = useState(0);
  const valid = urls.filter((u): u is string => !!u);

  useEffect(() => { setIdx(0); }, [entryId]);

  if (valid.length === 0) return null;

  return (
    <div style={{ margin: '-20px -20px 16px', position: 'relative', borderRadius: '8px 8px 0 0', overflow: 'hidden', height: '220px' }}>
      <img
        src={valid[idx]}
        alt={`Property view ${idx + 1} of ${valid.length}`}
        style={{ width: '100%', height: '220px', objectFit: 'cover', display: 'block' }}
        onError={(e) => { (e.target as HTMLImageElement).parentElement!.style.display = 'none'; }}
      />
      {valid.length > 1 && (
        <>
          <button
            onClick={(e) => { e.stopPropagation(); setIdx(i => (i - 1 + valid.length) % valid.length); }}
            style={{
              position: 'absolute', left: 8, top: '50%', transform: 'translateY(-50%)',
              background: 'rgba(0,0,0,0.45)', color: '#fff', border: 'none',
              borderRadius: '50%', width: 32, height: 32, cursor: 'pointer',
              display: 'flex', alignItems: 'center', justifyContent: 'center',
              fontSize: 18, fontWeight: 700, lineHeight: 1,
            }}
          >‹</button>
          <button
            onClick={(e) => { e.stopPropagation(); setIdx(i => (i + 1) % valid.length); }}
            style={{
              position: 'absolute', right: 8, top: '50%', transform: 'translateY(-50%)',
              background: 'rgba(0,0,0,0.45)', color: '#fff', border: 'none',
              borderRadius: '50%', width: 32, height: 32, cursor: 'pointer',
              display: 'flex', alignItems: 'center', justifyContent: 'center',
              fontSize: 18, fontWeight: 700, lineHeight: 1,
            }}
          >›</button>
          <div style={{
            position: 'absolute', bottom: 8, left: 0, right: 0,
            display: 'flex', justifyContent: 'center', gap: 5,
          }}>
            {valid.map((_, i) => (
              <button
                key={i}
                onClick={(e) => { e.stopPropagation(); setIdx(i); }}
                style={{
                  width: 8, height: 8, borderRadius: '50%', border: 'none',
                  cursor: 'pointer', padding: 0,
                  background: i === idx ? 'white' : 'rgba(255,255,255,0.5)',
                }}
              />
            ))}
          </div>
        </>
      )}
    </div>
  );
}

export default function Box3({ entry, selectedDate, selectedState, selectedCounty, selectedCity, isLoading, noImageryForDate, gameMode, noDataForState, onPrevListing, onNextListing, onNoImagery, listingBrowsing, hasDatedListings, searchNotice }: Props) {
  const [revealed, setRevealed] = useState(false);
  const [countyCount, setCountyCount] = useState<number | null>(null);
  const [counting, setCounting] = useState(false);
  const [streetViewUnavailable, setStreetViewUnavailable] = useState(false);
  const [panoramaUnavailable, setPanoramaUnavailable] = useState(false);

  useEffect(() => {
    setRevealed(false);
    setStreetViewUnavailable(false);
    setPanoramaUnavailable(false);
  }, [entry?.id]);

  useEffect(() => {
    if (entry && streetViewUnavailable && panoramaUnavailable) {
      onNoImagery(entry.id);
    }
  }, [entry, streetViewUnavailable, panoramaUnavailable, onNoImagery]);

  useEffect(() => {
    let isMounted = true;
    async function fetchCountyCount() {
      const city = selectedCity;
      const state = selectedState ?? entry?.state;
      const countyName = selectedCounty ?? entry?.county_name;
      if (!city && !state) {
        if (isMounted) setCountyCount(null);
        return;
      }
      setCounting(true);
      const location: LocationFilter = {
        state: state ?? null,
        county_name: countyName ?? null,
        city: city ?? null,
      };
      const count = await countHomesForLocation(location);
      if (isMounted) {
        setCountyCount(count);
        setCounting(false);
      }
    }
    fetchCountyCount();
    return () => { isMounted = false; };
  }, [entry?.id, selectedState, selectedCounty, selectedCity]);

  const cityColor = entry ? getCityColor(entry.county) : '#b45309';

  function renderContent() {
    if (!entry) return null;

    if (gameMode && !revealed) {
      return (
        <div className="content-reveal" style={{ textAlign: 'center', padding: '10px 0' }}>
          <div style={{ fontSize: 28, marginBottom: 10 }}>🏡</div>
          <p style={{ margin: '0 0 6px', fontSize: 15, fontWeight: 700, color: '#78350f' }}>
            Today's Home Knowledge Challenge
          </p>
          <p style={{ margin: '0 0 16px', fontSize: 13, color: '#a16207' }}>
            What can you guess about today's featured property before the reveal?
          </p>
          <button
            className="action-btn primary"
            onClick={() => setRevealed(true)}
            style={{ fontSize: '14px', padding: '10px 28px' }}
          >
            🔍 Reveal
          </button>
        </div>
      );
    }

    return (
      <div className="content-reveal">
        {entry.latitude == null || entry.longitude == null ? (
          <PhotoSlider
            urls={[entry.image_url, entry.image_url2, entry.image_url3]}
            entryId={entry.id}
          />
        ) : null}
        <p style={{ margin: 0, fontSize: '15px', lineHeight: '1.75', color: '#1c1917' }}>
          {entry.content}
        </p>
      </div>
    );
  }

  return (
    <div className="p-4">
      {/* Single header line: date | count + location badge */}
      <div style={{
        display: 'flex', alignItems: 'center', justifyContent: 'space-between',
        marginBottom: '14px', gap: '6px',
      }}>
        <span style={{ fontSize: '13px', color: '#92400e', fontWeight: 600, flexShrink: 0 }}>
          📅 {selectedDate}
        </span>

        <div style={{ display: 'flex', alignItems: 'center', gap: '6px', marginLeft: 'auto' }}>
          {counting && (
            <span style={{ fontSize: '11px', fontWeight: 600, color: '#a16207', fontStyle: 'italic' }}>
              Counting...
            </span>
          )}
          {!counting && countyCount !== null && (
            <span style={{ fontSize: '11px', fontWeight: 700, color: '#78350f' }}>
              {countyCount.toLocaleString()} available
            </span>
          )}
          {entry && (
            <span style={{
              fontSize: '12px', fontWeight: 700, color: cityColor,
              background: `${cityColor}18`, border: `1.5px solid ${cityColor}40`,
              borderRadius: '8px', padding: '3px 10px',
              whiteSpace: 'nowrap',
            }}>
              📍 {cityWithState(entry.county, entry.state, entry.county_name)}
            </span>
          )}
          {/* Previous / Next listing arrows — browse same-date listings with coordinates */}
          {entry && !gameMode && !entry.isGoogleAddress && (
            <div style={{ display: 'flex', gap: '2px', marginLeft: '4px' }}>
              <button
                onClick={onPrevListing}
                disabled={listingBrowsing || !hasDatedListings}
                title={hasDatedListings ? 'Previous listing for this date' : 'No additional listings for this date'}
                style={{
                  background: 'rgba(180,83,9,0.1)', border: '1px solid rgba(180,83,9,0.3)',
                  borderRadius: '6px', cursor: listingBrowsing || !hasDatedListings ? 'default' : 'pointer',
                  opacity: listingBrowsing || !hasDatedListings ? 0.4 : 1,
                  padding: '2px 8px', fontSize: 14, fontWeight: 700, color: '#78350f',
                  lineHeight: 1, display: 'flex', alignItems: 'center',
                }}
              >‹</button>
              <button
                onClick={onNextListing}
                disabled={listingBrowsing || !hasDatedListings}
                title={hasDatedListings ? 'Next listing for this date' : 'No additional listings for this date'}
                style={{
                  background: 'rgba(180,83,9,0.1)', border: '1px solid rgba(180,83,9,0.3)',
                  borderRadius: '6px', cursor: listingBrowsing || !hasDatedListings ? 'default' : 'pointer',
                  opacity: listingBrowsing || !hasDatedListings ? 0.4 : 1,
                  padding: '2px 8px', fontSize: 14, fontWeight: 700, color: '#78350f',
                  lineHeight: 1, display: 'flex', alignItems: 'center',
                }}
              >›</button>
            </div>
          )}
        </div>
      </div>

      {/* Content Area */}
      <div style={{
        minHeight: '72px', borderRadius: '10px',
        background: '#fdf8f2', border: '1.5px solid #f0e6d4',
        padding: '14px 16px', marginBottom: '14px',
      }}>
        {isLoading ? (
          <div style={{ display: 'flex', flexDirection: 'column', justifyContent: 'center', alignItems: 'center', gap: '8px', minHeight: '72px' }}>
            <span style={{ fontSize: 24 }}>⏳</span>
            <span style={{ fontSize: 13, color: '#92400e', fontWeight: 700 }}>Finding the next home listing</span>
          </div>
        ) : noDataForState ? (
          <div style={{ textAlign: 'center', padding: '24px 12px' }}>
            <p style={{ fontSize: 15, fontWeight: 700, color: '#78350f', margin: '0 0 6px' }}>
              {selectedState ? selectedState : 'This state'} is coming soon
            </p>
            <p style={{ fontSize: 13, color: '#a16207', margin: 0, lineHeight: 1.6 }}>
              Listings for {selectedState ? selectedState : 'this state'} are being prepared.
              Please check back shortly.
            </p>
          </div>
        ) : noImageryForDate ? (
          <div style={{ textAlign: 'center', padding: '24px 12px' }}>
            <p style={{ fontSize: 14, fontWeight: 700, color: '#78350f', margin: '0 0 6px' }}>
              No home listing with available imagery was found for this date.
            </p>
            <p style={{ fontSize: 12, color: '#a16207', margin: 0 }}>
              Try another date or location.
            </p>
          </div>
        ) : (
          <>
            {searchNotice && (
              <div style={{
                marginBottom: '16px', padding: '12px 14px', borderRadius: '8px',
                background: '#fff7ed', border: '1px solid #fdba74', color: '#7c2d12',
                fontSize: '13px', lineHeight: 1.5,
              }}>
                {searchNotice.matchedAddress && searchNotice.distance != null
                  ? <>We could not find “{searchNotice.query}”. Here is the nearest address: <strong>{searchNotice.matchedAddress}</strong>, which is {searchNotice.distance.toFixed(2)} miles away.</>
                  : <>We could not find “{searchNotice.query}”, and no nearby address was returned.</>}
              </div>
            )}
            {renderContent()}
          </>
        )}
      </div>

      {/* Static Street View Carousel — labeled "Street View Photos" */}
      {entry && !gameMode && entry.latitude != null && entry.longitude != null && !streetViewUnavailable && (
        <div style={{
          marginBottom: '14px', borderRadius: '10px', overflow: 'hidden',
          border: '1.5px solid #f0e6d4', background: '#fff',
        }}>
          <div style={{
            display: 'flex', alignItems: 'center', gap: '6px',
            padding: '8px 14px', borderBottom: '1px solid #f0e6d4',
            background: '#fdf8f2',
          }}>
            <span style={{ fontSize: 14 }}>{'\u{1F4F7}'}</span>
            <span style={{ fontSize: 12, fontWeight: 800, color: '#78350f', textTransform: 'uppercase', letterSpacing: '0.03em' }}>
              Street View Photos
            </span>
            <span style={{ fontSize: 10, color: '#a16207', marginLeft: 'auto' }}>
              Static images · {STATIC_HEADINGS.length} directions
            </span>
          </div>
          <StaticCarousel
            lat={entry.latitude}
            lng={entry.longitude}
            entryId={entry.id}
            onUnavailable={() => setStreetViewUnavailable(true)}
          />
        </div>
      )}
      {entry && !gameMode && entry.latitude != null && entry.longitude != null && streetViewUnavailable && !panoramaUnavailable && (
        <p style={{ margin: '0 0 14px', color: '#78716c', fontSize: 13, textAlign: 'center' }}>
          Street View photos and map are not available.
        </p>
      )}
      {entry && !gameMode && entry.latitude != null && entry.longitude != null && panoramaUnavailable && !streetViewUnavailable && (
        <p style={{ margin: '0 0 14px', color: '#78716c', fontSize: 13, textAlign: 'center' }}>
          360° Interactive View is not available.
        </p>
      )}
      {entry && !gameMode && entry.latitude != null && entry.longitude != null && streetViewUnavailable && panoramaUnavailable && (
        <p style={{ margin: '0 0 14px', color: '#78716c', fontSize: 13, textAlign: 'center' }}>
          Both Street View photos/map and 360° Interactive View are not available.
        </p>
      )}

      {/* Interactive 360° Street View — labeled "360° Interactive View" */}
      {entry && !gameMode && entry.latitude != null && entry.longitude != null && !panoramaUnavailable && (
        <div style={{
          marginBottom: '14px', borderRadius: '10px', overflow: 'hidden',
          border: '1.5px solid #d4e8df', background: '#fff',
        }}>
          <div style={{
            display: 'flex', alignItems: 'center', gap: '6px',
            padding: '8px 14px', borderBottom: '1px solid #d4e8df',
            background: '#f0fdf8',
          }}>
            <span style={{ fontSize: 14 }}>{'\u{1F310}'}</span>
            <span style={{ fontSize: 12, fontWeight: 800, color: '#065f46', textTransform: 'uppercase', letterSpacing: '0.03em' }}>
              360° Interactive View
            </span>
            <span style={{ fontSize: 10, color: '#059669', marginLeft: 'auto' }}>
              Drag to rotate · Scroll to zoom
            </span>
          </div>
          <div style={{ height: 360 }}>
            <PanoramaViewer
            lat={entry.latitude}
            lng={entry.longitude}
            onUnavailable={() => setPanoramaUnavailable(true)}
          />
          </div>
        </div>
      )}

      {/* State map with property location marked */}
      {entry && !gameMode && entry.latitude != null && entry.longitude != null && entry.state && (
        <StateMap
          latitude={entry.latitude}
          longitude={entry.longitude}
          state={entry.state}
        />
      )}

      {/* Area Information — nearby amenities, weather, neighborhood */}
      {entry && !gameMode && (
        <AreaInfo entry={entry} />
      )}
    </div>
  );
}
