// Deploy: utusfldbswddlyrnxxfe
const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, PUT, DELETE, OPTIONS",
  "Access-Control-Allow-Headers": "Content-Type, Authorization, X-Client-Info, Apikey",
};

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response(null, { status: 200, headers: corsHeaders });
  }

  try {
    const url = new URL(req.url);
    const query = (url.searchParams.get("q") ?? "").trim();
    if (!query) {
      return new Response(
        JSON.stringify({ error: "Missing 'q' query parameter" }),
        { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    const GOOGLE_MAPS_API_KEY = Deno.env.get("GOOGLE_MAPS_API_KEY");
    if (!GOOGLE_MAPS_API_KEY) {
      return new Response(
        JSON.stringify({ error: "Geocoding is not configured" }),
        { status: 503, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    const geocodeUrl =
      `https://maps.googleapis.com/maps/api/geocode/json?address=${encodeURIComponent(query)}&key=${GOOGLE_MAPS_API_KEY}`;

    const resp = await fetch(geocodeUrl);
    if (!resp.ok) {
      return new Response(
        JSON.stringify({ error: `Geocoding service returned ${resp.status}` }),
        { status: 502, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    const data = await resp.json();
    if (!data.results || data.results.length === 0) {
      return new Response(
        JSON.stringify({ state: null, formatted_address: null }),
        { status: 200, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    const result = data.results[0];
    const components = result.address_components || [];

    let stateCode: string | null = null;
    for (const comp of components) {
      if (comp.types && comp.types.includes("administrative_area_level_1")) {
        stateCode = comp.short_name;
        break;
      }
    }

    return new Response(
      JSON.stringify({
        state: stateCode,
        formatted_address: result.formatted_address ?? null,
        lat: result.geometry?.location?.lat ?? null,
        lon: result.geometry?.location?.lng ?? null,
      }),
      { status: 200, headers: { ...corsHeaders, "Content-Type": "application/json" } },
    );
  } catch (err) {
    return new Response(
      JSON.stringify({ error: err.message ?? "State resolution failed" }),
      { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } },
    );
  }
});










// redeploy 2026-12-01

// me-deploy-marker 12-01-26

// mt deployment marker 2026-12-09
