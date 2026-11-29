create table if not exists public.job_safety_otps (
  request_id uuid not null references public.service_requests(id) on delete cascade,
  phase text not null check (phase in ('start','completion')),
  code_hash bytea not null,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  attempts integer not null default 0 check (attempts between 0 and 5),
  verified_at timestamptz,
  primary key (request_id, phase)
);
alter table public.job_safety_otps enable row level security;
revoke all on public.job_safety_otps from anon, authenticated, public;

create table if not exists public.job_safety_alerts (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.service_requests(id) on delete cascade,
  reporter_id uuid not null references public.profiles(id),
  details text,
  status text not null default 'open' check (status in ('open','acknowledged','resolved')),
  created_at timestamptz not null default now(),
  resolved_at timestamptz
);
alter table public.job_safety_alerts enable row level security;
grant select, insert, update on public.job_safety_alerts to authenticated;
revoke all on public.job_safety_alerts from anon, public;
drop policy if exists job_safety_alert_read_participants_admin on public.job_safety_alerts;
create policy job_safety_alert_read_participants_admin on public.job_safety_alerts
for select to authenticated using (
  reporter_id = (select auth.uid())
  or exists (select 1 from public.service_requests r where r.id=request_id and
    (r.customer_id=(select auth.uid()) or r.assigned_provider_id=(select auth.uid())))
  or (select auth.jwt() -> 'app_metadata' ->> 'role') = 'admin'
);
drop policy if exists job_safety_alert_insert_participant on public.job_safety_alerts;
create policy job_safety_alert_insert_participant on public.job_safety_alerts
for insert to authenticated with check (
  reporter_id=(select auth.uid()) and status='open' and resolved_at is null
  and exists (select 1 from public.service_requests r where r.id=request_id and
    (r.customer_id=(select auth.uid()) or r.assigned_provider_id=(select auth.uid()))
    and r.status in ('accepted','in_progress'))
);
drop policy if exists job_safety_alert_admin_update on public.job_safety_alerts;
create policy job_safety_alert_admin_update on public.job_safety_alerts
for update to authenticated using ((select auth.jwt() -> 'app_metadata' ->> 'role')='admin')
with check ((select auth.jwt() -> 'app_metadata' ->> 'role')='admin');

create or replace function public.generate_job_safety_otp(p_request_id uuid, p_phase text)
returns text language plpgsql security definer set search_path = ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_job public.service_requests%rowtype;
  v_bytes bytea;
  v_code text;
  v_existing public.job_safety_otps%rowtype;
begin
  if v_uid is null then raise exception 'AUTH_REQUIRED'; end if;
  if p_phase not in ('start','completion') then raise exception 'INVALID_PHASE'; end if;
  select * into v_job from public.service_requests where id=p_request_id for update;
  if not found or v_job.customer_id <> v_uid then raise exception 'NOT_JOB_CUSTOMER'; end if;
  if v_job.assigned_provider_id is null then raise exception 'PROVIDER_NOT_ASSIGNED'; end if;
  if (p_phase='start' and v_job.status <> 'accepted') or
     (p_phase='completion' and v_job.status <> 'in_progress') then raise exception 'JOB_PHASE_NOT_READY'; end if;
  select * into v_existing from public.job_safety_otps where request_id=p_request_id and phase=p_phase for update;
  if found and v_existing.verified_at is not null then raise exception 'OTP_ALREADY_USED'; end if;
  if found and v_existing.created_at > now() - interval '60 seconds' then raise exception 'OTP_RATE_LIMITED'; end if;
  v_bytes := extensions.gen_random_bytes(4);
  v_code := lpad((((get_byte(v_bytes,0)::bigint << 24) +
                   (get_byte(v_bytes,1)::bigint << 16) +
                   (get_byte(v_bytes,2)::bigint << 8) +
                    get_byte(v_bytes,3)::bigint) % 1000000)::text,6,'0');
  insert into public.job_safety_otps(request_id,phase,code_hash,created_at,expires_at,attempts,verified_at)
  values(p_request_id,p_phase,extensions.digest(v_code || p_request_id::text || p_phase,'sha256'),
         now(),now()+interval '10 minutes',0,null)
  on conflict(request_id,phase) do update set code_hash=excluded.code_hash,created_at=now(),
    expires_at=excluded.expires_at,attempts=0,verified_at=null;
  return v_code;
end;
$function$;

create or replace function public.verify_job_safety_otp(p_request_id uuid, p_phase text, p_code text)
returns boolean language plpgsql security definer set search_path = ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_job public.service_requests%rowtype;
  v_otp public.job_safety_otps%rowtype;
  v_next_status text;
begin
  if v_uid is null then raise exception 'AUTH_REQUIRED'; end if;
  if p_phase not in ('start','completion') then raise exception 'INVALID_PHASE'; end if;
  select * into v_job from public.service_requests where id=p_request_id for update;
  if not found or v_job.assigned_provider_id <> v_uid then raise exception 'NOT_ASSIGNED_PROVIDER'; end if;
  if (p_phase='start' and v_job.status <> 'accepted') or
     (p_phase='completion' and v_job.status <> 'in_progress') then raise exception 'JOB_PHASE_NOT_READY'; end if;
  select * into v_otp from public.job_safety_otps where request_id=p_request_id and phase=p_phase for update;
  if not found then raise exception 'OTP_NOT_GENERATED'; end if;
  if v_otp.verified_at is not null then raise exception 'OTP_ALREADY_USED'; end if;
  if v_otp.expires_at < now() then raise exception 'OTP_EXPIRED'; end if;
  if v_otp.attempts >= 5 then raise exception 'OTP_ATTEMPTS_EXCEEDED'; end if;
  if p_code !~ '^[0-9]{6}$' or
     v_otp.code_hash <> extensions.digest(coalesce(p_code,'') || p_request_id::text || p_phase,'sha256') then
    update public.job_safety_otps set attempts=attempts+1 where request_id=p_request_id and phase=p_phase;
    return false;
  end if;
  update public.job_safety_otps set verified_at=now() where request_id=p_request_id and phase=p_phase;
  v_next_status := case when p_phase='start' then 'in_progress' else 'completed' end;
  update public.service_requests set status=v_next_status,updated_at=now() where id=p_request_id;
  return true;
end;
$function$;
revoke all on function public.generate_job_safety_otp(uuid,text) from public, anon;
revoke all on function public.verify_job_safety_otp(uuid,text,text) from public, anon;
grant execute on function public.generate_job_safety_otp(uuid,text) to authenticated;
grant execute on function public.verify_job_safety_otp(uuid,text,text) to authenticated;