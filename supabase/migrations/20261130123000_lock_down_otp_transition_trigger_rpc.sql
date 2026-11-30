-- Trigger-only SECURITY DEFINER function; do not expose it as an RPC endpoint.
revoke all on function public.enforce_job_safety_otp_transition() from public, anon, authenticated;
