import { useMemo } from 'react';
import { formatDateDisplay, formatDateMobile } from '../utils/DateUtils';
import { StateListingUrl, RankedLocation } from '../lib/supabase';

interface Props {
  selectedDate: string;
  stateListingUrls: StateListingUrl[];
  rankedLocations: RankedLocation[];
}

export default function Box1({ selectedDate, stateListingUrls }: Props) {
  const totalHomes = useMemo(() => {
    const total = stateListingUrls.reduce((sum, state) => sum + state.parsedCount, 0);
    return total > 0 ? total.toLocaleString() : null;
  }, [stateListingUrls]);

  return (
    <div className="aod-box my-2">
      <div className="box1-row">
        {/* Logo */}
        <div className="box1-section" style={{ borderRight: '2px solid #f0e6d4', maxWidth: '38%' }}>
          <a href="https://homeofday.com" aria-label="Go to Homeofday.com">
            <img
              src="/HomeofDay_Website.png"
              alt="HomesofDay"
              className="box1-logo"
              onError={(e) => {
                const t = e.currentTarget;
                t.style.display = 'none';
                const span = document.createElement('span');
                span.textContent = '🏠';
                span.style.fontSize = '38px';
                t.parentNode?.appendChild(span);
              }}
            />
          </a>
        </div>

        {/* Date */}
        <div className="box1-section" style={{ borderRight: '2px solid #f0e6d4', flexDirection: 'column', gap: 0 }}>
          {/* Desktop */}
          <span
            className="box1-date-full"
            style={{ fontSize: '13px', fontWeight: 700, color: '#78350f', textAlign: 'center', lineHeight: 1.2 }}
          >
            {formatDateDisplay(selectedDate)}
          </span>
          {/* Mobile */}
          <span
            className="box1-date-short"
            style={{ fontSize: '14px', fontWeight: 700, color: '#78350f', textAlign: 'center' }}
          >
            {formatDateMobile(selectedDate)}
          </span>
        </div>

        {/* Total Available Records Counter */}
        <div className="box1-section" style={{ flexDirection: 'column', gap: 0 }}>
          <span
            className="box1-countdown-label"
            style={{
              fontSize: '10px',
              color: '#a16207',
              textAlign: 'center',
              letterSpacing: '0.04em',
              textTransform: 'uppercase',
            }}
          >
            Homes Available
          </span>
          <span
            style={{
              fontSize: '15px',
              fontWeight: 800,
              color: '#b45309',
              letterSpacing: '0.02em',
              fontVariantNumeric: 'tabular-nums',
              textAlign: 'center',
            }}
          >
            {totalHomes ? `${totalHomes} Homes!` : '—'}
          </span>
        </div>
      </div>
    </div>
  );
}
