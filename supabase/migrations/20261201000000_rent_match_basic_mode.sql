
create table if not exists public.rent_match_listings (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  owner_name text not null,
  contact_phone text not null,
  property_type text not null check (property_type in ('house','shop')),
  area text not null,
  monthly_rent numeric(12,2) not null check (monthly_rent > 0),
  advance_amount numeric(12,2) not null default 0 check (advance_amount >= 0),
  size text not null default '',
  description text not null default '',
  photo_urls text[] not null default '{}',
  status text not null default 'active' check (status in ('active','removed')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.rent_match_listings enable row level security;
drop policy if exists rent_match_public_read on public.rent_match_listings;
create policy rent_match_public_read on public.rent_match_listings for select using (status='active' or owner_id=auth.uid() or (auth.jwt()->'app_metadata'->>'role')='admin');
drop policy if exists rent_match_owner_insert on public.rent_match_listings;
create policy rent_match_owner_insert on public.rent_match_listings for insert to authenticated with check (owner_id=auth.uid() and status='active');
drop policy if exists rent_match_owner_update on public.rent_match_listings;
create policy rent_match_owner_update on public.rent_match_listings for update to authenticated using (owner_id=auth.uid() or (auth.jwt()->'app_metadata'->>'role')='admin') with check (owner_id=auth.uid() or (auth.jwt()->'app_metadata'->>'role')='admin');
drop policy if exists rent_match_owner_delete on public.rent_match_listings;
create policy rent_match_owner_delete on public.rent_match_listings for delete to authenticated using (owner_id=auth.uid() or (auth.jwt()->'app_metadata'->>'role')='admin');
create or replace function public.enforce_rent_match_free_post_limit()
returns trigger language plpgsql security definer set search_path=public
as $$
begin
 if (auth.jwt()->'app_metadata'->>'role')='admin' then return new; end if;
 if exists(select 1 from public.rent_match_listings where owner_id=new.owner_id and created_at>now()-interval '10 days') then
  raise exception 'One free Rent Match listing is allowed every 10 days.';
 end if;
 return new;
end;
$$;
drop trigger if exists rent_match_free_post_limit on public.rent_match_listings;
create trigger rent_match_free_post_limit before insert on public.rent_match_listings for each row execute function public.enforce_rent_match_free_post_limit();
update public.service_categories set name_ur='کرایہ پر گھر / دکان',icon='🏠',is_active=true,sort_order=13 where lower(name_en)='rent match';
insert into public.service_categories(name_ur,name_en,icon,is_active,sort_order)
select 'کرایہ پر گھر / دکان','Rent Match','🏠',true,13
where not exists(select 1 from public.service_categories where lower(name_en)='rent match');
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('rent-match-photos','rent-match-photos',true,5242880,array['image/jpeg','image/png','image/webp'])
on conflict(id) do nothing;
drop policy if exists rent_match_photos_public_read on storage.objects;
create policy rent_match_photos_public_read on storage.objects for select using(bucket_id='rent-match-photos');
drop policy if exists rent_match_photos_owner_upload on storage.objects;
create policy rent_match_photos_owner_upload on storage.objects for insert to authenticated with check(bucket_id='rent-match-photos' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists rent_match_photos_owner_delete on storage.objects;
create policy rent_match_photos_owner_delete on storage.objects for delete to authenticated using(bucket_id='rent-match-photos' and (storage.foldername(name))[1]=auth.uid()::text);
