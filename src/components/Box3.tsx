import { useState, useEffect } from 'react';
import { HomeEntry, LocationFilter, countHomesForLocation, generateStreetViewUrls } from '../lib/supabase';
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
  gameMode: boolean;
  noDataForState: boolean;
  onPrevListing: () => void;
  onNextListing: () => void;
  listingBrowsing: boolean;
  searchNotice: { query: string; distance: number | null; matchedAddress: string | null } | null;
}

const STATIC_HEADINGS = [
  { heading: 0, label: 'North' },
  { heading: 90, label: 'East' },
  { heading: 180, label: 'South' },
  { heading: 270, label: 'West' },
];

function StaticCarousel({ lat, lng, entryId }: { lat: number; lng: number; entryId: string }) {
  const [idx, setIdx] = useState(0);
  const urls = generateStreetViewUrls(lat, lng);
  const current = STATIC_HEADINGS[idx];

  useEffect(() => { setIdx(0); }, [entryId]);

  return (
    <div style={{ position: 'relative' }}>
      <img
        src={urls[idx]}
        alt={`Street View facing ${current.label}`}
        style={{ width: '100%', height: '220px', objectFit: 'cover', display: 'block' }}
        onError={(e) => {
          const img = e.target as HTMLImageElement;
          img.style.opacity = '0.3';
          img.alt = 'No Street View available for this location';
        }}
      />
      {urls.length > 1 && (
        <>
          <button
            onClick={() => setIdx(i => (i - 1 + urls.length) % urls.length)}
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
            onClick={() => setIdx(i => (i + 1) % urls.length)}
            style={{
              position: 'absolute', right: 8, top: '50%', transform: 'translateY(-50%)',
              background: 'rgba(0,0,0,0.55)', color: '#fff', border: 'none',
              borderRadius: '50%', width: 34, height: 34, cursor: 'pointer',
              display: 'flex', alignItems: 'center', justifyContent: 'center',
              fontSize: 18, fontWeight: 700, lineHeight: 1,
            }}
            aria-label="Next street view photo"
          >{'\u203A'}</button>
          <div style={{
            position: 'absolute', bottom: 8, left: 0, right: 0,
            display: 'flex', justifyContent: 'center', gap: 5,
          }}>
            {urls.map((_, i) => (
              <button
                key={i}
                onClick={() => setIdx(i)}
                style={{
                  width: 8, height: 8, borderRadius: '50%', border: 'none',
                  cursor: 'pointer', padding: 0,
                  background: i === idx ? 'white' : 'rgba(255,255,255,0.5)',
                }}
                aria-label={`Show ${STATIC_HEADINGS[i].label} view`}
              />
            ))}
          </div>
          <div style={{
            position: 'absolute', bottom: 8, right: 12,
            background: 'rgba(0,0,0,0.55)', color: '#fff',
            fontSize: 10, fontWeight: 600, padding: '2px 8px', borderRadius: 4,
          }}>
            {current.label} · {idx + 1}/{urls.length}
          </div>
        </>
      )}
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

export default function Box3({ entry, selectedDate, selectedState, selectedCounty, selectedCity, isLoading, gameMode, noDataForState, onPrevListing, onNextListing, listingBrowsing, searchNotice }: Props) {
  const [revealed, setRevealed] = useState(false);
  const [countyCount, setCountyCount] = useState<number | null>(null);
  const [counting, setCounting] = useState(false);

  useEffect(() => {
    setRevealed(false);
  }, [entry?.id]);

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
          {/* Previous / Next listing arrows — only for database entries */}
          {entry && !gameMode && !entry.isGoogleAddress && (
            <div style={{ display: 'flex', gap: '2px', marginLeft: '4px' }}>
              <button
                onClick={onPrevListing}
                disabled={listingBrowsing}
                title="Previous listing in this county"
                style={{
                  background: 'rgba(180,83,9,0.1)', border: '1px solid rgba(180,83,9,0.3)',
                  borderRadius: '6px', cursor: listingBrowsing ? 'wait' : 'pointer',
                  padding: '2px 8px', fontSize: 14, fontWeight: 700, color: '#78350f',
                  lineHeight: 1, display: 'flex', alignItems: 'center',
                }}
              >‹</button>
              <button
                onClick={onNextListing}
                disabled={listingBrowsing}
                title="Next listing in this county"
                style={{
                  background: 'rgba(180,83,9,0.1)', border: '1px solid rgba(180,83,9,0.3)',
                  borderRadius: '6px', cursor: listingBrowsing ? 'wait' : 'pointer',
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
        minHeight: '120px', borderRadius: '10px',
        background: '#fdf8f2', border: '1.5px solid #f0e6d4',
        padding: '20px', marginBottom: '14px',
      }}>
        {isLoading ? (
          <div style={{ display: 'flex', justifyContent: 'center', alignItems: 'center', height: '80px' }}>
            <span style={{ fontSize: 28 }}>⏳</span>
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
      {entry && !gameMode && entry.latitude != null && entry.longitude != null && (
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
          <StaticCarousel lat={entry.latitude} lng={entry.longitude} entryId={entry.id} />
        </div>
      )}

      {/* Interactive 360° Street View — labeled "360° Interactive View" */}
      {entry && !gameMode && entry.latitude != null && entry.longitude != null && (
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
            <PanoramaViewer lat={entry.latitude} lng={entry.longitude} />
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
