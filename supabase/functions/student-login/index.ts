import { createClient } from "npm:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const url = Deno.env.get("SUPABASE_URL")!;
const secret = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const publicKey = Deno.env.get("SUPABASE_ANON_KEY")!;
const options = { auth: { persistSession: false, autoRefreshToken: false } };
const db = createClient(url, secret, options);

function reply(body: object, status = 200) {
  return Response.json(body, { status, headers: { ...cors, "Cache-Control": "no-store" } });
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") return new Response(null, { headers: cors });
  if (request.method !== "POST") return reply({ error: "Method not allowed." }, 405);
  const payload = await request.json().catch(() => null);
  if (typeof payload?.identifier !== "string" || typeof payload?.password !== "string" ||
      payload.identifier.length > 80 || !payload.password || payload.password.length > 1024) {
    return reply({ error: "Invalid sign-in details." }, 400);
  }

  const identifier = payload.identifier.trim();
  const digits = identifier.replace(/[\s()+-]/g, "");
  const registration = identifier.toUpperCase();
  const candidates = /^[0-9]{10,15}$/.test(digits)
    ? [{ value: digits, type: "mobile" }, { value: registration, type: "registration" }]
    : [{ value: registration, type: "registration" }];
  const auth = createClient(url, publicKey, options);
  const attempted = new Set<string>();
  for (const candidate of candidates) {
    const { data: email, error } = await db.rpc("campus_student_email", {
      identifier: candidate.value,
      identifier_type: candidate.type,
    });
    if (error) return reply({ error: "Sign-in is temporarily unavailable." }, 503);
    if (!email) continue;
    if (attempted.has(email)) continue;
    attempted.add(email);
    const result = await auth.auth.signInWithPassword({ email, password: payload.password });
    if (result.error?.status === 429) return reply({ error: "Too many attempts. Please try again later." }, 429);
    if (result.data.session) return reply({
      access_token: result.data.session.access_token,
      refresh_token: result.data.session.refresh_token,
    });
  }
  if (!attempted.size) {
    const result = await auth.auth.signInWithPassword({
      email: "no-campus-account@invalid.example", password: payload.password,
    });
    if (result.error?.status === 429) return reply({ error: "Too many attempts. Please try again later." }, 429);
  }
  return reply({ error: "Invalid sign-in details." }, 401);
});
