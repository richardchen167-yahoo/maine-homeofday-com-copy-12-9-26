import { useState } from 'react';

interface Props {
  selectedDate: string;
  selectedSubcat: string | null;
  onClose: () => void;
}

export default function EmbedModal({ selectedDate, selectedSubcat, onClose }: Props) {
  const [copied, setCopied] = useState(false);

  const params = new URLSearchParams({ date: selectedDate });
  if (selectedSubcat) params.set('sub', selectedSubcat);

  const embedUrl = `https://homesofday.com?${params.toString()}`;
  const embedCode = `<iframe src="${embedUrl}" width="100%" height="520" frameborder="0" style="border:4px solid #b45309;border-radius:14px;" title="HomesofDay.com"></iframe>`;

  async function copy() {
    await navigator.clipboard.writeText(embedCode);
    setCopied(true);
    setTimeout(() => setCopied(false), 2000);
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
          maxWidth: '480px',
          width: '100%',
        }}
        onClick={(e) => e.stopPropagation()}
      >
        <h3 style={{ margin: '0 0 8px', color: '#78350f', fontSize: '18px', fontWeight: 700 }}>
          🔗 Embed HomesofDay
        </h3>
        <p style={{ margin: '0 0 14px', fontSize: '13px', color: '#6b7280' }}>
          Copy this code and paste it on any webpage to embed a HomesofDay widget.
        </p>
        <textarea
          readOnly
          value={embedCode}
          style={{
            width: '100%', height: '100px', padding: '10px',
            border: '1.5px solid #b45309', borderRadius: '8px',
            fontFamily: 'monospace', fontSize: '11px', color: '#1c1917',
            background: '#fffdf9', resize: 'none', boxSizing: 'border-box',
          }}
          onClick={(e) => (e.target as HTMLTextAreaElement).select()}
        />
        <div style={{ display: 'flex', gap: '10px', justifyContent: 'center', marginTop: '14px' }}>
          <button className="action-btn primary" onClick={copy}>
            {copied ? '✅ Copied!' : '📋 Copy Code'}
          </button>
          <button className="action-btn" onClick={onClose}>Close</button>
        </div>
      </div>
    </div>
  );
}
