/// Lets the callee fetch their own Agora RTC/RTM token to join a call
/// someone else already created. The original `/calls` endpoint only
/// issues a token for the caller's uid — the callee needs their own,
/// scoped to the same channel, once they actually answer. Without this,
/// there was no way for an answered incoming call to ever actually join
/// Agora, regardless of whether the push/CallKit UI worked.

import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { RtcTokenBuilder, RtmTokenBuilder } from "https://esm.sh/agora-access-token@2.0.0";

const AGORA_APP_ID = Deno.env.get("AGORA_APP_ID")!;
const AGORA_APP_CERTIFICATE = Deno.env.get("AGORA_APP_CERTIFICATE")!;
const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const configuredTTL = Number(Deno.env.get("AGORA_TOKEN_TTL") ?? 3600);
const TOKEN_TTL_SECONDS = Number.isFinite(configuredTTL) && configuredTTL > 0
  ? configuredTTL
  : 3600;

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

  let body: { callId?: string; renew?: boolean };
  try {
    body = await req.json();
  } catch {
    return new Response(JSON.stringify({ error: "Invalid JSON" }), { status: 400 });
  }
  const { callId } = body;
  if (!callId) {
    return new Response(JSON.stringify({ error: "callId required" }), { status: 400 });
  }

  const { data: call, error: fetchError } = await supabase
    .from("calls")
    .select("caller_id, callee_id, agora_channel, status, caller_agora_uid, callee_agora_uid")
    .eq("id", callId)
    .single();

  if (fetchError || !call) {
    return new Response(JSON.stringify({ error: "Call not found" }), { status: 404 });
  }
  if (body.renew === true) {
    const isCaller = call.caller_id === userData.user.id;
    const isCallee = call.callee_id === userData.user.id;
    if ((!isCaller && !isCallee) || call.status !== "active") {
      return new Response(JSON.stringify({ error: "Call is not active" }), { status: 403 });
    }

    const uid = isCaller ? call.caller_agora_uid : call.callee_agora_uid;
    if (!uid) {
      return new Response(JSON.stringify({ error: "No UID for this call" }), { status: 409 });
    }

    const tokenExpiresAt = Math.floor(Date.now() / 1000) + TOKEN_TTL_SECONDS;
    const rtcToken = RtcTokenBuilder.buildTokenWithUid(
      AGORA_APP_ID,
      AGORA_APP_CERTIFICATE,
      call.agora_channel,
      uid,
      1,
      tokenExpiresAt,
      tokenExpiresAt
    );

    return new Response(
      JSON.stringify({ rtcToken }),
      { headers: { "Content-Type": "application/json" } }
    );
  }

  // Only the callee can perform the initial join. The caller already has
  // their token from /calls.
  if (call.callee_id !== userData.user.id) {
    return new Response(JSON.stringify({ error: "Not your call to join" }), { status: 403 });
  }
  if (call.status !== "ringing" && call.status !== "active") {
    return new Response(JSON.stringify({ error: "This call is no longer active" }), { status: 410 });
  }

  // UID 0 asks Agora to assign one and must never be put in a generated
  // token. Also avoid sharing the caller's UID in the same channel.
  let uid: number;
  if (call.status === "active") {
    // Idempotent rejoin: always reuse the UID stored at first join.
    if (!call.callee_agora_uid) {
      return new Response(JSON.stringify({ error: "No callee UID for this call" }), { status: 409 });
    }
    uid = call.callee_agora_uid;
  } else if (call.callee_agora_uid) {
    // A second answer attempt reuses the UID reserved by the first one.
    uid = call.callee_agora_uid;
  } else {
    let candidate: number;
    do {
      candidate = Math.floor(Math.random() * 1_000_000) + 1;
    } while (candidate === call.caller_agora_uid);

    // Best-effort — the call becomes "active" once the callee is actually
    // issued a token to join, which is a close-enough proxy for "answered"
    // without needing a separate explicit "answered" signal from the client.
    // Conditional on status = 'ringing' so concurrent joins cannot both win.
    const { data: updatedCall, error: updateError } = await supabase
      .from("calls")
      .update({
        status: "active",
        callee_agora_uid: candidate,
        answered_at: new Date().toISOString(),
      })
      .eq("id", callId)
      .eq("status", "ringing")
      .select("callee_agora_uid")
      .maybeSingle();

    if (updateError) {
      console.error("[CallJoin] Failed to mark call active:", updateError);
      return new Response(JSON.stringify({ error: "Failed to join call" }), { status: 500 });
    }

    if (updatedCall) {
      uid = candidate;
    } else {
      // Lost the race (or the call ended meanwhile). Re-fetch and reuse the
      // stored callee UID rather than overwriting it or failing the accept.
      const { data: current, error: refetchError } = await supabase
        .from("calls")
        .select("status, callee_agora_uid")
        .eq("id", callId)
        .single();
      if (refetchError || !current) {
        return new Response(JSON.stringify({ error: "Call not found" }), { status: 404 });
      }
      if (current.status !== "active") {
        return new Response(JSON.stringify({ error: "This call is no longer active" }), { status: 410 });
      }
      if (!current.callee_agora_uid) {
        return new Response(JSON.stringify({ error: "No callee UID for this call" }), { status: 409 });
      }
      uid = current.callee_agora_uid;
    }
  }

  // Reserve the callee UID, but do not claim the call is active yet. The
  // client must confirm that Agora actually joined before /call-connected
  // moves ringing -> active.
  if (call.status === "ringing" && !call.callee_agora_uid) {
    const { data: reservedCall, error: reserveError } = await supabase
      .from("calls")
      .update({ callee_agora_uid: uid })
      .eq("id", callId)
      .eq("status", "ringing")
      .is("callee_agora_uid", null)
      .select("callee_agora_uid")
      .maybeSingle();

    if (reserveError) {
      console.error("[CallJoin] Failed to reserve callee UID:", reserveError);
      return new Response(JSON.stringify({ error: "Failed to join call" }), { status: 500 });
    }

    if (!reservedCall) {
      const { data: current, error: refetchError } = await supabase
        .from("calls")
        .select("status, callee_agora_uid")
        .eq("id", callId)
        .single();

      if (refetchError || !current) {
        return new Response(JSON.stringify({ error: "Call not found" }), { status: 404 });
      }
      if (current.status !== "ringing" && current.status !== "active") {
        return new Response(JSON.stringify({ error: "This call is no longer active" }), { status: 410 });
      }
      if (!current.callee_agora_uid) {
        return new Response(JSON.stringify({ error: "No callee UID for this call" }), { status: 409 });
      }
      uid = current.callee_agora_uid;
    }
  }

  // Agora expects absolute Unix timestamps here, not a relative duration.
  const tokenExpiresAt = Math.floor(Date.now() / 1000) + TOKEN_TTL_SECONDS;
  const rtcToken = RtcTokenBuilder.buildTokenWithUid(
    AGORA_APP_ID, AGORA_APP_CERTIFICATE, call.agora_channel, uid, 1, tokenExpiresAt, tokenExpiresAt
  );
  const rtmToken = RtmTokenBuilder.buildToken(
    AGORA_APP_ID, AGORA_APP_CERTIFICATE, String(uid), 1, tokenExpiresAt
  );

  return new Response(
    JSON.stringify({
      agoraChannel: call.agora_channel,
      rtcToken,
      rtmToken,
      uid,
    }),
    { headers: { "Content-Type": "application/json" } }
  );
});
