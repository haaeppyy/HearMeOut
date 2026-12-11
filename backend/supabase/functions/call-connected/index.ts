/// Confirms that the callee joined Agora after receiving a call-join token.
/// Only the callee can perform this transition; the caller already joined
/// before the callee answered.

import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;

serve(async (req) => {
  if (req.method !== "POST") {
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

  let body: { callId?: string };
  try {
    body = await req.json();
  } catch {
    return new Response(JSON.stringify({ error: "Invalid JSON" }), { status: 400 });
  }

  const { callId } = body;
  if (!callId || typeof callId !== "string") {
    return new Response(JSON.stringify({ error: "callId required" }), { status: 400 });
  }

  const { data: call, error: fetchError } = await supabase
    .from("calls")
    .select("callee_id, status")
    .eq("id", callId)
    .single();

  if (fetchError || !call) {
    return new Response(JSON.stringify({ error: "Call not found" }), { status: 404 });
  }
  if (call.callee_id !== userData.user.id) {
    return new Response(JSON.stringify({ error: "Only the callee can confirm connection" }), { status: 403 });
  }
  if (call.status === "active") {
    return new Response(JSON.stringify({ ok: true, status: "active" }), {
      headers: { "Content-Type": "application/json" },
    });
  }
  if (call.status !== "ringing") {
    return new Response(JSON.stringify({ error: "Call is no longer ringing" }), { status: 410 });
  }

  const { data: updatedCall, error: updateError } = await supabase
    .from("calls")
    .update({ status: "active", answered_at: new Date().toISOString() })
    .eq("id", callId)
    .eq("status", "ringing")
    .select("status")
    .maybeSingle();

  if (updateError) {
    console.error("[CallConnected] Failed to mark call active:", updateError);
    return new Response(JSON.stringify({ error: "Failed to confirm connection" }), { status: 500 });
  }
  if (!updatedCall) {
    const { data: currentCall, error: currentError } = await supabase
      .from("calls")
      .select("status")
      .eq("id", callId)
      .single();

    if (currentError || !currentCall) {
      return new Response(JSON.stringify({ error: "Call not found" }), { status: 404 });
    }
    if (currentCall.status === "active") {
      return new Response(JSON.stringify({ ok: true, status: "active" }), {
        headers: { "Content-Type": "application/json" },
      });
    }
    return new Response(JSON.stringify({ error: "Call is no longer ringing" }), { status: 410 });
  }

  return new Response(JSON.stringify({ ok: true, status: "active" }), {
    headers: { "Content-Type": "application/json" },
  });
});
