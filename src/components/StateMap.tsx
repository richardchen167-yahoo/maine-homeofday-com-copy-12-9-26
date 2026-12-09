import { useEffect, useRef, useState } from 'react';

interface Props {
  latitude: number;
  longitude: number;
  state: string;
}

interface StateBounds {
  minLat: number;
  maxLat: number;
  minLon: number;
  maxLon: number;
  name: string;
}

interface Topology {
  arcs: [number, number][][];
  transform?: { scale: [number, number]; translate: [number, number] };
  objects?: {
    states?: {
      geometries?: Array<{
        id?: string | number;
        properties?: { name?: string };
        arcs?: number[][] | number[][][];
        type?: string;
      }>;
    };
  };
}

const STATE_BOUNDS: Record<string, StateBounds> = {
  AL: { name: 'Alabama', minLat: 30.2, maxLat: 35.0, minLon: -88.5, maxLon: -84.9 },
  AK: { name: 'Alaska', minLat: 55.0, maxLat: 71.4, minLon: -180.0, maxLon: -130.0 },
  AZ: { name: 'Arizona', minLat: 31.3, maxLat: 37.0, minLon: -114.8, maxLon: -109.0 },
  AR: { name: 'Arkansas', minLat: 33.0, maxLat: 36.5, minLon: -94.6, maxLon: -89.6 },
  CA: { name: 'California', minLat: 32.5, maxLat: 42.0, minLon: -124.4, maxLon: -114.1 },
  CO: { name: 'Colorado', minLat: 37.0, maxLat: 41.0, minLon: -109.0, maxLon: -102.0 },
  CT: { name: 'Connecticut', minLat: 40.9, maxLat: 42.1, minLon: -73.7, maxLon: -71.8 },
  DE: { name: 'Delaware', minLat: 38.4, maxLat: 39.8, minLon: -75.8, maxLon: -75.0 },
  FL: { name: 'Florida', minLat: 24.5, maxLat: 31.0, minLon: -87.6, maxLon: -80.0 },
  GA: { name: 'Georgia', minLat: 30.3, maxLat: 35.0, minLon: -85.6, maxLon: -80.8 },
  HI: { name: 'Hawaii', minLat: 18.8, maxLat: 22.3, minLon: -160.3, maxLon: -154.8 },
  IA: { name: 'Iowa', minLat: 40.4, maxLat: 43.5, minLon: -96.6, maxLon: -90.1 },
  ID: { name: 'Idaho', minLat: 42.0, maxLat: 49.0, minLon: -117.2, maxLon: -111.0 },
  IL: { name: 'Illinois', minLat: 37.0, maxLat: 42.5, minLon: -91.5, maxLon: -87.5 },
  IN: { name: 'Indiana', minLat: 37.8, maxLat: 41.8, minLon: -88.1, maxLon: -84.8 },
  KS: { name: 'Kansas', minLat: 37.0, maxLat: 40.0, minLon: -102.0, maxLon: -94.6 },
  KY: { name: 'Kentucky', minLat: 36.5, maxLat: 39.1, minLon: -89.6, maxLon: -82.0 },
  LA: { name: 'Louisiana', minLat: 28.9, maxLat: 33.0, minLon: -94.0, maxLon: -88.8 },
  MA: { name: 'Massachusetts', minLat: 41.2, maxLat: 42.9, minLon: -73.5, maxLon: -69.9 },
  MD: { name: 'Maryland', minLat: 38.0, maxLat: 39.7, minLon: -79.5, maxLon: -75.0 },
  ME: { name: 'Maine', minLat: 43.0, maxLat: 47.5, minLon: -71.1, maxLon: -66.9 },
  MI: { name: 'Michigan', minLat: 41.7, maxLat: 48.3, minLon: -90.4, maxLon: -82.4 },
  MN: { name: 'Minnesota', minLat: 43.5, maxLat: 49.4, minLon: -97.2, maxLon: -89.5 },
  MO: { name: 'Missouri', minLat: 36.0, maxLat: 40.6, minLon: -95.8, maxLon: -89.1 },
  MT: { name: 'Montana', minLat: 44.4, maxLat: 49.0, minLon: -116.1, maxLon: -104.0 },
  NC: { name: 'North Carolina', minLat: 33.8, maxLat: 36.6, minLon: -84.3, maxLon: -75.5 },
  ND: { name: 'North Dakota', minLat: 45.9, maxLat: 49.0, minLon: -104.0, maxLon: -96.6 },
  NE: { name: 'Nebraska', minLat: 40.0, maxLat: 43.0, minLon: -104.1, maxLon: -95.3 },
  NJ: { name: 'New Jersey', minLat: 38.9, maxLat: 41.4, minLon: -75.6, maxLon: -73.9 },
  NM: { name: 'New Mexico', minLat: 31.3, maxLat: 37.0, minLon: -109.1, maxLon: -103.0 },
  NV: { name: 'Nevada', minLat: 35.0, maxLat: 42.0, minLon: -120.0, maxLon: -114.0 },
  NY: { name: 'New York', minLat: 40.5, maxLat: 45.0, minLon: -79.8, maxLon: -71.9 },
  OH: { name: 'Ohio', minLat: 38.4, maxLat: 42.0, minLon: -84.8, maxLon: -80.5 },
  OK: { name: 'Oklahoma', minLat: 33.6, maxLat: 37.0, minLon: -103.0, maxLon: -94.4 },
  OR: { name: 'Oregon', minLat: 42.0, maxLat: 46.3, minLon: -124.7, maxLon: -116.5 },
  PA: { name: 'Pennsylvania', minLat: 39.7, maxLat: 42.3, minLon: -80.5, maxLon: -74.7 },
  RI: { name: 'Rhode Island', minLat: 41.1, maxLat: 42.1, minLon: -71.9, maxLon: -71.1 },
  SC: { name: 'South Carolina', minLat: 32.0, maxLat: 35.2, minLon: -83.4, maxLon: -78.5 },
  SD: { name: 'South Dakota', minLat: 42.5, maxLat: 46.0, minLon: -104.1, maxLon: -96.4 },
  TN: { name: 'Tennessee', minLat: 34.9, maxLat: 36.7, minLon: -90.3, maxLon: -81.6 },
  TX: { name: 'Texas', minLat: 25.8, maxLat: 36.5, minLon: -106.7, maxLon: -93.5 },
  UT: { name: 'Utah', minLat: 37.0, maxLat: 42.0, minLon: -114.1, maxLon: -109.0 },
  VT: { name: 'Vermont', minLat: 42.7, maxLat: 45.1, minLon: -73.5, maxLon: -71.4 },
  VA: { name: 'Virginia', minLat: 36.5, maxLat: 39.5, minLon: -83.7, maxLon: -75.2 },
  WA: { name: 'Washington', minLat: 45.5, maxLat: 49.0, minLon: -124.8, maxLon: -116.9 },
  WI: { name: 'Wisconsin', minLat: 42.5, maxLat: 47.1, minLon: -92.9, maxLon: -86.8 },
  WV: { name: 'West Virginia', minLat: 37.2, maxLat: 40.7, minLon: -82.6, maxLon: -77.7 },
  WY: { name: 'Wyoming', minLat: 41.0, maxLat: 45.0, minLon: -111.1, maxLon: -104.0 },
};

const FIPS_TO_STATE: Record<string, string> = {
  '01': 'AL', '02': 'AK', '04': 'AZ', '05': 'AR', '06': 'CA', '08': 'CO', '09': 'CT', '10': 'DE',
  '12': 'FL', '13': 'GA', '15': 'HI', '16': 'ID', '17': 'IL', '18': 'IN', '19': 'IA', '20': 'KS',
  '21': 'KY', '22': 'LA', '23': 'ME', '24': 'MD', '25': 'MA', '26': 'MI', '27': 'MN', '28': 'MS',
  '29': 'MO', '30': 'MT', '31': 'NE', '32': 'NV', '33': 'NH', '34': 'NJ', '35': 'NM', '36': 'NY',
  '37': 'NC', '38': 'ND', '39': 'OH', '40': 'OK', '41': 'OR', '42': 'PA', '44': 'RI', '45': 'SC',
  '46': 'SD', '47': 'TN', '48': 'TX', '49': 'UT', '50': 'VT', '51': 'VA', '53': 'WA', '54': 'WV',
  '55': 'WI', '56': 'WY',
};

function findStateForCoords(lat: number, lon: number): string | null {
  for (const [code, b] of Object.entries(STATE_BOUNDS)) {
    if (lat >= b.minLat && lat <= b.maxLat && lon >= b.minLon && lon <= b.maxLon) {
      return code;
    }
  }
  return null;
}

const MAP_SIZE = 280;
const MAP_PADDING = 24;
const GEOJSON_URL = 'https://cdn.jsdelivr.net/npm/us-atlas@3/states-10m.json';

type Point = [number, number];

function decodeArcs(topology: Topology): Point[][] {
  const scale = topology.transform?.scale ?? [1, 1];
  const translate = topology.transform?.translate ?? [0, 0];
  return topology.arcs.map((arc) => {
    let x = 0;
    let y = 0;
    return arc.map(([dx, dy]) => {
      x += dx;
      y += dy;
      return [x * scale[0] + translate[0], y * scale[1] + translate[1]] as Point;
    });
  });
}

function joinArcs(arcIndexes: number[], arcs: Point[][]): Point[] {
  const result: Point[] = [];
  arcIndexes.forEach((arcIndex, index) => {
    const source = arcIndex < 0 ? [...arcs[~arcIndex]].reverse() : arcs[arcIndex];
    result.push(...(index === 0 ? source : source.slice(1)));
  });
  return result;
}

function drawMap(
  canvas: HTMLCanvasElement,
  state: StateBounds,
  latitude: number,
  longitude: number,
  polygons: Point[][],
): { x: number; y: number } {
  const ctx = canvas.getContext('2d');
  if (!ctx) return { x: MAP_SIZE / 2, y: MAP_SIZE / 2 };
  const rangeLat = state.maxLat - state.minLat;
  const rangeLon = state.maxLon - state.minLon;
  const project = ([lon, lat]: Point): Point => [
    MAP_PADDING + ((lon - state.minLon) / rangeLon) * (MAP_SIZE - MAP_PADDING * 2),
    MAP_PADDING + ((state.maxLat - lat) / rangeLat) * (MAP_SIZE - MAP_PADDING * 2),
  ];

  ctx.clearRect(0, 0, MAP_SIZE, MAP_SIZE);
  ctx.fillStyle = '#f5f0e8';
  ctx.fillRect(0, 0, MAP_SIZE, MAP_SIZE);
  ctx.strokeStyle = '#b45309';
  ctx.fillStyle = '#fde68a';
  ctx.lineWidth = 1.5;

  for (const polygon of polygons) {
    if (polygon.length < 3) continue;
    ctx.beginPath();
    polygon.forEach((point, index) => {
      const [x, y] = project(point);
      if (index === 0) ctx.moveTo(x, y);
      else ctx.lineTo(x, y);
    });
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
  }

  ctx.fillStyle = '#78350f';
  ctx.font = 'bold 14px sans-serif';
  ctx.textAlign = 'center';
  ctx.fillText(state.name.toUpperCase(), MAP_SIZE / 2, 16);

  const [rawX, rawY] = project([longitude, latitude]);
  const x = Math.max(MAP_PADDING, Math.min(MAP_SIZE - MAP_PADDING, rawX));
  const y = Math.max(MAP_PADDING, Math.min(MAP_SIZE - MAP_PADDING, rawY));
  ctx.beginPath();
  ctx.arc(x, y, 7, 0, Math.PI * 2);
  ctx.fillStyle = '#dc2626';
  ctx.fill();
  ctx.strokeStyle = '#fff';
  ctx.lineWidth = 2;
  ctx.stroke();

  ctx.font = '10px sans-serif';
  ctx.fillStyle = '#7c2d12';
  ctx.textAlign = 'left';
  ctx.fillText(`${latitude.toFixed(3)}, ${longitude.toFixed(3)}`, MAP_PADDING, MAP_SIZE - 8);
  return { x, y };
}

export default function StateMap({ latitude, longitude, state }: Props) {
  const canvasRef = useRef<HTMLCanvasElement>(null);
  const [ready, setReady] = useState(false);
  const [failed, setFailed] = useState(false);
  const [marker, setMarker] = useState({ x: MAP_SIZE / 2, y: MAP_SIZE / 2 });
  const requestId = useRef(0);
  const stateCode = state.toUpperCase();
  const givenBounds = STATE_BOUNDS[stateCode];
  const coordsInGivenState = givenBounds &&
    latitude >= givenBounds.minLat && latitude <= givenBounds.maxLat &&
    longitude >= givenBounds.minLon && longitude <= givenBounds.maxLon;
  const actualStateCode = coordsInGivenState ? stateCode : (findStateForCoords(latitude, longitude) ?? stateCode);
  const bounds = STATE_BOUNDS[actualStateCode];
  const stateCorrected = actualStateCode !== stateCode;

  useEffect(() => {
    const id = ++requestId.current;
    setReady(false);
    setFailed(false);
    const canvas = canvasRef.current;
    if (!canvas || !bounds) return;
    const mapCanvas = canvas;

    async function loadShape() {
      try {
        const response = await fetch(GEOJSON_URL);
        if (!response.ok) throw new Error('State map unavailable');
        const topology = await response.json() as Topology;
        const arcs = decodeArcs(topology);
        const geometry = topology.objects?.states?.geometries?.find((item) => {
          const code = String(item.id ?? '').padStart(2, '0');
          return FIPS_TO_STATE[code] === actualStateCode;
        });
        if (!geometry?.arcs || id !== requestId.current) return;

        const rings = geometry.arcs.flatMap((polygon) => {
          const indexes = Array.isArray(polygon[0]) ? polygon : [polygon];
          return (indexes as number[][]).map((indexesForRing) => joinArcs(indexesForRing, arcs));
        });
        setMarker(drawMap(mapCanvas, bounds, latitude, longitude, rings));
        setReady(true);
      } catch {
        if (id === requestId.current) setFailed(true);
      }
    }

    loadShape();
  }, [bounds, latitude, longitude, actualStateCode]);

  if (!bounds) return null;

  return (
    <div style={{ marginTop: '16px', borderTop: '1px solid #f0e6d4', paddingTop: '14px', display: 'flex', flexDirection: 'column', alignItems: 'center' }}>
      <p style={{ fontSize: 13, fontWeight: 700, color: '#78350f', marginBottom: '8px' }}>Property Location</p>
      {stateCorrected && (
        <p style={{ fontSize: 10, color: '#0369a1', marginBottom: '6px', fontStyle: 'italic' }}>
          Showing {bounds?.name ?? actualStateCode} — property coordinates are in this state.
        </p>
      )}
      <div style={{ position: 'relative', width: MAP_SIZE, height: MAP_SIZE }}>
        <canvas ref={canvasRef} width={MAP_SIZE} height={MAP_SIZE} style={{ display: 'block' }} />
        {failed && (
          <div style={{ position: 'absolute', inset: 0, display: 'flex', alignItems: 'center', justifyContent: 'center', background: '#fef3c7', color: '#78350f', fontSize: 12, textAlign: 'center', padding: 16 }}>
            State boundary map is temporarily unavailable.
          </div>
        )}
        {ready && (
          <div style={{ position: 'absolute', left: marker.x - 8, top: marker.y - 8, width: 16, height: 16, pointerEvents: 'none' }}>
            <svg width="16" height="16" viewBox="0 0 20 20" style={{ filter: 'drop-shadow(1px 1px 2px rgba(0,0,0,0.5))' }}>
              <path d="M10 1 L12.5 7 L19 7.5 L14 12 L15.5 19 L10 15.5 L4.5 19 L6 12 L1 7.5 L7.5 7 Z" fill="#dc2626" stroke="#fff" strokeWidth="1" />
            </svg>
          </div>
        )}
      </div>
      <p style={{ fontSize: 10, color: '#a8a29e', marginTop: '6px', textAlign: 'center' }}>State boundaries from US Atlas. Marker uses property coordinates.</p>
    </div>
  );
}
