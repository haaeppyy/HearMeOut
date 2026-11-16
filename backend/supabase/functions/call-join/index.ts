/// Fetch a new Agora token for a call when the previous one expires.
///
/// This is called both from the client (call lifecycle) and from an internal
/// push to clean up calls that have exceeded their token lifetime.

import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { RtcTokenBuilder, RtmTokenBuilder } from "https://esm.sh/agora-access-token@2";

const AGORA_APP_ID = Deno.env.get("AGORA_APP_ID")!;
const AGORA_APP_CERTIFICATE = Deno.env.get("AGORA_APP_CERTIFICATE")!;
const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const TOKEN_TTL_SECONDS = 3600;

serve(async (req) => {
  if (req.method !== "POST") {
    return new Response(JSON.stringify({ error: "Method not allowed" }), { status: 405 });
  }

  const authHeader = req.headers.get("Authorization");
  if (!authHeader?.startsWith("Bearer ")) {
    return new Response(JSON.stringify({ error: "Unauthorized" }), { status: 401 });
  }

  const supabase = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY);
  const { data: userData, error: authError }ści } = await supabase.auth.getUser(
    authHeader.replace("Bearer ", "")
  );
  if (authError || !userData?.user) {
    return new Response(JSON.stringify({ error: "Unauthorized" }), { status: 401 });
  }
  const user = userData.user;

  const { callId }: { callId: string } = await req.json();
  if (!callId || typeof callId !== "string") {
    return new Response(JSON.stringify({ error: "callId required" }), { status: 400 });
  }

  // Get the call data to verify permissions and get channel info
  const { data: call, error: callError } = await supabase
    .from("calls")
    .select("id, agora_channel, caller_id, callee_id, caller_agora_uid")
    .eq("id", callId)
    .single();

  if (callError || !call) {
    return new Response(JSON.stringify({ error: "Call not found" }), { status: 404 });
  }

  // Only the caller or the callee can request a new token
  if (call.caller_id !== user.id && call.callee_id !== user.id) {
    return new Response(JSON.stringify({ error: "Unauthorized to refresh token" }), { status: 403 });
  }

  const agoraChannel = call.agora_channel;
  const uid = call.caller_agora_uid;

  // New token for the call
  const tokenExpiresAt = Math.floor(Date.now() / 1000) + TOKEN_TTL_SECONDS;
  const rtcToken = RtcTokenBuilder.buildTokenWithUid(
    AGORA_APP_ID, AGORA_APP_CERTIFICATE, agoraChannel, uid, 1, tokenExpiresAt, tokenExpiresAt
  );
  const rtmToken = RtmTokenBuilder.buildToken(
    AGORA_APP_ID, AGORA_APP_CERTIFICATE, String(uid), 1, tokenExpiresAt
  );

  // Update the call with new tokens
  const { error: updateError } = await supabase
    .from("calls")
    .update({
      agora_rtc_token: rtcToken,
      agora_rtm_token: rtmToken,
      created_at: new Date().toISOString(), // Reset lifetime
    })
    .eq("id", callId);

  if (updateError) {
    console.error("[Call-join] Token refresh error:", updateError);
    return new Response(JSON.stringify({ error: "Failed to refresh token" }), { status: 500 });
  }

  return new Response(
    JSON.stringify({
      rtcToken,
      rtmToken,
      agoraChannel,
      uid,
      expiresAt: tokenExpiresAt,
    }),
    { headers: { "Content-Type": "application/json" } }
  );
});
