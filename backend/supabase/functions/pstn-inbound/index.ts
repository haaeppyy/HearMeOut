/// Vobiz Answer/Hangup webhook: an inbound phone call -> ring an app user.
///
/// Deploy with verify_jwt = false (Vobiz can't send a Supabase JWT).
/// Authentication is the shared secret in the URL: ...?key=<VOBIZ_WEBHOOK_KEY>
///
/// Step 2 behaviour (no bridge yet): the app rings; the phone caller hears a hold
/// message for ~25s and is then hung up. No two-way audio until BRIDGE_WSS is set.

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { sendVoipPush } from "../_shared/push.ts";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const WEBHOOK_KEY = Deno.env.get("VOBIZ_WEBHOOK_KEY");
const PUSH_ENABLED = Deno.env.get("PUSH_ENABLED") === "true";
const BRIDGE_WSS = Deno.env.get("BRIDGE_WSS");
const MAX_CALLS_PER_MINUTE_PER_NUMBER = 5;

const xml = (body: string) =>
  new Response(`<?xml version="1.0" encoding="UTF-8"?>${body}`, {
    headers: { "Content-Type": "application/xml" },
  });
const escXml = (s: string) =>
  s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
const reject = (msg: string) => xml(`<Response><Speak>${msg}</Speak><Hangup/></Response>`);
const plus = (n: string | null) => (n ? (n.startsWith("+") ? n : `+${n}`) : null);

function safeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let r = 0;
  for (let i = 0; i < a.length; i++) r |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return r === 0;
}

function callInstructions(callId: string): Response {
  if (BRIDGE_WSS) {
    const url = escXml(`${BRIDGE_WSS}?callId=${callId}`);
    return xml(
      `<Response><Stream bidirectional="true" keepCallAlive="true" ` +
        `contentType="audio/x-l16;rate=16000">${url}</Stream></Response>`,
    );
  }
  return xml(
    `<Response><Speak>Connecting you. Please hold.</Speak><Wait length="25"/><Hangup/></Response>`,
  );
}

Deno.serve(async (req) => {
  const key = new URL(req.url).searchParams.get("key") ?? "";
  if (!WEBHOOK_KEY || !safeEqual(key, WEBHOOK_KEY)) {
    return new Response("forbidden", { status: 403 });
  }

  const f = new URLSearchParams(await req.text());
  const sid = f.get("CallUUID");
  if (!sid) return xml("<Response><Hangup/></Response>");

  const sb = createClient(SUPABASE_URL, SERVICE_KEY);
  const event = f.get("Event");

  if (event === "Hangup") {
    const now = new Date().toISOString();
    await sb.from("calls").update({ status: "missed", ended_at: now })
      .eq("provider", "vobiz").eq("provider_call_sid", sid).eq("status", "ringing");
    await sb.from("calls").update({ status: "ended", ended_at: now })
      .eq("provider", "vobiz").eq("provider_call_sid", sid)
      .in("status", ["created", "bridging", "active"]);
    return xml("<Response/>");
  }
  if (event !== "StartApp") return xml("<Response/>");

  const did = plus(f.get("To"));
  const from = plus(f.get("From"));
  const forwardedFrom = plus(f.get("ForwardedFrom"));
  if (!did || !from) return reject("Sorry, this call cannot be completed.");

  const { data: route } = await sb.from("inbound_routes")
    .select("user_id").eq("did", did).maybeSingle();
  if (!route) return reject("This number is not in service.");

  const since = new Date(Date.now() - 60_000).toISOString();
  const { count } = await sb.from("calls")
    .select("id", { count: "exact", head: true })
    .eq("direction", "inbound").eq("caller_phone", from).gte("created_at", since);
  if ((count ?? 0) >= MAX_CALLS_PER_MINUTE_PER_NUMBER) {
    return reject("Too many calls. Please try again later.");
  }

  const channel = `call-${crypto.randomUUID()}`;
  const botUid = Math.floor(Math.random() * 1_000_000) + 1;

  const { data: call, error } = await sb.from("calls").insert({
    call_type: "pstn",
    direction: "inbound",
    status: "ringing",
    callee_id: route.user_id,
    caller_phone: from,
    caller_display_name: from,
    forwarded_from: forwardedFrom,
    agora_channel: channel,
    caller_agora_uid: botUid,
    provider: "vobiz",
    provider_call_sid: sid,
  }).select("id").single();

  if (error) {
    if (error.code === "23505") {
      const { data: existing } = await sb.from("calls").select("id")
        .eq("provider", "vobiz").eq("provider_call_sid", sid).maybeSingle();
      if (existing) return callInstructions(existing.id);
    }
    console.error("[pstn-inbound] insert failed:", error);
    return reject("Sorry, this call cannot be completed.");
  }

  if (PUSH_ENABLED) {
    // deno-lint-ignore no-explicit-any
    const rt = (globalThis as any).EdgeRuntime;
    const push = sendVoipPush(route.user_id, {
      callId: call.id,
      channelName: channel,
      callerId: "pstn",
      callerName: from,
      callerPhone: from,
    });
    if (rt?.waitUntil) rt.waitUntil(push); else await push;
  }

  return callInstructions(call.id);
});
