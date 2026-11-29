-- Require a transaction reference before an admin can confirm any non-cash payment.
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
  if new.payment_method in ('easypaisa','jazzcash','bank')
     and pg_catalog.char_length(pg_catalog.btrim(coalesce(new.gateway_reference,''))) < 4 then
    raise exception 'A valid transaction reference is required before confirming a digital payment';
  end if;

  v_commission := pg_catalog.round(new.service_amount * 0.05, 2);
  v_collection_status := case when new.payment_method = 'cash' then 'awaiting_gateway' else 'collected' end;

  insert into public.provider_commission_entries
    (request_id, provider_id, service_amount, commission_rate, commission_amount,
     payment_method, collection_status, collected_at, collected_by, collection_note)
  values
    (new.request_id, v_provider_id, new.service_amount, 0.0500, v_commission,
     coalesce(new.payment_method, 'other'), v_collection_status,
     case when v_collection_status = 'collected' then coalesce(new.confirmed_at, pg_catalog.now()) else null end,
     case when v_collection_status = 'collected' then new.confirmed_by else null end,
     case when v_collection_status = 'collected' then 'Payment verified by administrator; 5% retained by platform' else null end)
  on conflict (request_id) do nothing;

  return new;
end;
$function$;
