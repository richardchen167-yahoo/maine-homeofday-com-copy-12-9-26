import { useState, type ReactNode } from 'react';
import { Home, Wallet, KeyRound, Users, CalendarClock, School, ShieldAlert, Cake, type LucideIcon } from 'lucide-react';

export interface CensusScope {
  name: string;
  population: number | null;
  medianAge: number | null;
  medianHouseholdIncome: number | null;
  medianHomeValue: number | null;
  medianGrossRent: number | null;
  medianYearBuilt: number | null;
  ownerOccupiedPercent: number | null;
}

export interface DemographicsInfo {
  neighborhood: CensusScope | null;
  city: CensusScope | null;
  county: CensusScope | null;
  state: CensusScope | null;
  nation: CensusScope | null;
}

export interface SchoolInfo {
  level: 'Elementary' | 'Middle' | 'High';
  name: string;
  distance_miles: number;
  enrollment: number | null;
  student_teacher_ratio: number | null;
}

export interface SchoolLevelBenchmark {
  state_avg_student_teacher_ratio: number | null;
  national_avg_student_teacher_ratio: number | null;
}

export interface SchoolBenchmarks {
  Elementary: SchoolLevelBenchmark;
  Middle: SchoolLevelBenchmark;
  High: SchoolLevelBenchmark;
}

export interface CrimeInfo {
  year: number;
  geography: string;
  violent_rate: number | null;
  property_rate: number | null;
  county_violent_rate: number | null;
  county_property_rate: number | null;
  state_violent_rate: number | null;
  state_property_rate: number | null;
  national_violent_rate: number | null;
  national_property_rate: number | null;
}

export interface AreaPublicData {
  flood: { zone: string; subtype: string | null } | null;
  schools: SchoolInfo[];
  crime: CrimeInfo | null;
  radon: { county: string; zone: string } | null;
  benchmarks?: SchoolBenchmarks;
}

type MetricKey = Exclude<keyof CensusScope, 'name'>;
type BenchmarkChoice = 'state' | 'nation';
type DeltaUnit = 'percent' | 'points' | 'years' | 'none';

interface MetricConfig {
  key: MetricKey;
  label: string;
  icon: LucideIcon;
  accent: string;
  soft: string;
  format: (value: number) => string;
  deltaUnit: DeltaUnit;
}

interface LocalRow {
  label: string;
  value: number | null;
}

const BAR_METRICS: MetricConfig[] = [
  { key: 'medianHomeValue', label: 'Median Home Value', icon: Home, accent: '#b45309', soft: '#f7ecd8', format: money, deltaUnit: 'percent' },
  { key: 'medianHouseholdIncome', label: 'Median Household Income', icon: Wallet, accent: '#b45309', soft: '#f7ecd8', format: money, deltaUnit: 'percent' },
  { key: 'medianGrossRent', label: 'Median Gross Rent', icon: KeyRound, accent: '#b45309', soft: '#f7ecd8', format: (value) => `${exactMoney(value)}/mo`, deltaUnit: 'percent' },
  { key: 'ownerOccupiedPercent', label: 'Owner-Occupied Homes', icon: Users, accent: '#b45309', soft: '#f7ecd8', format: (value) => `${Math.round(value)}%`, deltaUnit: 'points' },
];

const PLAIN_METRICS: MetricConfig[] = [
  { key: 'medianAge', label: 'Median Age', icon: Cake, accent: '#b45309', soft: '#f7ecd8', format: (value) => `${Math.round(value * 10) / 10} yrs`, deltaUnit: 'years' },
  { key: 'medianYearBuilt', label: 'Median Year Built', icon: CalendarClock, accent: '#b45309', soft: '#f7ecd8', format: (value) => String(Math.round(value)), deltaUnit: 'years' },
  { key: 'population', label: 'Population', icon: Users, accent: '#b45309', soft: '#f7ecd8', format: (value) => value.toLocaleString(), deltaUnit: 'none' },
];

function money(value: number): string {
  if (value >= 1000000) return `${(value / 1000000).toFixed(2)}M`;
  if (value >= 1000) return `${Math.round(value / 1000).toLocaleString()}K`;
  return `${Math.round(value).toLocaleString()}`;
}

function exactMoney(value: number): string {
  return `${Math.round(value).toLocaleString()}`;
}

function cleanPlaceName(name: string | undefined, fallback: string): string {
  return name
    ? name.split(',')[0].replace(/\s+(city|town|village|cdp)$/i, '').replace(/\s*\(balance\)\s*/i, '').replace(/\s+County$/i, '').trim()
    : fallback;
}

function deltaLabel(value: number, benchmark: number | null, unit: DeltaUnit): string {
  if (unit === 'none' || benchmark == null || benchmark === 0) return '';
  if (unit === 'points' || unit === 'years') {
    const difference = Math.round((value - benchmark) * 10) / 10;
    return `${difference >= 0 ? '▲' : '▼'} ${Math.abs(difference)} ${unit}`;
  }
  const percent = Math.round(((value - benchmark) / benchmark) * 100);
  return `${percent >= 0 ? '▲' : '▼'} ${Math.abs(percent)}%`;
}

interface Props {
  data: DemographicsInfo | null;
  publicData: AreaPublicData | null;
  loading: boolean;
}

export default function DemographicsPanel({ data, publicData, loading }: Props) {
  const [benchmarkChoice, setBenchmarkChoice] = useState<BenchmarkChoice>('nation');
  const card = { background: '#fffdf9', border: '1px solid #eadcc7', borderRadius: '14px', padding: '14px' };

  if (loading) return <div style={card}><p style={{ margin: 0, fontSize: 12, color: '#78716c', fontStyle: 'italic' }}>Loading Census data...</p></div>;
  if (!data) return <div style={card}><p style={{ margin: 0, fontSize: 12, lineHeight: 1.6, color: '#78716c' }}>Census demographics are unavailable for this location right now.</p></div>;

  const { neighborhood, city, county, state, nation } = data;
  if (!neighborhood && !city && !county && !state && !nation) return <div style={card}><p style={{ margin: 0, fontSize: 12, lineHeight: 1.6, color: '#78716c' }}>Census demographics are unavailable for this location right now.</p></div>;

  const stateLabel = cleanPlaceName(state?.name, 'State');
  const cityLabel = cleanPlaceName(city?.name, 'City');
  const countyName = cleanPlaceName(county?.name, '');
  const countyLabel = countyName ? `${countyName} County` : 'County';
  const benchmark = benchmarkChoice === 'state' ? state : nation;
  const benchmarkLabel = benchmarkChoice === 'state' ? stateLabel : 'United States';
  const localRows = (key: MetricKey): LocalRow[] => [
    { label: 'Neighborhood', value: neighborhood?.[key] ?? null },
    { label: cityLabel, value: city?.[key] ?? null },
    { label: countyLabel, value: county?.[key] ?? null },
  ].filter((row) => row.value != null);
  const comparisonMetrics = BAR_METRICS.map((metric) => ({ ...metric, rows: localRows(metric.key) })).filter((metric) => metric.rows.length > 0);
  const plainMetrics = PLAIN_METRICS.map((metric) => ({ ...metric, rows: localRows(metric.key) })).filter((metric) => metric.rows.length > 0);

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: '10px' }}>
      <div style={{ ...card, padding: '12px 14px', display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: '10px' }}>
        <span style={{ fontSize: 12, fontWeight: 800, color: '#57534e', whiteSpace: 'nowrap' }}>Compare with:</span>
        <div role="group" aria-label="Demographic benchmark" style={{ display: 'inline-flex', border: '2px solid #b45309', borderRadius: '10px', overflow: 'hidden' }}>
          {(['state', 'nation'] as const).map((choice) => (
            <button key={choice} type="button" onClick={() => setBenchmarkChoice(choice)} aria-pressed={benchmarkChoice === choice} style={{ border: 0, padding: '8px 12px', minWidth: 86, cursor: 'pointer', background: benchmarkChoice === choice ? '#b45309' : 'transparent', color: benchmarkChoice === choice ? '#fff' : '#b45309', fontSize: 11, fontWeight: 800, transition: 'background 160ms ease, color 160ms ease' }}>
              {choice === 'state' ? stateLabel : 'United States'}
            </button>
          ))}
        </div>
      </div>

      <p style={{ margin: '0 4px', fontSize: 10, lineHeight: 1.5, color: '#78716c' }}><strong style={{ color: '#57534e' }}>Neighborhood</strong> means the Census tract containing this property.</p>

      {comparisonMetrics.map(({ key, label, icon: Icon, accent, soft, format, deltaUnit, rows }) => {
        const benchmarkValue = benchmark?.[key] ?? null;
        return <MetricCard key={key} label={label} icon={Icon} accent={accent} soft={soft}>
          <BenchmarkBanner stateLabel={stateLabel} format={format} activeLabel={benchmarkLabel} activeValue={benchmarkValue} stateValue={state?.[key] ?? null} nationValue={nation?.[key] ?? null} />
          {rows.map((row) => <ComparisonRow key={row.label} label={row.label} value={format(row.value as number)} delta={deltaLabel(row.value as number, benchmarkValue, deltaUnit)} />)}
        </MetricCard>;
      })}

      {plainMetrics.map(({ key, label, icon: Icon, accent, soft, format, deltaUnit, rows }) => {
        const benchmarkValue = benchmark?.[key] ?? null;
        return <MetricCard key={key} label={label} icon={Icon} accent={accent} soft={soft}>
          {deltaUnit !== 'none' && <BenchmarkBanner stateLabel={stateLabel} format={format} activeLabel={benchmarkLabel} activeValue={benchmarkValue} stateValue={state?.[key] ?? null} nationValue={nation?.[key] ?? null} />}
          {rows.map((row) => <ComparisonRow key={row.label} label={row.label} value={format(row.value as number)} delta={deltaLabel(row.value as number, benchmarkValue, deltaUnit)} />)}
        </MetricCard>;
      })}

      {publicData?.schools.map((school) => {
        const levelBenchmark = publicData.benchmarks?.[school.level];
        const stateRatio = levelBenchmark?.state_avg_student_teacher_ratio ?? null;
        return <MetricCard key={`school-${school.level}`} label={`${school.level} Schools`} icon={School} accent="#b45309" soft="#f7ecd8">
          <BenchmarkBanner stateLabel={stateLabel} format={(value) => `${value}:1`} activeLabel={stateLabel} activeValue={stateRatio} stateValue={stateRatio} nationValue={null} showNation={false} />
          {school.student_teacher_ratio != null && <ComparisonRow label={school.name} value={`${school.student_teacher_ratio}:1`} delta={deltaLabel(school.student_teacher_ratio, stateRatio, 'percent')} />}
          <p style={{ margin: '8px 0 0', fontSize: 10, color: '#78716c' }}>{school.distance_miles.toFixed(1)} mi away{school.enrollment != null ? ` · ${school.enrollment.toLocaleString()} students` : ''}</p>
        </MetricCard>;
      })}

      {publicData?.crime && (() => {
        const { year, violent_rate: localViolent, county_violent_rate: countyViolent, state_violent_rate: stateViolent, national_violent_rate: nationalViolent, property_rate: localProperty, county_property_rate: countyProperty, state_property_rate: stateProperty, national_property_rate: nationalProperty } = publicData.crime;
        return <>
        {[
          { label: 'Violent Crime', local: localViolent, county: countyViolent, stateValue: stateViolent, nationValue: nationalViolent },
          { label: 'Property Crime', local: localProperty, county: countyProperty, stateValue: stateProperty, nationValue: nationalProperty },
        ].map((crime) => {
          const activeRate = benchmarkChoice === 'state' ? crime.stateValue : crime.nationValue;
          return <MetricCard key={crime.label} label={crime.label} icon={ShieldAlert} accent="#b45309" soft="#f7ecd8">
            <BenchmarkBanner stateLabel={stateLabel} format={(value) => `${value}/100K`} activeLabel={benchmarkLabel} activeValue={activeRate} stateValue={crime.stateValue} nationValue={crime.nationValue} />
            <ComparisonRow label={cityLabel} value={crime.local != null ? `${crime.local}/100K` : 'N/A'} delta={crime.local != null ? deltaLabel(crime.local, activeRate, 'percent') : ''} />
            <ComparisonRow label={countyLabel} value={crime.county != null ? `${crime.county}/100K` : 'N/A'} delta={crime.county != null ? deltaLabel(crime.county, activeRate, 'percent') : ''} />
            <p style={{ margin: '8px 0 0', fontSize: 9, color: '#78716c' }}>FBI Crime Data · {year} · offenses per 100,000 people</p>
          </MetricCard>;
        })}
      </>;
      })()}

      {publicData && !publicData.crime && <MetricCard label="Crime Statistics" icon={ShieldAlert} accent="#b45309" soft="#f7ecd8">
        <p style={{ margin: 0, fontSize: 11, lineHeight: 1.5, color: '#78716c' }}>FBI crime statistics are temporarily unavailable for this city and county.</p>
      </MetricCard>}

      <p style={{ fontSize: 9, color: '#a8a29e', margin: '2px 2px 0', textAlign: 'right' }}>Source: US Census ACS 5-year estimates, NCES, and FBI Crime Data</p>
    </div>
  );
}

function MetricCard({ label, icon: Icon, accent, soft, children }: { label: string; icon: LucideIcon; accent: string; soft: string; children: ReactNode }) {
  return <section style={{ background: '#fffdf9', border: '1px solid #eadcc7', borderRadius: '14px', padding: '14px' }}>
    <div style={{ display: 'flex', alignItems: 'center', gap: '8px', marginBottom: '9px' }}>
      <span style={{ width: 28, height: 28, borderRadius: '8px', background: soft, display: 'inline-flex', alignItems: 'center', justifyContent: 'center' }}><Icon size={17} color={accent} strokeWidth={2.2} /></span>
      <h3 style={{ margin: 0, fontSize: 15, lineHeight: 1.2, fontWeight: 800, color: '#292524' }}>{label}</h3>
    </div>
    {children}
  </section>;
}

function BenchmarkBanner({ stateLabel, format, activeLabel, activeValue, stateValue, nationValue, showNation = true }: { stateLabel: string; format: (value: number) => string; activeLabel: string; activeValue: number | null; stateValue: number | null; nationValue: number | null; showNation?: boolean }) {
  return <div style={{ background: '#f4ead8', borderRadius: '9px', padding: '7px 10px', marginBottom: '10px', color: '#78716c', fontSize: 10, lineHeight: 1.35 }}>
    Benchmark · <strong style={{ color: '#6b4f31' }}>{stateLabel} {stateValue != null ? format(stateValue) : 'N/A'}</strong>{showNation && <> · <strong style={{ color: '#6b4f31' }}>United States {nationValue != null ? format(nationValue) : 'N/A'}</strong></>} — comparing to <strong style={{ color: '#6b4f31' }}>{activeLabel}</strong>{activeValue == null ? ' (unavailable)' : ''}
  </div>;
}

function ComparisonRow({ label, value, delta }: { label: string; value: string; delta: string }) {
  return <div style={{ display: 'grid', gridTemplateColumns: 'minmax(0, 1fr) auto auto', alignItems: 'center', gap: '8px', minHeight: 24 }}>
    <span style={{ fontSize: 12, color: '#57534e', overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>{label}</span>
    <span style={{ width: 3, height: 17, borderRadius: 2, background: '#d8c29f' }} />
    <span style={{ display: 'inline-flex', alignItems: 'center', gap: '6px', justifyContent: 'flex-end', fontSize: 12, fontWeight: 800, color: '#292524', whiteSpace: 'nowrap' }}>
      {value}{delta && <span style={{ borderRadius: '999px', padding: '3px 7px', background: delta.startsWith('▲') ? '#d9f2e7' : '#fde3df', color: delta.startsWith('▲') ? '#147d5a' : '#bd4336', fontSize: 10, fontWeight: 800 }}>{delta}</span>}
    </span>
  </div>;
}
