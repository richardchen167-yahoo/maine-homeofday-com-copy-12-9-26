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

    const latParam = url.searchParams.get("lat");
    const lonParam = url.searchParams.get("lon");
    if (latParam !== null || lonParam !== null) {
      const lat = Number(latParam);
      const lon = Number(lonParam);
      if (!Number.isFinite(lat) || !Number.isFinite(lon) || lat < -90 || lat > 90 || lon < -180 || lon > 180) {
        return new Response(
          JSON.stringify({ error: "Invalid 'lat'/'lon' query parameters" }),
          { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } },
        );
      }
      const revUrl =
        `https://nominatim.openstreetmap.org/reverse?format=jsonv2&addressdetails=1&countrycodes=us&lat=${lat}&lon=${lon}`;
      const revResponse = await fetch(revUrl, {
        headers: {
          "User-Agent": "HomeOfDay/1.0 (homesofday.com)",
          "Accept": "application/json",
        },
      });
      if (!revResponse.ok) {
        return new Response(
          JSON.stringify({ error: "Reverse geocoding failed" }),
          { status: 502, headers: { ...corsHeaders, "Content-Type": "application/json" } },
        );
      }
      const revData = await revResponse.json();
      const postcode = revData?.address?.postcode ?? null;
      return new Response(
        JSON.stringify({ postcode, display_name: revData?.display_name ?? null }),
        { status: 200, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    const address = (url.searchParams.get("q") ?? "").trim();
    if (!address) {
      return new Response(
        JSON.stringify({ error: "Missing 'q' query parameter" }),
        { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    const censusUrl =
      `https://geocoding.geo.census.gov/geocoder/locations/onelineaddress?address=${encodeURIComponent(address)}&benchmark=Public_AR_Current&format=json`;
    const censusResponse = await fetch(censusUrl, {
      headers: { "Accept": "application/json" },
    });
    if (censusResponse.ok) {
      const censusData = await censusResponse.json();
      const match = censusData?.result?.addressMatches?.[0];
      const lat = Number(match?.coordinates?.y);
      const lon = Number(match?.coordinates?.x);
      if (Number.isFinite(lat) && Number.isFinite(lon)) {
        return new Response(
          JSON.stringify({ lat, lon, display_name: match.address ?? address }),
          { status: 200, headers: { ...corsHeaders, "Content-Type": "application/json" } },
        );
      }
    }

    const nominatimUrl =
      `https://nominatim.openstreetmap.org/search?format=jsonv2&addressdetails=1&countrycodes=us&limit=1&q=${encodeURIComponent(address)}`;
    const nominatimResponse = await fetch(nominatimUrl, {
      headers: {
        "User-Agent": "HomeOfDay/1.0 (homesofday.com)",
        "Accept": "application/json",
      },
    });
    if (!nominatimResponse.ok) {
      return new Response(
        JSON.stringify({ lat: null, lon: null, display_name: null }),
        { status: 200, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    const data = await nominatimResponse.json();
    const hit = Array.isArray(data) ? data[0] : null;
    const lat = Number(hit?.lat);
    const lon = Number(hit?.lon);
    return new Response(
      JSON.stringify({
        lat: Number.isFinite(lat) ? lat : null,
        lon: Number.isFinite(lon) ? lon : null,
        display_name: hit?.display_name ?? null,
      }),
      { status: 200, headers: { ...corsHeaders, "Content-Type": "application/json" } },
    );
  } catch (err) {
    return new Response(
      JSON.stringify({ error: err instanceof Error ? err.message : "Geocoding failed" }),
      { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } },
    );
  }
});











// redeploy 2026-12-01

// me-deploy-marker 12-01-26

// mt deployment marker 2026-12-09
