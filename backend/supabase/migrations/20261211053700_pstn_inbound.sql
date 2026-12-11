-- RECORD ONLY: already applied to live as version 20261211053700 (name: pstn_inbound). Do not re-run via db push.
-- Inbound phone (PSTN) calls -> app user.
-- Written against the LIVE schema of project moxklalfnzslttsvpmrr (not the repo's
-- 001_calls.sql): live `calls` already has caller_phone, caller_display_name,
-- answered_at, and has NO agora_rtc_token / agora_rtm_token columns.
-- Safe on current data: 21 rows, all call_type='voip', 0 pstn.
-- Re-runnable (IF NOT EXISTS / IF EXISTS everywhere).

-- 1. A phone-number caller has no auth.users row.
ALTER TABLE public.calls ALTER COLUMN caller_id DROP NOT NULL;

-- 2. New columns.
ALTER TABLE public.calls
  ADD COLUMN IF NOT EXISTS forwarded_from TEXT,
  ADD COLUMN IF NOT EXISTS direction TEXT NOT NULL DEFAULT 'outbound'
    CHECK (direction IN ('inbound', 'outbound'));

-- 3. Replace the contact check. Old rule: voip needs callee_id; pstn needs callee_phone.
ALTER TABLE public.calls DROP CONSTRAINT IF EXISTS calls_contact_check;
ALTER TABLE public.calls ADD CONSTRAINT calls_contact_check CHECK (
  (call_type = 'voip' AND caller_id IS NOT NULL AND callee_id IS NOT NULL)
  OR (call_type = 'pstn' AND direction = 'inbound'
      AND callee_id IS NOT NULL AND caller_phone IS NOT NULL)
  OR (call_type = 'pstn' AND direction = 'outbound'
      AND caller_id IS NOT NULL AND callee_phone IS NOT NULL)
);

-- 4. Vobiz may retry a webhook; one row per provider call id.
CREATE UNIQUE INDEX IF NOT EXISTS uq_calls_provider_sid
  ON public.calls (provider, provider_call_sid)
  WHERE provider_call_sid IS NOT NULL;

-- 5. Which app user answers which number. Service role only (RLS on, no policies).
--    Later, "individual number per user" is just more rows here.
CREATE TABLE IF NOT EXISTS public.inbound_routes (
  did        TEXT PRIMARY KEY,                       -- E.164 with +, e.g. +918064271503
  user_id    UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
ALTER TABLE public.inbound_routes ENABLE ROW LEVEL SECURITY;

-- 6. POC route: Vobiz number -> test account "anushk".
INSERT INTO public.inbound_routes (did, user_id)
VALUES ('+918064271503', '42780e46-a37a-4933-b629-dd27662e72b4')
ON CONFLICT (did) DO UPDATE SET user_id = EXCLUDED.user_id;
