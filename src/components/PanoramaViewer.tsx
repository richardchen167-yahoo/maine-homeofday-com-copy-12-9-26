import { useEffect, useRef, useState } from 'react';
import { Maximize2, Compass, RotateCw } from 'lucide-react';
import { loadGooglePlacesLibrary } from '../utils/stateResolver';

interface PanoramaViewerProps {
  lat: number;
  lng: number;
  onUnavailable?: () => void;
}

export async function checkPanoramaAvailability(lat: number, lng: number): Promise<boolean> {
  try {
    await loadGooglePlacesLibrary();
    const maps = (window.google as any)?.maps;
    if (!maps?.StreetViewPanorama || !maps.event) return false;

    const container = document.createElement('div');
    container.style.position = 'fixed';
    container.style.left = '-10000px';
    container.style.top = '0';
    container.style.width = '1px';
    container.style.height = '1px';
    document.body.appendChild(container);

    return await new Promise<boolean>((resolve) => {
      let settled = false;
      let panorama: any = null;
      let statusListener: any = null;
      const timer = window.setTimeout(() => settle(false), 4000);

      function settle(available: boolean): void {
        if (settled) return;
        settled = true;
        window.clearTimeout(timer);
        if (statusListener && maps.event) maps.event.removeListener(statusListener);
        if (panorama && maps.event) maps.event.clearInstanceListeners(panorama);
        container.remove();
        resolve(available);
      }

      try {
        panorama = new maps.StreetViewPanorama(container, {
          position: { lat, lng },
          visible: false,
        });
        statusListener = maps.event.addListener(panorama, 'status_changed', () => {
          const status = typeof panorama.getStatus === 'function' ? panorama.getStatus() : null;
          if (status) settle(status === 'OK');
        });
        const status = typeof panorama.getStatus === 'function' ? panorama.getStatus() : null;
        if (status) settle(status === 'OK');
      } catch {
        settle(false);
      }
    });
  } catch {
    return false;
  }
}

export default function PanoramaViewer({ lat, lng, onUnavailable }: PanoramaViewerProps) {
  const containerRef = useRef<HTMLDivElement>(null);
  const panoRef = useRef<any>(null);
  const [isReady, setIsReady] = useState(false);
  const [heading, setHeading] = useState(0);
  const [pitch, setPitch] = useState(5);
  const unavailableRef = useRef(false);

  useEffect(() => {
    let cancelled = false;
    unavailableRef.current = false;

    const reportUnavailable = () => {
      if (cancelled || unavailableRef.current) return;
      unavailableRef.current = true;
      setIsReady(false);
      onUnavailable?.();
    };

    loadGooglePlacesLibrary().then(() => {
      if (cancelled || !containerRef.current) return;

      const maps = (window.google as any)?.maps;
      if (!maps?.StreetViewPanorama || !maps.event || !containerRef.current) {
        reportUnavailable();
        return;
      }

      const panorama = new maps.StreetViewPanorama(
        containerRef.current,
        {
          position: { lat, lng },
          pov: { heading: 0, pitch: 5 },
          zoom: 0,
          motionControl: true,
          linksControl: true,
          panControl: true,
          zoomControl: true,
          addressControl: true,
          fullscreenControl: true,
          enableCloseButton: false,
          scrollwheel: true,
          disableDefaultUI: false,
          showRoadLabels: true,
        }
      );

      panoRef.current = panorama;

      const povListener = maps.event.addListener(
        panorama,
        'pov_changed',
        () => {
          const pov = panorama.getPov();
          setHeading(Math.round(pov.heading));
          setPitch(Math.round(pov.pitch));
        }
      );

      const positionListener = maps.event.addListener(
        panorama,
        'position_changed',
        () => {
          const pos = panorama.getPosition();
          if (pos) {
            panorama.setPosition(pos);
          }
        }
      );

      const statusListener = maps.event.addListener(
        panorama,
        'status_changed',
        () => {
          const status = typeof panorama.getStatus === 'function' ? panorama.getStatus() : null;
          if (status && status !== 'OK') reportUnavailable();
        }
      );

      setIsReady(true);

      return () => {
        maps.event.removeListener(povListener);
        maps.event.removeListener(positionListener);
        maps.event.removeListener(statusListener);
      };
    }).catch(() => {
      reportUnavailable();
    });

    return () => {
      cancelled = true;
      const maps = (window.google as any)?.maps;
      if (panoRef.current && maps?.event) {
        maps.event.clearInstanceListeners(panoRef.current);
      }
    };
  }, [lat, lng]);

  const headingDirs = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
  const normalizedHeading = ((heading % 360) + 360) % 360;
  const dirIndex = Math.round(normalizedHeading / 45) % 8;
  const compassDir = headingDirs[dirIndex];

  const triggerFullscreen = () => {
    const el = containerRef.current;
    if (!el) return;
    if (el.requestFullscreen) el.requestFullscreen();
  };

  const rotateRight = () => {
    if (!panoRef.current) return;
    const current = panoRef.current.getPov();
    panoRef.current.setPov({ heading: current.heading + 45, pitch: current.pitch });
  };

  return (
    <div className="relative w-full h-full group">
      {!isReady && (
        <div className="absolute inset-0 skeleton-shimmer rounded-2xl flex items-center justify-center">
          <p className="text-ink-300 font-body text-sm animate-pulse">Loading panorama…</p>
        </div>
      )}

      <div ref={containerRef} className="pano-container h-full w-full rounded-2xl overflow-hidden" />

      {/* Overlay controls */}
      <div className="absolute top-4 left-4 flex items-center gap-2 pointer-events-none">
        <div className="flex items-center gap-2 bg-ink-950/80 backdrop-blur-md text-white px-3 py-2 rounded-lg shadow-lg pointer-events-auto">
          <Compass className="w-4 h-4 text-emerald-400" />
          <span className="font-display text-sm font-medium tabular-nums">
            {compassDir} {normalizedHeading}°
          </span>
          <span className="text-ink-400">|</span>
          <span className="font-body text-xs text-ink-300 tabular-nums">P {pitch}°</span>
        </div>
      </div>

      <div className="absolute top-4 right-4 flex items-center gap-2">
        <button
          onClick={rotateRight}
          className="flex items-center gap-2 bg-ink-950/80 backdrop-blur-md text-white px-3 py-2 rounded-lg shadow-lg hover:bg-ink-800/90 transition-colors"
          title="Rotate 45° right"
        >
          <RotateCw className="w-4 h-4" />
          <span className="font-body text-xs hidden sm:inline">Rotate</span>
        </button>
        <button
          onClick={triggerFullscreen}
          className="flex items-center gap-2 bg-ink-950/80 backdrop-blur-md text-white px-3 py-2 rounded-lg shadow-lg hover:bg-ink-800/90 transition-colors"
          title="Fullscreen"
        >
          <Maximize2 className="w-4 h-4" />
          <span className="font-body text-xs hidden sm:inline">Fullscreen</span>
        </button>
      </div>
    </div>
  );
}
