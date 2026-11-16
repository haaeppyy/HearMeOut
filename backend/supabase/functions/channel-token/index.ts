import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { RtcTokenBuilder, RtmTokenBuilder } from "https://esm.sh/agora-access-token@2";

const AGORA_APP_ID = Deno.env.get("AGORA_APP_ID")!;
const AGORA_APP_CERTIFICATE = Deno.env.get("AGORA_APP_CERTIFICATE")!;
const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const TTL_SECONDS = 3600;

serve(async (req) => {
  if (req.method !== "POST") {
    return new Response(JSON.stringify({ error: "Method not allowed" }), { status: 405 });
  }
  const authorization = req.headers.get("Authorization");
  if (!authorization?.startsWith("Bearer ")) {
    return new Response(JSON.stringify({ error: "Unauthorized" }), { status: 401 });
  }
  const supabase = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY);
  const { data, error } = await supabase.auth.getUser(authorization.slice(7));
  if (error || !data.user) {
    return new Response(JSON.stringify({ error: "Unauthorized" }), { status: 401 });
  }
  const { channel } = await req.json().catch(() => ({}));
  if (typeof channel !== "string" || !/^[A-Za-z0-9_-]{1,64}$/.test(channel)) {
    return new Response(JSON.stringify({ error: "Invalid channel" }), { status: 400 });
  }
  const uid = Math.floor(Math.random() * 1_000_000) + 1;
  // Agora expects absolute Unix timestamps here, not a relative duration.
  const tokenExpiresAt = Math.floor(Date.now() / 1000) + TTL_SECONDS;
  const rtcToken = RtcTokenBuilder.buildTokenWithUid(
    AGORA_APP_ID, AGORA_APP_CERTIFICATE, channel, uid, 1, tokenExpiresAt, tokenExpiresAt
  );
  const rtmToken = RtmTokenBuilder.buildToken(
    AGORA_APP_ID, AGORA_APP_CERTIFICATE, String(uid), 1, tokenExpiresAt
  );
  return Response.json({ agoraChannel: channel, rtcToken, rtmToken, uid });
});
