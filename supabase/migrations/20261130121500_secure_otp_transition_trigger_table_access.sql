-- Trigger reads the OTP table after direct table grants are revoked.
-- Run it as the migration owner, with a fixed empty search_path.
create or replace function public.enforce_job_safety_otp_transition()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if old.status = 'accepted' and new.status = 'in_progress' and not exists (
    select 1 from public.job_safety_otps o
    where o.request_id = old.id and o.phase = 'start' and o.verified_at is not null
  ) then raise exception 'JOB_START_OTP_REQUIRED'; end if;
  if old.status = 'in_progress' and new.status = 'completed' and not exists (
    select 1 from public.job_safety_otps o
    where o.request_id = old.id and o.phase = 'completion' and o.verified_at is not null
  ) then raise exception 'JOB_COMPLETION_OTP_REQUIRED'; end if;
  return new;
end;
$$;
