// Deploy: utusfldbswddlyrnxxfe
const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, PUT, DELETE, OPTIONS",
  "Access-Control-Allow-Headers": "Content-Type, Authorization, X-Client-Info, Apikey",
};

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 200, headers: corsHeaders });

  try {
    const url = new URL(req.url);
    const lat = Number(url.searchParams.get("lat"));
    const lon = Number(url.searchParams.get("lon"));
    const heading = Number(url.searchParams.get("heading") ?? "0");
    const key = Deno.env.get("GOOGLE_MAPS_API_KEY");
    if (!key) return new Response("Street View is not configured", { status: 503, headers: corsHeaders });
    if (!Number.isFinite(lat) || !Number.isFinite(lon) || !Number.isFinite(heading)) {
      return new Response("Valid coordinates are required", { status: 400, headers: corsHeaders });
    }

    const imageUrl = new URL("https://maps.googleapis.com/maps/api/streetview");
    imageUrl.searchParams.set("size", "900x520");
    imageUrl.searchParams.set("location", `${lat},${lon}`);
    imageUrl.searchParams.set("heading", String(heading));
    imageUrl.searchParams.set("pitch", "0");
    imageUrl.searchParams.set("fov", "90");
    imageUrl.searchParams.set("key", key);

    const imageResponse = await fetch(imageUrl);
    if (!imageResponse.ok) return new Response("Street View image unavailable", { status: 502, headers: corsHeaders });
    return new Response(imageResponse.body, {
      status: 200,
      headers: {
        ...corsHeaders,
        "Content-Type": imageResponse.headers.get("Content-Type") ?? "image/jpeg",
        "Cache-Control": "public, max-age=86400",
      },
    });
  } catch {
    return new Response("Street View request failed", { status: 500, headers: corsHeaders });
  }
});











// redeploy 2026-12-01

// me-deploy-marker 12-01-26

// mt deployment marker 2026-12-09
