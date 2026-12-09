const STATE_NAMES: Record<string, string> = {
  AL: 'Alabama', AK: 'Alaska', AZ: 'Arizona', AR: 'Arkansas', CA: 'California',
  CO: 'Colorado', CT: 'Connecticut', DE: 'Delaware', FL: 'Florida', GA: 'Georgia',
  HI: 'Hawaii', ID: 'Idaho', IL: 'Illinois', IN: 'Indiana', IA: 'Iowa',
  KS: 'Kansas', KY: 'Kentucky', LA: 'Louisiana', ME: 'Maine', MD: 'Maryland',
  MA: 'Massachusetts', MI: 'Michigan', MN: 'Minnesota', MS: 'Mississippi', MO: 'Missouri',
  MT: 'Montana', NE: 'Nebraska', NV: 'Nevada', NH: 'New Hampshire', NJ: 'New Jersey',
  NM: 'New Mexico', NY: 'New York', NC: 'North Carolina', ND: 'North Dakota', OH: 'Ohio',
  OK: 'Oklahoma', OR: 'Oregon', PA: 'Pennsylvania', RI: 'Rhode Island', SC: 'South Carolina',
  SD: 'South Dakota', TN: 'Tennessee', TX: 'Texas', UT: 'Utah', VT: 'Vermont',
  VA: 'Virginia', WA: 'Washington', WV: 'West Virginia', WI: 'Wisconsin', WY: 'Wyoming',
};

export const ALL_STATE_INITIALS = Object.keys(STATE_NAMES).sort((a, b) =>
  STATE_NAMES[a].localeCompare(STATE_NAMES[b])
);

export function getStateName(code: string): string {
  return STATE_NAMES[code] ?? code;
}

/**
 * Detect the current state from the build-time SI env var, subdomain, or URL.
 *
 * Priority:
 *   1. State subdomain (e.g. ky.homeofday.com -> 'KY')
 *   2. URL state setting (?SI=FL or ?S=FL)
 *   3. Build-time SI env var
 *   4. null (main site, all states)
 *
 * Examples:
 *   ky.homeofday.com      -> 'KY' (always, regardless of query or build setting)
 *   ?SI=FL                -> 'FL' (when on the main site)
 *   homeofday.com         -> null (when no state setting is provided)
 */
export function detectStateFromSubdomain(): string | null {
  // The domain is authoritative for state-specific sites.
  const host = window.location.hostname.toLowerCase();
  const parts = host.split('.');

  if (parts.length >= 3) {
    const sub = parts[0];
    const match = sub.match(/^([a-z]{2})\d*$/);
    if (match) {
      const code = match[1].toUpperCase();
      if (STATE_NAMES[code]) return code;
    }
  }

  // Runtime state setting for one shared frontend build.
  const queryState = new URLSearchParams(window.location.search).get('SI')
    ?? new URLSearchParams(window.location.search).get('S');
  const queryCode = queryState?.trim().toUpperCase() ?? '';
  if (queryCode && STATE_NAMES[queryCode]) return queryCode;

  // Build-time state setting for the main site.
  const si = (typeof __STATE_INITIAL__ !== 'undefined' && __STATE_INITIAL__)
    || (import.meta.env.VITE_STATE_INITIAL as string | undefined)?.trim().toUpperCase()
    || '';
  if (si && STATE_NAMES[si]) return si;

  return null;
}
