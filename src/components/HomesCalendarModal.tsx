import { useEffect, useState } from 'react';
import { supabase } from '../lib/supabase';
import { getTodayEST } from '../utils/DateUtils';

interface Props {
  selectedDate: string;
  onSelectDate: (date: string) => void;
  onClose: () => void;
}

function getMonthDays(year: number, month: number) {
  return new Date(year, month + 1, 0).getDate();
}

function getFirstDayOfWeek(year: number, month: number) {
  return new Date(year, month, 1).getDay();
}

export default function HomesCalendarModal({ selectedDate, onSelectDate, onClose }: Props) {
  const today = getTodayEST();
  const [viewYear, setViewYear] = useState(() => parseInt(selectedDate.slice(0, 4)));
  const [viewMonth, setViewMonth] = useState(() => parseInt(selectedDate.slice(5, 7)) - 1);
  const [contentDates, setContentDates] = useState<Set<string>>(new Set());
  const [photoDates, setPhotoDates] = useState<Set<string>>(new Set());
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    (async () => {
      setLoading(true);
      const [{ data: all }, { data: photos }] = await Promise.all([
        supabase.from('homes1').select('date').lte('date', today),
        supabase.from('homes1').select('date').not('image_url', 'is', null).lte('date', today),
      ]);
      if (all) setContentDates(new Set(all.map((r) => r.date)));
      if (photos) setPhotoDates(new Set(photos.map((r) => r.date)));
      // All other sources (homes2-4, state tables) have no date but are always available.
      // Mark every day up to today as having content+photo.
      const fillDates = new Set<string>();
      const now = new Date(today);
      for (let y = now.getFullYear(); y >= now.getFullYear() - 1; y--) {
        for (let m = 0; m < 12; m++) {
          const days = new Date(y, m + 1, 0).getDate();
          for (let d = 1; d <= days; d++) {
            const ds = `${y}-${String(m + 1).padStart(2, '0')}-${String(d).padStart(2, '0')}`;
            if (ds <= today) fillDates.add(ds);
          }
        }
      }
      setContentDates((prev) => new Set([...prev, ...fillDates]));
      setPhotoDates((prev) => new Set([...prev, ...fillDates]));
      setLoading(false);
    })();
  }, []);

  const monthName = new Date(viewYear, viewMonth, 1).toLocaleDateString('en-US', {
    month: 'long',
    year: 'numeric',
  });

  function prevMonth() {
    if (viewMonth === 0) { setViewYear(y => y - 1); setViewMonth(11); }
    else setViewMonth(m => m - 1);
  }

  function nextMonth() {
    const now = new Date(today);
    if (viewYear > now.getFullYear() || (viewYear === now.getFullYear() && viewMonth >= now.getMonth())) return;
    if (viewMonth === 11) { setViewYear(y => y + 1); setViewMonth(0); }
    else setViewMonth(m => m + 1);
  }

  const daysInMonth = getMonthDays(viewYear, viewMonth);
  const firstDay = getFirstDayOfWeek(viewYear, viewMonth);

  function dayStr(d: number) {
    return `${viewYear}-${String(viewMonth + 1).padStart(2, '0')}-${String(d).padStart(2, '0')}`;
  }

  return (
    <div
      style={{
        position: 'fixed', inset: 0, zIndex: 200,
        background: 'rgba(0,0,0,0.5)',
        display: 'flex', alignItems: 'center', justifyContent: 'center',
        padding: '16px',
      }}
      onClick={onClose}
    >
      <div
        style={{
          background: '#fdfbf7',
          border: '4px solid #b45309',
          borderRadius: '16px',
          padding: '20px',
          maxWidth: '340px',
          width: '100%',
        }}
        onClick={(e) => e.stopPropagation()}
      >
        {/* Header */}
        <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: '14px' }}>
          <button className="box2-btn" onClick={prevMonth}>◀</button>
          <span style={{ fontWeight: 700, color: '#78350f', fontSize: '15px' }}>{monthName}</span>
          <button className="box2-btn" onClick={nextMonth}>▶</button>
        </div>

        {loading ? (
          <div style={{ textAlign: 'center', padding: '30px', color: '#a16207' }}>Loading…</div>
        ) : (
          <>
            {/* Day-of-week headers */}
            <div style={{ display: 'grid', gridTemplateColumns: 'repeat(7, 1fr)', gap: '2px', marginBottom: '4px' }}>
              {['Su','Mo','Tu','We','Th','Fr','Sa'].map(d => (
                <div key={d} style={{ textAlign: 'center', fontSize: '11px', fontWeight: 700, color: '#a16207', padding: '4px 0' }}>{d}</div>
              ))}
            </div>
            {/* Days */}
            <div style={{ display: 'grid', gridTemplateColumns: 'repeat(7, 1fr)', gap: '3px' }}>
              {/* Empty cells before first day */}
              {Array.from({ length: firstDay }).map((_, i) => (
                <div key={`e${i}`} />
              ))}
              {Array.from({ length: daysInMonth }).map((_, i) => {
                const d = i + 1;
                const ds = dayStr(d);
                const hasContent = contentDates.has(ds);
                const hasPhoto = photoDates.has(ds);
                const isToday = ds === today;
                const isSelected = ds === selectedDate;
                const isFuture = ds > today;

                let cls = 'calendar-day';
                if (hasContent) cls += ' has-content';
                if (isSelected) cls += ' selected';
                else if (isToday) cls += ' today';
                if (isFuture || !hasContent) cls += ' disabled';

                return (
                  <div
                    key={d}
                    className={cls}
                    style={{ fontSize: '13px', position: 'relative' }}
                    onClick={() => {
                      if (hasContent && !isFuture) {
                        onSelectDate(ds);
                        onClose();
                      }
                    }}
                  >
                    {d}
                    {hasPhoto && (
                      <span style={{
                        position: 'absolute', bottom: 1, right: 2,
                        fontSize: '7px', lineHeight: 1, color: '#0369a1',
                        fontWeight: 900,
                      }}>📷</span>
                    )}
                  </div>
                );
              })}
            </div>
          </>
        )}

        <div style={{ textAlign: 'center', marginTop: '10px', fontSize: '11px', color: '#a16207' }}>
          📷 = Street View photo available
        </div>
        <div style={{ textAlign: 'center', marginTop: '10px' }}>
          <button className="action-btn" onClick={onClose} style={{ fontSize: '13px' }}>Close</button>
        </div>
      </div>
    </div>
  );
}
