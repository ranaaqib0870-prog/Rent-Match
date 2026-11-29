create table if not exists public.provider_verification_documents (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  cnic_number text not null check (cnic_number ~ '^[0-9]{5}-[0-9]{7}-[0-9]$'),
  cnic_front_path text not null,
  cnic_back_path text not null,
  selfie_path text not null,
  review_status text not null default 'pending' check (review_status in ('pending','approved','rejected')),
  submitted_at timestamptz not null default now(),
  reviewed_at timestamptz,
  reviewed_by uuid references public.profiles(id),
  review_note text
);
alter table public.provider_verification_documents enable row level security;
revoke all on public.provider_verification_documents from anon, public;
grant select, insert, update on public.provider_verification_documents to authenticated;

drop policy if exists provider_verification_read_own_or_admin on public.provider_verification_documents;
create policy provider_verification_read_own_or_admin
on public.provider_verification_documents for select to authenticated
using ((select auth.uid()) = user_id or (select auth.jwt() -> 'app_metadata' ->> 'role') = 'admin');

drop policy if exists provider_verification_insert_own on public.provider_verification_documents;
create policy provider_verification_insert_own
on public.provider_verification_documents for insert to authenticated
with check ((select auth.uid()) = user_id and review_status = 'pending' and reviewed_at is null and reviewed_by is null);

drop policy if exists provider_verification_update_own_pending on public.provider_verification_documents;
create policy provider_verification_update_own_pending
on public.provider_verification_documents for update to authenticated
using ((select auth.uid()) = user_id and review_status = 'pending')
with check ((select auth.uid()) = user_id and review_status = 'pending' and reviewed_at is null and reviewed_by is null);

drop policy if exists provider_verification_admin_update on public.provider_verification_documents;
create policy provider_verification_admin_update
on public.provider_verification_documents for update to authenticated
using ((select auth.jwt() -> 'app_metadata' ->> 'role') = 'admin')
with check ((select auth.jwt() -> 'app_metadata' ->> 'role') = 'admin');

create or replace function public.guard_provider_verification_review()
returns trigger language plpgsql set search_path = ''
as $function$
begin
  if (new.review_status, new.reviewed_at, new.reviewed_by, new.review_note)
     is distinct from
     (old.review_status, old.reviewed_at, old.reviewed_by, old.review_note)
     and coalesce(auth.jwt() -> 'app_metadata' ->> 'role', '') <> 'admin' then
    raise exception 'ADMIN_REVIEW_REQUIRED';
  end if;
  return new;
end;
$function$;
revoke all on function public.guard_provider_verification_review() from public, anon, authenticated;
drop trigger if exists guard_provider_verification_review on public.provider_verification_documents;
create trigger guard_provider_verification_review
before update on public.provider_verification_documents
for each row execute function public.guard_provider_verification_review();

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('provider-verification-private','provider-verification-private',false,10485760,
        array['image/jpeg','image/png','image/webp','application/pdf'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists provider_verification_upload_own on storage.objects;
create policy provider_verification_upload_own
on storage.objects for insert to authenticated
with check (bucket_id = 'provider-verification-private'
  and (storage.foldername(name))[1] = (select auth.uid()::text));

create policy provider_verification_read_own_or_admin
on storage.objects for select to authenticated
using (bucket_id = 'provider-verification-private'
  and ((storage.foldername(name))[1] = (select auth.uid()::text)
       or (select auth.jwt() -> 'app_metadata' ->> 'role') = 'admin'));

drop policy if exists provider_verification_delete_admin on storage.objects;
create policy provider_verification_delete_admin
on storage.objects for delete to authenticated
using (bucket_id = 'provider-verification-private'
  and (select auth.jwt() -> 'app_metadata' ->> 'role') = 'admin');
