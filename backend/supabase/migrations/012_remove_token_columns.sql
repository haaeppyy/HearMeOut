-- Remove token columns from calls table as part of security hardening.
-- Tokens are now returned in the HTTP response and not stored on the device.
ALTER TABLE public.calls DROP COLUMN agora_rtc_token;
ALTER TABLE public.calls DROP COLUMN agora_rtm_token;

COMMENT ON COLUMN public.calls.agora_rtc_token IS
  'Replaced by HTTP response token; stored on device for security reasons';
COMMENT ON COLUMN public.calls.agora_rtm_token IS
  'Replaced by HTTP response token; stored on device for security reasons';
