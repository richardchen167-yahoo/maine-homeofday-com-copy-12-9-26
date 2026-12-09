import { HomeEntry } from '../lib/supabase';

interface Props {
  entry: HomeEntry;
  onClose: () => void;
}

export default function ShareModal({ entry, onClose }: Props) {
  async function handleNativeShare() {
    const shareData = {
      title: 'HomesofDay.com — Daily Home Insight',
      text: `${entry.content}\n\nDiscover more at HomesofDay.com`,
      url: 'https://homesofday.com',
    };

    if (navigator.share) {
      try {
        await navigator.share(shareData);
        onClose();
      } catch { /* user cancelled */ }
    } else {
      const text = `${entry.content}\n\nDiscover more at https://homesofday.com`;
      navigator.clipboard?.writeText(text);
      alert('Copied to clipboard!');
      onClose();
    }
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
          padding: '24px',
          maxWidth: '420px',
          width: '100%',
        }}
        onClick={(e) => e.stopPropagation()}
      >
        <h3 style={{ margin: '0 0 12px', color: '#78350f', fontSize: '18px', fontWeight: 700 }}>
          🏠 Share Home Insight
        </h3>
        <p style={{ margin: '0 0 16px', fontSize: '14px', color: '#1c1917', lineHeight: 1.6 }}>
          {entry.content.slice(0, 120)}{entry.content.length > 120 ? '…' : ''}
        </p>
        <div style={{ display: 'flex', gap: '10px', justifyContent: 'center' }}>
          <button className="action-btn primary" onClick={handleNativeShare}>
            📤 Share Now
          </button>
          <button className="action-btn" onClick={onClose}>
            Cancel
          </button>
        </div>
      </div>
    </div>
  );
}
