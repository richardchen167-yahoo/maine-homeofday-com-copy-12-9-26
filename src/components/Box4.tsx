import { useState } from 'react';
import EmbedModal from './EmbedModal';

interface Props {
  selectedDate: string;
  selectedCity: string | null;
}

export default function Box4({ selectedDate, selectedCity }: Props) {
  const [embedOpen, setEmbedOpen] = useState(false);

  async function handleShare() {
    const shareData = {
      title: 'HomesofDay.com — Daily Home Insight',
      text: `Check out today's homes insight on HomesofDay.com!`,
      url: `https://homesofday.com`,
    };
    if (navigator.share) {
      try {
        await navigator.share(shareData);
      } catch { /* user cancelled */ }
    } else {
      navigator.clipboard?.writeText('https://homesofday.com');
      alert('Link copied to clipboard!');
    }
  }

  return (
    <>
      <hr className="box34-divider" />
      <div className="p-3">
        <div
          style={{
            display: 'flex',
            flexDirection: 'row',
            flexWrap: 'nowrap',
            gap: '6px',
            justifyContent: 'center',
            overflowX: 'auto',
          }}
        >
          {/* LINK */}
          <button
            className="action-btn"
            onClick={() => setEmbedOpen(true)}
            title="Embed HomesofDay on your site"
          >
            🔗 <span style={{ whiteSpace: 'nowrap' }}>Link</span>
          </button>

          {/* EARN */}
          <a
            href="https://allofday.com/Earn.html"
            target="_blank"
            rel="noopener noreferrer"
            className="action-btn"
          >
            💰 <span style={{ whiteSpace: 'nowrap' }}>Earn</span>
          </a>

          {/* SHARE */}
          <button
            className="action-btn primary"
            onClick={handleShare}
            title="Share HomesofDay"
          >
            📤 <span style={{ whiteSpace: 'nowrap' }}>Share Homes</span>
          </button>

          {/* SUPPORT */}
          <a
            href="https://allofday.com/Support.html"
            target="_blank"
            rel="noopener noreferrer"
            className="action-btn"
          >
            ❤️ <span style={{ whiteSpace: 'nowrap' }}>Support</span>
          </a>

          {/* GROW */}
          <a
            href="https://allofday.com/growyourbusiness.html"
            target="_blank"
            rel="noopener noreferrer"
            className="action-btn"
          >
            📈 <span style={{ whiteSpace: 'nowrap' }}>Grow</span>
          </a>
        </div>
      </div>

      {embedOpen && (
        <EmbedModal
          selectedDate={selectedDate}
          selectedSubcat={selectedCity}
          onClose={() => setEmbedOpen(false)}
        />
      )}
    </>
  );
}
