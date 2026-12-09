// Deploy: utusfldbswddlyrnxxfe
const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, PUT, DELETE, OPTIONS",
  "Access-Control-Allow-Headers": "Content-Type, Authorization, X-Client-Info, Apikey",
};

const ZILLAPI_BASE = "https://api.zillapi.com/v1";
const CACHE_TTL_HOURS = 168;

interface PriceHistoryEntry {
  date: string;
  event: string;
  price: number | null;
  priceChangeRate: number | null;
}

interface ZestimateData {
  zestimate: number | null;
  rent_zestimate: number | null;
  tax_assessed_value: number | null;
  last_sold_price: number | null;
  currency: string;
}

interface PropertyResult {
  zpid: string | null;
  address: string;
  zestimate: number | null;
  rent_zestimate: number | null;
  tax_assessed_value: number | null;
  last_sold_price: number | null;
  price_history: PriceHistoryEntry[];
  bedrooms: number | null;
  bathrooms: number | null;
  living_area: number | null;
  year_built: number | null;
  home_type: string | null;
  cached: boolean;
}

async function ensureCacheTable(supabaseUrl: string, serviceRoleKey: string): Promise<void> {
  const createSql = `
    CREATE TABLE IF NOT EXISTS property_sales_cache (
      address_normalized text PRIMARY KEY,
      address_display text,
      data jsonb NOT NULL,
      cached_at timestamptz NOT NULL DEFAULT now()
    );
    CREATE INDEX IF NOT EXISTS idx_property_sales_cached_at
      ON property_sales_cache (cached_at);
    ALTER TABLE property_sales_cache ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS "public_read_property_sales_cache" ON property_sales_cache;
    CREATE POLICY "public_read_property_sales_cache"
      ON property_sales_cache FOR SELECT TO anon, authenticated USING (true);
    DROP POLICY IF EXISTS "service_write_property_sales_cache" ON property_sales_cache;
    CREATE POLICY "service_write_property_sales_cache"
      ON property_sales_cache FOR ALL TO service_role USING (true) WITH CHECK (true);
    GRANT SELECT ON property_sales_cache TO anon, authenticated;
  `;

  try {
    await fetch(`${supabaseUrl}/rest/v1/rpc/exec_sql`, {
      method: "POST",
      headers: {
        "apikey": serviceRoleKey,
        "Authorization": `Bearer ${serviceRoleKey}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ sql: createSql }),
    });
  } catch {
    // Table creation via RPC may not be available — the function still
    // works without caching, returning live data on every call.
  }
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response(null, { status: 200, headers: corsHeaders });
  }

  try {
    const url = new URL(req.url);
    const address = (url.searchParams.get("address") ?? "").trim();

    if (!address) {
      return new Response(
        JSON.stringify({ error: "Missing 'address' query parameter" }),
        { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? Deno.env.get("VITE_SUPABASE_URL");
    const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    const zillapiKey = Deno.env.get("ZILLAPI_KEY");

    if (!supabaseUrl || !serviceRoleKey) {
      return new Response(
        JSON.stringify({ error: "Server configuration missing" }),
        { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    if (!zillapiKey) {
      return new Response(
        JSON.stringify({ error: "ZillAPI key not configured. Set ZILLAPI_KEY in Supabase secrets." }),
        { status: 503, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    const normalizedAddress = address.trim().toLowerCase();
    const authHeaders = {
      "apikey": serviceRoleKey,
      "Authorization": `Bearer ${serviceRoleKey}`,
    };

    let cached: PropertyResult | null = null;

    try {
      const cacheResp = await fetch(
        `${supabaseUrl}/rest/v1/property_sales_cache?address_normalized=eq.${encodeURIComponent(normalizedAddress)}&select=data,cached_at`,
        { headers: authHeaders },
      );
      if (cacheResp.ok) {
        const cacheRows = await cacheResp.json() as Array<{ data: PropertyResult; cached_at: string }>;
        if (cacheRows.length > 0) {
          const ageHours = (Date.now() - new Date(cacheRows[0].cached_at).getTime()) / (1000 * 60 * 60);
          if (ageHours < CACHE_TTL_HOURS) {
            cached = cacheRows[0].data;
            cached.cached = true;
          }
        }
      }
    } catch {
      // Table may not exist yet — proceed without cache
    }

    if (cached) {
      return new Response(
        JSON.stringify(cached),
        { status: 200, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    const byAddressUrl = `${ZILLAPI_BASE}/properties/by-address?address=${encodeURIComponent(address)}`;
    const byAddressResp = await fetch(byAddressUrl, {
      headers: { "Authorization": `Bearer ${zillapiKey}` },
    });

    if (!byAddressResp.ok) {
      const errText = await byAddressResp.text();
      return new Response(
        JSON.stringify({ error: `ZillAPI lookup failed (${byAddressResp.status})`, detail: errText }),
        { status: 502, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    const byAddressData = await byAddressResp.json() as { data?: Record<string, unknown> };
    const propertyData = byAddressData.data;

    if (!propertyData) {
      return new Response(
        JSON.stringify({ error: "Property not found" }),
        { status: 404, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    const zpid = (propertyData.zpid as string) ?? null;
    const addr = (propertyData.address as { streetAddress?: string; city?: string; state?: string; zipcode?: string }) ?? {};
    const fullAddress = [addr.streetAddress, addr.city, addr.state, addr.zipcode].filter(Boolean).join(", ");

    let priceHistory: PriceHistoryEntry[] = [];
    let zestimate: ZestimateData | null = null;

    if (zpid) {
      const [histResp, zestResp] = await Promise.all([
        fetch(`${ZILLAPI_BASE}/properties/${zpid}/price-history`, {
          headers: { "Authorization": `Bearer ${zillapiKey}` },
        }),
        fetch(`${ZILLAPI_BASE}/properties/${zpid}/zestimate`, {
          headers: { "Authorization": `Bearer ${zillapiKey}` },
        }),
      ]);

      if (histResp.ok) {
        const histJson = await histResp.json() as { data?: PriceHistoryEntry[] };
        priceHistory = histJson.data ?? [];
      }

      if (zestResp.ok) {
        const zestJson = await zestResp.json() as { data?: ZestimateData };
        zestimate = zestJson.data ?? null;
      }
    }

    const result: PropertyResult = {
      zpid,
      address: fullAddress || address,
      zestimate: zestimate?.zestimate ?? null,
      rent_zestimate: zestimate?.rent_zestimate ?? null,
      tax_assessed_value: zestimate?.tax_assessed_value ?? null,
      last_sold_price: zestimate?.last_sold_price ?? null,
      price_history: priceHistory,
      bedrooms: (propertyData.bedrooms as number) ?? null,
      bathrooms: (propertyData.bathrooms as number) ?? null,
      living_area: (propertyData.livingArea as number) ?? null,
      year_built: (propertyData.yearBuilt as number) ?? null,
      home_type: (propertyData.homeType as string) ?? null,
      cached: false,
    };

    try {
      await fetch(`${supabaseUrl}/rest/v1/property_sales_cache`, {
        method: "POST",
        headers: {
          ...authHeaders,
          "Content-Type": "application/json",
          "Prefer": "resolution=merge-duplicates",
        },
        body: JSON.stringify({
          address_normalized: normalizedAddress,
          address_display: result.address,
          data: result,
        }),
      });
    } catch {
      // Cache write failed — function still returns live data
    }

    return new Response(
      JSON.stringify(result),
      { status: 200, headers: { ...corsHeaders, "Content-Type": "application/json" } },
    );
  } catch (err) {
    return new Response(
      JSON.stringify({ error: err.message ?? "Property sales lookup failed" }),
      { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } },
    );
  }
});











// redeploy 2026-12-01

// me-deploy-marker 12-01-26

// mt deployment marker 2026-12-09
