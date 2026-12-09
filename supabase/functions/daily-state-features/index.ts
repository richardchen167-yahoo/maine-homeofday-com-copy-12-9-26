// Deploy: utusfldbswddlyrnxxfe
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, PUT, DELETE, OPTIONS",
  "Access-Control-Allow-Headers": "Content-Type, Authorization, X-Client-Info, Apikey",
};

function getTodayEST(): string {
  return new Intl.DateTimeFormat("en-CA", {
    timeZone: "America/New_York",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).format(new Date());
}

function isDate(value: string): boolean {
  return /^\d{4}-\d{2}-\d{2}$/.test(value);
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response(null, { status: 200, headers: corsHeaders });
  }

  try {
    const supabase = createClient(
      Deno.env.get("SUPABASE_URL")!,
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
    );

    let requestedDate: string | null = null;
    if (req.method === "GET") {
      requestedDate = new URL(req.url).searchParams.get("date");
    } else if (req.method === "POST") {
      try {
        const body = await req.json() as { date?: unknown };
        if (typeof body.date === "string") requestedDate = body.date;
      } catch {
        requestedDate = null;
      }
    }

    const featureDate = requestedDate ?? getTodayEST();
    if (!isDate(featureDate)) {
      return new Response(JSON.stringify({ ok: false, error: "date must use YYYY-MM-DD" }), {
        status: 400,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    const { data: locations, error: locationsError } = await supabase
      .from("locations_cache")
      .select("state, county_name, city");

    if (locationsError) throw locationsError;

    const promises = (locations ?? []).map(async (location) => {
      const { data, error } = await supabase.rpc("refresh_daily_state_feature_for_location", {
        p_date: featureDate,
        p_state: location.state,
        p_county_name: location.county_name,
        p_city: location.city,
      });
      return {
        state: location.state,
        county: location.county_name,
        city: location.city,
        written: error ? 0 : Number(data ?? 0),
      };
    });

    const results = await Promise.all(promises);
    const written = results.reduce((sum, r) => sum + r.written, 0);

    return new Response(JSON.stringify({
      ok: true,
      date: featureDate,
      locations: results.length,
      written,
      results,
    }), {
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  } catch (error) {
    return new Response(JSON.stringify({
      ok: false,
      error: error instanceof Error ? error.message : String(error),
    }), {
      status: 500,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }
});











// redeploy 2026-12-01

// me-deploy-marker 12-01-26

// mt deployment marker 2026-12-09
