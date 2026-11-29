-- APNA KAAM payments and provider payout readiness.
-- Backwards-compatible: manual admin verification remains enabled until merchant API credentials are configured.

alter table public.job_payments
  add column if not exists gateway_reference text,
  add column if not exists gateway_verified_by uuid references public.profiles(id),
  add column if not exists gateway_verified_at timestamptz;

do $$
begin
  if not exists (select 1 from pg_constraint where conrelid='public.job_payments'::regclass and conname='job_payments_gateway_reference_length') then
    alter table public.job_payments add constraint job_payments_gateway_reference_length
      check (gateway_reference is null or char_length(gateway_reference) between 4 and 120);
  end if;
end $$;

create unique index if not exists job_payments_gateway_reference_unique
  on public.job_payments(payment_method, gateway_reference)
  where gateway_reference is not null and gateway_reference <> '';

alter table public.provider_commission_entries
  add column if not exists collected_at timestamptz,
  add column if not exists collected_by uuid references public.profiles(id),
  add column if not exists collection_note text;

-- Record exactly one 5% commission entry for every completed job whose payment is admin-confirmed.
-- Digital payments are treated as received by the platform after admin verification.
-- Cash payments remain receivable from the provider until separately marked collected.
create or replace function private.record_paid_job_commission()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_provider_id uuid;
  v_job_status text;
  v_commission numeric(12,2);
  v_collection_status text;
begin
  if new.payment_status is distinct from 'paid' then
    return new;
  end if;

  select r.assigned_provider_id, r.status
    into v_provider_id, v_job_status
  from public.service_requests r
  where r.id = new.request_id;

  if v_job_status is distinct from 'completed' or v_provider_id is null then
    raise exception 'A completed job with an assigned provider is required before confirming payment';
  end if;

  if new.service_amount is null or new.service_amount <= 0 then
    raise exception 'A valid service amount is required';
  end if;

  v_commission := pg_catalog.round(new.service_amount * 0.05, 2);
  v_collection_status := case when new.payment_method = 'cash' then 'awaiting_gateway' else 'collected' end;

  insert into public.provider_commission_entries
    (request_id, provider_id, service_amount, commission_rate, commission_amount,
     payment_method, collection_status, collected_at, collected_by, collection_note)
  values
    (new.request_id, v_provider_id, new.service_amount, 0.0500, v_commission,
     coalesce(new.payment_method, 'other'), v_collection_status,
     case when v_collection_status = 'collected' then pg_catalog.coalesce(new.confirmed_at, pg_catalog.now()) else null end,
     case when v_collection_status = 'collected' then new.confirmed_by else null end,
     case when v_collection_status = 'collected' then 'Payment verified by administrator; 5% retained by platform' else null end)
  on conflict (request_id) do nothing;

  return new;
end;
$function$;

drop trigger if exists job_payment_record_paid_commission on public.job_payments;
create trigger job_payment_record_paid_commission
after insert or update of payment_status on public.job_payments
for each row
when (new.payment_status = 'paid')
execute function private.record_paid_job_commission();

create table if not exists public.provider_payout_requests (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null unique references public.service_requests(id) on delete restrict,
  provider_id uuid not null references public.provider_profiles(user_id) on delete restrict,
  payout_amount numeric(12,2) not null check (payout_amount > 0),
  payout_method text not null check (payout_method in ('easypaisa','jazzcash','bank')),
  account_title text not null check (char_length(account_title) between 2 and 100),
  destination_account text not null check (char_length(destination_account) between 5 and 120),
  status text not null default 'pending' check (status in ('pending','approved','rejected','paid')),
  admin_note text not null default '',
  payout_reference text,
  reviewed_by uuid references public.profiles(id),
  reviewed_at timestamptz,
  paid_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists provider_payout_requests_provider_created_idx
  on public.provider_payout_requests(provider_id, created_at desc);
create index if not exists provider_payout_requests_status_created_idx
  on public.provider_payout_requests(status, created_at desc);

alter table public.provider_payout_requests enable row level security;
drop policy if exists provider_payout_requests_read_own_or_admin on public.provider_payout_requests;
create policy provider_payout_requests_read_own_or_admin
  on public.provider_payout_requests for select to authenticated
  using (provider_id = (select auth.uid()) or (select auth.jwt() -> 'app_metadata' ->> 'role') = 'admin');

revoke all on public.provider_payout_requests from anon, authenticated;
grant select on public.provider_payout_requests to authenticated;

create or replace function public.request_provider_payout(
  p_request_id uuid,
  p_method text,
  p_account_title text,
  p_destination_account text
)
returns uuid
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_amount numeric(12,2);
  v_provider_id uuid;
  v_payment_method text;
  v_payout_id uuid;
begin
  if v_uid is null then raise exception 'AUTH_REQUIRED'; end if;
  if p_method not in ('easypaisa','jazzcash','bank') then raise exception 'INVALID_PAYOUT_METHOD'; end if;
  if pg_catalog.char_length(pg_catalog.btrim(coalesce(p_account_title,''))) not between 2 and 100 then raise exception 'INVALID_ACCOUNT_TITLE'; end if;
  if pg_catalog.char_length(pg_catalog.btrim(coalesce(p_destination_account,''))) not between 5 and 120 then raise exception 'INVALID_DESTINATION_ACCOUNT'; end if;

  select r.assigned_provider_id, r.status, p.service_amount, p.payment_method
    into v_provider_id, v_payment_method, v_amount, p_method
  from public.service_requests r
  join public.job_payments p on p.request_id = r.id
  where r.id = p_request_id and p.payment_status = 'paid'
  for update of r, p;

  if not found or v_provider_id is distinct from v_uid then raise exception 'PAID_JOB_NOT_FOUND_FOR_PROVIDER'; end if;
  if v_payment_method = 'cash' then raise exception 'CASH_JOBS_DO_NOT_QUALIFY_FOR_PLATFORM_PAYOUT'; end if;
  if not exists (select 1 from public.service_requests r where r.id=p_request_id and r.status='completed') then
    raise exception 'JOB_NOT_COMPLETED';
  end if;
  if not exists (select 1 from public.provider_commission_entries c where c.request_id=p_request_id and c.provider_id=v_uid and c.collection_status='collected') then
    raise exception 'PLATFORM_PAYMENT_NOT_RECONCILED';
  end if;

  insert into public.provider_payout_requests
    (request_id, provider_id, payout_amount, payout_method, account_title, destination_account)
  values
    (p_request_id, v_uid, pg_catalog.round(v_amount * 0.95, 2), p_method,
     pg_catalog.btrim(p_account_title), pg_catalog.btrim(p_destination_account))
  returning id into v_payout_id;

  return v_payout_id;
exception
  when unique_violation then raise exception 'PAYOUT_ALREADY_REQUESTED_FOR_THIS_JOB';
end;
$function$;

create or replace function public.admin_review_provider_payout(
  p_payout_id uuid,
  p_status text,
  p_note text default null,
  p_reference text default null
)
returns void
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_row public.provider_payout_requests%rowtype;
begin
  if auth.uid() is null then raise exception 'AUTH_REQUIRED'; end if;
  if coalesce(auth.jwt() -> 'app_metadata' ->> 'role','') <> 'admin' then raise exception 'ADMIN_ONLY'; end if;
  if p_status not in ('approved','rejected','paid') then raise exception 'INVALID_PAYOUT_STATUS'; end if;

  select * into v_row from public.provider_payout_requests where id=p_payout_id for update;
  if not found then raise exception 'PAYOUT_NOT_FOUND'; end if;

  if p_status in ('approved','rejected') and v_row.status <> 'pending' then raise exception 'PAYOUT_ALREADY_REVIEWED'; end if;
  if p_status = 'paid' and v_row.status <> 'approved' then raise exception 'PAYOUT_MUST_BE_APPROVED_BEFORE_MARKING_PAID'; end if;
  if p_status = 'paid' and pg_catalog.char_length(pg_catalog.btrim(coalesce(p_reference,''))) < 4 then
    raise exception 'PAYOUT_REFERENCE_REQUIRED';
  end if;

  update public.provider_payout_requests
  set status=p_status,
      admin_note=pg_catalog.left(coalesce(p_note,''),500),
      payout_reference=case when p_status='paid' then pg_catalog.left(pg_catalog.btrim(p_reference),120) else payout_reference end,
      reviewed_by=auth.uid(),
      reviewed_at=pg_catalog.now(),
      paid_at=case when p_status='paid' then pg_catalog.now() else paid_at end
  where id=p_payout_id;
end;
$function$;

create or replace function public.admin_mark_commission_collected(
  p_request_id uuid,
  p_note text default null
)
returns void
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if auth.uid() is null then raise exception 'AUTH_REQUIRED'; end if;
  if coalesce(auth.jwt() -> 'app_metadata' ->> 'role','') <> 'admin' then raise exception 'ADMIN_ONLY'; end if;

  update public.provider_commission_entries
  set collection_status='collected',
      collected_at=pg_catalog.now(),
      collected_by=auth.uid(),
      collection_note=pg_catalog.left(coalesce(p_note,'Commission received from provider'),500)
  where request_id=p_request_id and collection_status='awaiting_gateway';

  if not found then raise exception 'UNPAID_COMMISSION_ENTRY_NOT_FOUND'; end if;
end;
$function$;

revoke all on function public.request_provider_payout(uuid,text,text,text) from public, anon;
grant execute on function public.request_provider_payout(uuid,text,text,text) to authenticated;
revoke all on function public.admin_review_provider_payout(uuid,text,text,text) from public, anon;
grant execute on function public.admin_review_provider_payout(uuid,text,text,text) to authenticated;
revoke all on function public.admin_mark_commission_collected(uuid,text) from public, anon;
grant execute on function public.admin_mark_commission_collected(uuid,text) to authenticated;

comment on table public.provider_payout_requests is
'Provider payout requests for 95% of completed jobs paid through the platform. Admin verifies and marks external transfers manually until an approved payment API is configured.';
