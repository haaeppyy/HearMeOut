/// Phone-number -> user-id lookup (Gap #2 fix).
///
/// The app's contacts only store phone numbers, but `calls/` takes a
/// Supabase user id (`calleeId`). This endpoint bridges the two: exact
/// match on the client-normalized E.164 phone stored in `public.users`.
///
/// Contract:
///   GET /functions/v1/users-lookup?phone=+15551234567
///     Authorization: Bearer <supabase JWT>
///   200 { "id": "<uuid>", "displayName": "<name>" | null }
///   400 { "error": "phone required" }      — missing/empty query param
///   400 { "error": "phone must be in E.164 format, ..." } — unparseable number
///   401 { "error": "Unauthorized" }        — bad/missing bearer token
///   404 { "error": "User not found" }      — no registered user owns it
///   405 { "error": "Method not allowed" }  — non-GET
///   500 { "error": "Lookup failed" }       — DB error
///
/// Notes:
/// - Normalization is applied on the server as well as on the client, using
///   the same rule as every other function (`_shared/phone.ts`). The server
///   is the authority on what a number looks like; a client that sends a
///   differently formatted number must still find the same account.
/// - No rate limit here yet: lookups happen on contact save / keypad
///   resolve, not in a hot loop. Phase 6 adds the same DB-backed limit the
///   `calls` function uses.

import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { normalizeE164 } from "../_shared/phone.ts";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;

serve(async (req) => {
  if (req.method !== "GET") {
    return new Response(JSON.stringify({ error: "Method not allowed" }), { status: 405 });
  }

  const authHeader = req.headers.get("Authorization");
  if (!authHeader?.startsWith("Bearer ")) {
    return new Response(JSON.stringify({ error: "Unauthorized" }), { status: 401 });
  }

  const supabase = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY);
  const { data: userData, error: authError } = await supabase.auth.getUser(
    authHeader.replace("Bearer ", "")
  );
  if (authError || !userData?.user) {
    return new Response(JSON.stringify({ error: "Unauthorized" }), { status: 401 });
  }

  const rawPhone = new URL(req.url).searchParams.get("phone")?.trim();
  if (!rawPhone) {
    return new Response(JSON.stringify({ error: "phone required" }), { status: 400 });
  }

  const phone = normalizeE164(rawPhone);
  if (!phone) {
    return new Response(
      JSON.stringify({ error: "phone must be in E.164 format, for example +14155552671" }),
      { status: 400 },
    );
  }

  const { data: match, error: lookupError } = await supabase
    .from("users")
    .select("id, display_name")
    .eq("phone", phone)
    .maybeSingle();

  if (lookupError) {
    console.error("[users-lookup] DB error:", lookupError);
    return new Response(JSON.stringify({ error: "Lookup failed" }), { status: 500 });
  }
  if (!match) {
    return new Response(JSON.stringify({ error: "User not found" }), { status: 404 });
  }

  return new Response(
    JSON.stringify({ id: match.id, displayName: match.display_name ?? null }),
    { headers: { "Content-Type": "application/json" } }
  );
});
