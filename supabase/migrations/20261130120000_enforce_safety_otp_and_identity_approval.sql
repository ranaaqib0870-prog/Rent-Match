-- Require verified OTPs before provider job state transitions.
-- Only Admin-approved identity documents can produce a Verified provider.

create or replace function public.guard_provider_verification_status()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.verification_status is distinct from old.verification_status
     and coalesce(auth.jwt() -> 'app_metadata' ->> 'role', '') <> 'admin' then
    raise exception 'ADMIN_VERIFICATION_REQUIRED';
  end if;
  if new.verification_status = 'verified' and not exists (
    select 1 from public.provider_verification_documents d
    where d.user_id = new.user_id and d.review_status = 'approved'
  ) then raise exception 'IDENTITY_DOCUMENTS_NOT_APPROVED'; end if;
  return new;
end;
$$;

create or replace function public.guard_provider_verification_review()
returns trigger language plpgsql set search_path = '' as $$
declare v_admin boolean := coalesce(auth.jwt() -> 'app_metadata' ->> 'role', '') = 'admin';
begin
  if v_admin then return new; end if;
  if old.user_id = auth.uid() and old.review_status = 'rejected'
     and new.review_status = 'pending' and new.reviewed_at is null
     and new.reviewed_by is null and new.review_note is null
     and new.user_id = old.user_id then return new; end if;
  if (new.review_status,new.reviewed_at,new.reviewed_by,new.review_note)
     is distinct from (old.review_status,old.reviewed_at,old.reviewed_by,old.review_note)
  then raise exception 'ADMIN_REVIEW_REQUIRED'; end if;
  return new;
end;
$$;

drop policy if exists provider_verification_update_own_pending on public.provider_verification_documents;
create policy provider_verification_update_own_pending
on public.provider_verification_documents for update to authenticated
using (user_id = (select auth.uid()) and review_status in ('pending','rejected'))
with check (user_id = (select auth.uid()) and review_status = 'pending' and reviewed_at is null and reviewed_by is null);

create or replace function public.enforce_job_safety_otp_transition()
returns trigger language plpgsql set search_path = '' as $$
begin
  if old.status = 'accepted' and new.status = 'in_progress' and not exists (
    select 1 from public.job_safety_otps o where o.request_id = old.id
      and o.phase = 'start' and o.verified_at is not null
  ) then raise exception 'JOB_START_OTP_REQUIRED'; end if;
  if old.status = 'in_progress' and new.status = 'completed' and not exists (
    select 1 from public.job_safety_otps o where o.request_id = old.id
      and o.phase = 'completion' and o.verified_at is not null
  ) then raise exception 'JOB_COMPLETION_OTP_REQUIRED'; end if;
  return new;
end;
$$;

drop trigger if exists enforce_job_safety_otp_transition on public.service_requests;
create trigger enforce_job_safety_otp_transition before update of status
on public.service_requests for each row execute function public.enforce_job_safety_otp_transition();

revoke all on table public.job_safety_otps from anon, authenticated;
revoke all on function public.generate_job_safety_otp(uuid,text) from public, anon;
revoke all on function public.verify_job_safety_otp(uuid,text,text) from public, anon;
grant execute on function public.generate_job_safety_otp(uuid,text) to authenticated;
grant execute on function public.verify_job_safety_otp(uuid,text,text) to authenticated;
