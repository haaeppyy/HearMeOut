-- Prevent a retried call-creation request from creating duplicate calls.
ALTER TABLE public.calls
  ADD COLUMN IF NOT EXISTS idempotency_key TEXT;

CREATE UNIQUE INDEX IF NOT EXISTS idx_calls_caller_idempotency
  ON public.calls(caller_id, idempotency_key)
  WHERE idempotency_key IS NOT NULL;
