-- SIKOKURI v1.0 database schema
-- This file mirrors the deployed Supabase migrations.
-- Multi-tenant access is enforced by RLS; no browser secret/service_role key is used.

create schema if not exists private;
revoke all on schema private from public, anon, authenticated;
grant usage on schema private to authenticated;

do $$ begin create type public.member_role as enum ('teacher','head','supervisor');
exception when duplicate_object then null; end $$;
do $$ begin create type public.plan_status as enum ('draft','submitted','approved','revision');
exception when duplicate_object then null; end $$;

create table if not exists public.profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null default '',
  created_at timestamptz not null default now()
);
create table if not exists public.madrasahs (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(trim(name)) > 0),
  level text not null check (level in ('RA','MI')),
  nsm text, address text,
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now()
);
create unique index if not exists madrasahs_nsm_unique
  on public.madrasahs(nsm) where nsm is not null and nsm <> '';

create table if not exists public.madrasah_memberships (
  id uuid primary key default gen_random_uuid(),
  madrasah_id uuid not null references public.madrasahs(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role public.member_role not null,
  status text not null default 'active' check (status in ('pending','active','revoked')),
  created_at timestamptz not null default now(),
  unique (madrasah_id,user_id)
);

-- Private immutable record of the role selected during signup.
create table if not exists private.registration_intents (
  user_id uuid primary key references auth.users(id) on delete cascade,
  selected_role public.member_role not null,
  created_at timestamptz not null default now()
);
alter table private.registration_intents enable row level security;
revoke all on table private.registration_intents from public,anon,authenticated;
drop policy if exists registration_intents_deny_direct_access on private.registration_intents;
create policy registration_intents_deny_direct_access
on private.registration_intents for all to anon,authenticated
using(false) with check(false);
-- Preserve existing accounts with one unambiguous active role.
insert into private.registration_intents(user_id,selected_role)
select m.user_id,min(m.role::text)::public.member_role
from public.madrasah_memberships m
where m.status='active'
group by m.user_id
having count(distinct m.role)=1
on conflict(user_id) do nothing;
create table if not exists public.madrasah_invites (
  id uuid primary key default gen_random_uuid(),
  madrasah_id uuid not null references public.madrasahs(id) on delete cascade,
  invite_code text not null unique,
  target_role public.member_role not null check (target_role in ('teacher','supervisor')),
  expires_at timestamptz not null, consumed_at timestamptz,
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now()
);
create table if not exists public.kokurikuler_plans (
  id uuid primary key default gen_random_uuid(),
  madrasah_id uuid not null references public.madrasahs(id) on delete cascade,
  title text not null check (length(trim(title)) > 0),
  academic_year text not null default '',
  status public.plan_status not null default 'draft',
  payload jsonb not null default '{}'::jsonb,
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists kokurikuler_plans_madrasah_updated
  on public.kokurikuler_plans(madrasah_id,updated_at desc);
create table if not exists public.plan_events (
  id uuid primary key default gen_random_uuid(),
  plan_id uuid not null references public.kokurikuler_plans(id) on delete cascade,
  madrasah_id uuid not null references public.madrasahs(id) on delete cascade,
  actor_id uuid not null references auth.users(id),
  event_type text not null check (event_type in ('submitted','approved','revision','supervisor_note')),
  note text not null default '',
  created_at timestamptz not null default now()
);
create index if not exists plan_events_plan_created
  on public.plan_events(plan_id,created_at desc);

-- Helpful indexes for tenant and account lookups.
create index if not exists madrasah_memberships_user_id_idx on public.madrasah_memberships(user_id);
create index if not exists madrasah_invites_madrasah_id_idx on public.madrasah_invites(madrasah_id);
create index if not exists madrasah_invites_created_by_idx on public.madrasah_invites(created_by);
create index if not exists kokurikuler_plans_created_by_idx on public.kokurikuler_plans(created_by);
create index if not exists madrasahs_created_by_idx on public.madrasahs(created_by);
create index if not exists plan_events_actor_id_idx on public.plan_events(actor_id);
create index if not exists plan_events_madrasah_id_idx on public.plan_events(madrasah_id);

create or replace function private.is_madrasah_member(
  p_madrasah_id uuid, p_roles public.member_role[] default null
)
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.madrasah_memberships m
    where m.madrasah_id = p_madrasah_id
      and m.user_id = auth.uid() and m.status = 'active'
      and (p_roles is null or m.role = any(p_roles))
  );
$$;

create or replace function private.handle_new_user()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare v_role text;
begin
  insert into public.profiles(user_id,full_name)
  values(new.id,coalesce(new.raw_user_meta_data->>'full_name',''))
  on conflict(user_id) do nothing;

  -- Metadata is only read once at account creation to record the user's choice.
  -- Authorization checks later use this private table, never editable user_metadata.
  v_role := new.raw_user_meta_data->>'registration_role';
  if v_role in ('head','teacher','supervisor') then
    insert into private.registration_intents(user_id,selected_role)
    values(new.id,v_role::public.member_role)
    on conflict(user_id) do nothing;
  end if;
  return new;
end;
$;
drop trigger if exists on_auth_user_created_sikokuri on auth.users;
create trigger on_auth_user_created_sikokuri
after insert on auth.users for each row execute function private.handle_new_user();

create or replace function public.create_madrasah(
  p_name text,p_level text,p_nsm text default null,p_address text default null
) returns uuid language plpgsql security definer set search_path = ''
as $$
declare
  v_id uuid;
  v_role public.member_role;
begin
  if auth.uid() is null then raise exception 'Silakan masuk terlebih dahulu.'; end if;
  if not exists (select 1 from auth.users u where u.id=auth.uid() and u.email_confirmed_at is not null) then
    raise exception 'Verifikasi email terlebih dahulu sebelum membuat ruang madrasah.';
  end if;
  select ri.selected_role into v_role
  from private.registration_intents ri
  where ri.user_id=auth.uid()
  for update;
  if not found or v_role <> 'head' then
    raise exception 'Akun ini tidak terdaftar melalui jalur Kepala Madrasah.';
  end if;
  if nullif(trim(coalesce(p_name,'')),'') is null then raise exception 'Nama madrasah wajib diisi.'; end if;
  if p_level is null or p_level not in ('RA','MI') then raise exception 'Jenjang harus RA atau MI.'; end if;
  insert into public.madrasahs(name,level,nsm,address,created_by)
  values(trim(p_name),p_level,nullif(trim(coalesce(p_nsm,'')),''),nullif(trim(coalesce(p_address,'')),''),auth.uid())
  returning id into v_id;
  insert into public.madrasah_memberships(madrasah_id,user_id,role,status)
  values(v_id,auth.uid(),'head','active');
  return v_id;
end;
$;

create or replace function public.create_madrasah_invite(
  p_madrasah_id uuid,p_role public.member_role,p_code text,p_expires_at timestamptz
) returns void language plpgsql security definer set search_path = ''
as $$
begin
  if auth.uid() is null then raise exception 'Silakan masuk terlebih dahulu.'; end if;
  if not private.is_madrasah_member(p_madrasah_id,array['head']::public.member_role[]) then
    raise exception 'Hanya kepala madrasah yang dapat membuat kode undangan.';
  end if;
  if p_role is null or p_role not in ('teacher','supervisor') then raise exception 'Peran undangan tidak diizinkan.'; end if;
  if p_code is null or length(trim(p_code)) < 40 then raise exception 'Kode undangan tidak memenuhi ketentuan keamanan.'; end if;
  if p_expires_at is null or p_expires_at <= now() or p_expires_at > now()+interval '90 days' then
    raise exception 'Masa berlaku undangan harus antara sekarang dan 90 hari.';
  end if;
  insert into public.madrasah_invites(madrasah_id,invite_code,target_role,expires_at,created_by)
  values(p_madrasah_id,trim(p_code),p_role,p_expires_at,auth.uid());
end;
$$;

drop function if exists public.join_by_invite(text);

create or replace function public.join_by_invite(
  p_code text,
  p_expected_role public.member_role
)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare
  v_inv public.madrasah_invites%rowtype;
  v_membership_status text;
  v_registration_role public.member_role;
begin
  if auth.uid() is null then raise exception 'Silakan masuk terlebih dahulu.'; end if;
  if not exists (select 1 from auth.users u where u.id=auth.uid() and u.email_confirmed_at is not null) then
    raise exception 'Verifikasi email terlebih dahulu sebelum bergabung.';
  end if;
  if p_code is null or trim(p_code) = '' then raise exception 'Kode undangan wajib diisi.'; end if;
  if p_expected_role is null or p_expected_role not in ('teacher','supervisor') then
    raise exception 'Pilih jalur Guru atau Pengawas untuk menggunakan kode undangan.';
  end if;
  select ri.selected_role into v_registration_role
  from private.registration_intents ri where ri.user_id=auth.uid() for update;
  if not found or v_registration_role <> p_expected_role then
    raise exception 'Peran akun tidak sesuai dengan peran undangan yang dipilih saat registrasi.';
  end if;
  select * into v_inv from public.madrasah_invites
  where invite_code=trim(p_code) and consumed_at is null and expires_at>now() for update;
  if not found then raise exception 'Kode undangan tidak valid, sudah digunakan, atau kedaluwarsa.'; end if;
  if v_inv.target_role <> p_expected_role then
    raise exception 'Jenis kode undangan tidak sesuai dengan peran akun. Periksa kembali kode yang diberikan.';
  end if;
  select m.status into v_membership_status from public.madrasah_memberships m
  where m.madrasah_id=v_inv.madrasah_id and m.user_id=auth.uid() for update;
  if found and v_membership_status='active' then raise exception 'Akun ini sudah menjadi anggota madrasah tersebut.'; end if;
  insert into public.madrasah_memberships(madrasah_id,user_id,role,status)
  values(v_inv.madrasah_id,auth.uid(),v_inv.target_role,'active')
  on conflict(madrasah_id,user_id) do update set role=excluded.role,status='active';
  update public.madrasah_invites set consumed_at=now() where id=v_inv.id;
  return v_inv.madrasah_id;
end;
$;

create or replace function public.list_madrasah_members(p_madrasah_id uuid)
returns table(user_id uuid,full_name text,role public.member_role,created_at timestamptz)
language plpgsql security definer set search_path = ''
as $$
begin
  if auth.uid() is null or not private.is_madrasah_member(p_madrasah_id,array['head']::public.member_role[]) then
    raise exception 'Hanya kepala madrasah yang dapat melihat daftar lengkap anggota.';
  end if;
  return query
    select m.user_id,coalesce(p.full_name,''),m.role,m.created_at
    from public.madrasah_memberships m
    left join public.profiles p on p.user_id=m.user_id
    where m.madrasah_id=p_madrasah_id and m.status='active'
    order by m.created_at asc;
end;
$$;

create or replace function public.submit_kokurikuler_plan(p_plan_id uuid)
returns void language plpgsql security definer set search_path = ''
as $$
declare v_plan public.kokurikuler_plans%rowtype;
begin
  if auth.uid() is null then raise exception 'Silakan masuk terlebih dahulu.'; end if;
  select * into v_plan from public.kokurikuler_plans where id=p_plan_id for update;
  if not found then raise exception 'Dokumen tidak ditemukan.'; end if;
  if v_plan.created_by is distinct from auth.uid() then raise exception 'Hanya guru penyusun yang dapat mengajukan dokumen ini.'; end if;
  if not private.is_madrasah_member(v_plan.madrasah_id,array['teacher']::public.member_role[]) then
    raise exception 'Akun harus memiliki peran guru aktif pada madrasah ini.';
  end if;
  if v_plan.status not in ('draft','revision') then raise exception 'Status dokumen tidak memungkinkan pengajuan.'; end if;
  update public.kokurikuler_plans set status='submitted',updated_at=now() where id=p_plan_id;
  insert into public.plan_events(plan_id,madrasah_id,actor_id,event_type,note)
  values(p_plan_id,v_plan.madrasah_id,auth.uid(),'submitted','Dokumen diajukan oleh guru.');
end;
$$;

create or replace function public.review_kokurikuler_plan(p_plan_id uuid,p_decision text,p_note text default '')
returns void language plpgsql security definer set search_path = ''
as $$
declare v_plan public.kokurikuler_plans%rowtype;
begin
  if auth.uid() is null then raise exception 'Silakan masuk terlebih dahulu.'; end if;
  if p_decision is null or p_decision not in ('approved','revision') then raise exception 'Keputusan tidak valid.'; end if;
  select * into v_plan from public.kokurikuler_plans where id=p_plan_id for update;
  if not found then raise exception 'Dokumen tidak ditemukan.'; end if;
  if not private.is_madrasah_member(v_plan.madrasah_id,array['head']::public.member_role[]) then
    raise exception 'Hanya kepala madrasah yang dapat memeriksa dan memutuskan dokumen.';
  end if;
  if v_plan.status <> 'submitted' then raise exception 'Dokumen belum diajukan atau sudah diproses.'; end if;
  update public.kokurikuler_plans set status=p_decision::public.plan_status,updated_at=now() where id=p_plan_id;
  insert into public.plan_events(plan_id,madrasah_id,actor_id,event_type,note)
  values(p_plan_id,v_plan.madrasah_id,auth.uid(),p_decision,coalesce(p_note,''));
end;
$$;

create or replace function public.add_supervisor_note(p_plan_id uuid,p_note text)
returns void language plpgsql security definer set search_path = ''
as $$
declare v_plan public.kokurikuler_plans%rowtype;
begin
  if auth.uid() is null then raise exception 'Silakan masuk terlebih dahulu.'; end if;
  if nullif(trim(coalesce(p_note,'')),'') is null then raise exception 'Catatan pembinaan wajib diisi.'; end if;
  select * into v_plan from public.kokurikuler_plans where id=p_plan_id;
  if not found then raise exception 'Dokumen tidak ditemukan.'; end if;
  if v_plan.status not in ('submitted','approved','revision') then
    raise exception 'Pengawas hanya dapat memberi catatan pada dokumen yang sudah diajukan.';
  end if;
  if not private.is_madrasah_member(v_plan.madrasah_id,array['supervisor']::public.member_role[]) then
    raise exception 'Hanya pengawas yang terdaftar pada madrasah ini yang dapat memberi catatan pembinaan.';
  end if;
  insert into public.plan_events(plan_id,madrasah_id,actor_id,event_type,note)
  values(p_plan_id,v_plan.madrasah_id,auth.uid(),'supervisor_note',trim(p_note));
end;
$$;

alter table public.profiles enable row level security;
alter table public.madrasahs enable row level security;
alter table public.madrasah_memberships enable row level security;
alter table public.madrasah_invites enable row level security;
alter table public.kokurikuler_plans enable row level security;
alter table public.plan_events enable row level security;

drop policy if exists profile_self_read on public.profiles;
create policy profile_self_read on public.profiles for select to authenticated using(user_id=(select auth.uid()));
drop policy if exists profile_self_update on public.profiles;
create policy profile_self_update on public.profiles for update to authenticated
using(user_id=(select auth.uid())) with check(user_id=(select auth.uid()));
drop policy if exists madrasah_member_read on public.madrasahs;
create policy madrasah_member_read on public.madrasahs for select to authenticated
using(private.is_madrasah_member(id));
drop policy if exists membership_self_or_head_read on public.madrasah_memberships;
create policy membership_self_or_head_read on public.madrasah_memberships for select to authenticated
using(user_id=(select auth.uid()) or private.is_madrasah_member(madrasah_id,array['head']::public.member_role[]));
drop policy if exists plan_member_read on public.kokurikuler_plans;
create policy plan_member_read on public.kokurikuler_plans for select to authenticated
using(private.is_madrasah_member(madrasah_id));
drop policy if exists teacher_create_own_draft on public.kokurikuler_plans;
create policy teacher_create_own_draft on public.kokurikuler_plans for insert to authenticated
with check(created_by=(select auth.uid()) and status='draft' and private.is_madrasah_member(madrasah_id,array['teacher']::public.member_role[]));
drop policy if exists teacher_edit_own_draft on public.kokurikuler_plans;
create policy teacher_edit_own_draft on public.kokurikuler_plans for update to authenticated
using(created_by=(select auth.uid()) and status in ('draft','revision') and private.is_madrasah_member(madrasah_id,array['teacher']::public.member_role[]))
with check(created_by=(select auth.uid()) and status in ('draft','revision') and private.is_madrasah_member(madrasah_id,array['teacher']::public.member_role[]));
drop policy if exists plan_events_member_read on public.plan_events;
create policy plan_events_member_read on public.plan_events for select to authenticated
using(private.is_madrasah_member(madrasah_id));
drop policy if exists madrasah_invites_no_direct_access on public.madrasah_invites;
create policy madrasah_invites_no_direct_access on public.madrasah_invites
for all to authenticated using(false) with check(false);

revoke all on public.profiles,public.madrasahs,public.madrasah_memberships,
  public.madrasah_invites,public.kokurikuler_plans,public.plan_events from anon,authenticated;
grant usage on schema public to authenticated;
grant select on public.profiles to authenticated;
grant update(full_name) on public.profiles to authenticated;
grant select on public.madrasahs,public.madrasah_memberships,public.kokurikuler_plans,public.plan_events to authenticated;
grant insert(madrasah_id,title,academic_year,payload,created_by) on public.kokurikuler_plans to authenticated;
grant update(title,academic_year,payload,updated_at) on public.kokurikuler_plans to authenticated;

revoke all on function private.is_madrasah_member(uuid,public.member_role[]) from public,anon;
grant execute on function private.is_madrasah_member(uuid,public.member_role[]) to authenticated;
revoke all on function private.handle_new_user() from public,anon,authenticated;

revoke all on function public.create_madrasah(text,text,text,text) from public,anon;
revoke all on function public.create_madrasah_invite(uuid,public.member_role,text,timestamptz) from public,anon;
revoke all on function public.join_by_invite(text,public.member_role) from public,anon;
revoke all on function public.list_madrasah_members(uuid) from public,anon;
revoke all on function public.submit_kokurikuler_plan(uuid) from public,anon;
revoke all on function public.review_kokurikuler_plan(uuid,text,text) from public,anon;
revoke all on function public.add_supervisor_note(uuid,text) from public,anon;

grant execute on function public.create_madrasah(text,text,text,text) to authenticated;
grant execute on function public.create_madrasah_invite(uuid,public.member_role,text,timestamptz) to authenticated;
grant execute on function public.join_by_invite(text,public.member_role) to authenticated;
grant execute on function public.list_madrasah_members(uuid) to authenticated;
grant execute on function public.submit_kokurikuler_plan(uuid) to authenticated;
grant execute on function public.review_kokurikuler_plan(uuid,text,text) to authenticated;
grant execute on function public.add_supervisor_note(uuid,text) to authenticated;


-- Final public RPC wrappers and private action implementations mirror deployed migrations.

CREATE OR REPLACE FUNCTION private.add_supervisor_note_impl(p_plan_id uuid, p_note text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_plan public.kokurikuler_plans%rowtype;
begin
  if auth.uid() is null then raise exception 'Silakan masuk terlebih dahulu.'; end if;
  if nullif(trim(coalesce(p_note,'')),'') is null then
    raise exception 'Catatan pembinaan wajib diisi.';
  end if;

  select * into v_plan from public.kokurikuler_plans where id = p_plan_id;
  if not found then raise exception 'Dokumen tidak ditemukan.'; end if;
  if v_plan.status not in ('submitted','approved','revision') then
    raise exception 'Pengawas hanya dapat memberi catatan pada dokumen yang sudah diajukan.';
  end if;
  if not private.is_madrasah_member(v_plan.madrasah_id,array['supervisor']::public.member_role[]) then
    raise exception 'Hanya pengawas yang terdaftar pada madrasah ini yang dapat memberi catatan pembinaan.';
  end if;

  insert into public.plan_events(plan_id,madrasah_id,actor_id,event_type,note)
  values(p_plan_id,v_plan.madrasah_id,auth.uid(),'supervisor_note',trim(p_note));
end;
$function$
;

CREATE OR REPLACE FUNCTION private.create_madrasah_impl(p_name text, p_level text, p_nsm text DEFAULT NULL::text, p_address text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_id uuid;
  v_role public.member_role;
begin
  if auth.uid() is null then
    raise exception 'Silakan masuk terlebih dahulu.';
  end if;

  if not exists (
    select 1 from auth.users u
    where u.id = auth.uid() and u.email_confirmed_at is not null
  ) then
    raise exception 'Verifikasi email terlebih dahulu sebelum membuat ruang madrasah.';
  end if;

  select ri.selected_role into v_role
  from private.registration_intents ri
  where ri.user_id = auth.uid()
  for update;

  if not found or v_role <> 'head' then
    raise exception 'Akun ini tidak terdaftar melalui jalur Kepala Madrasah.';
  end if;

  if nullif(trim(coalesce(p_name,'')),'') is null then
    raise exception 'Nama madrasah wajib diisi.';
  end if;
  if p_level is null or p_level not in ('RA','MI') then
    raise exception 'Jenjang harus RA atau MI.';
  end if;

  insert into public.madrasahs(name,level,nsm,address,created_by)
  values(
    trim(p_name),
    p_level,
    nullif(trim(coalesce(p_nsm,'')),''),
    nullif(trim(coalesce(p_address,'')),''),
    auth.uid()
  )
  returning id into v_id;

  insert into public.madrasah_memberships(madrasah_id,user_id,role,status)
  values(v_id,auth.uid(),'head','active');

  return v_id;
end;
$function$
;

CREATE OR REPLACE FUNCTION private.create_madrasah_invite_impl(p_madrasah_id uuid, p_role member_role, p_code text, p_expires_at timestamp with time zone)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if auth.uid() is null then raise exception 'Silakan masuk terlebih dahulu.'; end if;
  if not private.is_madrasah_member(p_madrasah_id,array['head']::public.member_role[]) then
    raise exception 'Hanya kepala madrasah yang dapat membuat kode undangan.';
  end if;
  if p_role is null or p_role not in ('teacher','supervisor') then
    raise exception 'Peran undangan tidak diizinkan.';
  end if;
  if p_code is null or length(trim(p_code)) < 40 then
    raise exception 'Kode undangan tidak memenuhi ketentuan keamanan.';
  end if;
  if p_expires_at is null or p_expires_at <= now()
     or p_expires_at > now() + interval '90 days' then
    raise exception 'Masa berlaku undangan harus antara sekarang dan 90 hari.';
  end if;

  insert into public.madrasah_invites(madrasah_id,invite_code,target_role,expires_at,created_by)
  values(p_madrasah_id,trim(p_code),p_role,p_expires_at,auth.uid());
end;
$function$
;

CREATE OR REPLACE FUNCTION private.join_by_invite_impl(p_code text, p_expected_role member_role)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_inv public.madrasah_invites%rowtype;
  v_membership_status text;
  v_registration_role public.member_role;
begin
  if auth.uid() is null then
    raise exception 'Silakan masuk terlebih dahulu.';
  end if;

  if not exists (
    select 1 from auth.users u
    where u.id = auth.uid() and u.email_confirmed_at is not null
  ) then
    raise exception 'Verifikasi email terlebih dahulu sebelum bergabung.';
  end if;

  if p_code is null or trim(p_code) = '' then
    raise exception 'Kode undangan wajib diisi.';
  end if;

  if p_expected_role is null or p_expected_role not in ('teacher','supervisor') then
    raise exception 'Pilih jalur Guru atau Pengawas untuk menggunakan kode undangan.';
  end if;

  select ri.selected_role into v_registration_role
  from private.registration_intents ri
  where ri.user_id = auth.uid()
  for update;

  if not found or v_registration_role <> p_expected_role then
    raise exception 'Peran akun tidak sesuai dengan peran undangan yang dipilih saat registrasi.';
  end if;

  select * into v_inv
  from public.madrasah_invites
  where invite_code = trim(p_code)
    and consumed_at is null
    and expires_at > now()
  for update;

  if not found then
    raise exception 'Kode undangan tidak valid, sudah digunakan, atau kedaluwarsa.';
  end if;

  if v_inv.target_role <> p_expected_role then
    raise exception 'Jenis kode undangan tidak sesuai dengan peran akun. Periksa kembali kode yang diberikan.';
  end if;

  select m.status into v_membership_status
  from public.madrasah_memberships m
  where m.madrasah_id = v_inv.madrasah_id
    and m.user_id = auth.uid()
  for update;

  if found and v_membership_status = 'active' then
    raise exception 'Akun ini sudah menjadi anggota madrasah tersebut.';
  end if;

  insert into public.madrasah_memberships(madrasah_id,user_id,role,status)
  values(v_inv.madrasah_id,auth.uid(),v_inv.target_role,'active')
  on conflict(madrasah_id,user_id)
  do update set role = excluded.role, status = 'active';

  update public.madrasah_invites
  set consumed_at = now()
  where id = v_inv.id;

  return v_inv.madrasah_id;
end;
$function$
;

CREATE OR REPLACE FUNCTION private.list_madrasah_members_impl(p_madrasah_id uuid)
 RETURNS TABLE(user_id uuid, full_name text, role member_role, created_at timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if auth.uid() is null
     or not private.is_madrasah_member(p_madrasah_id,array['head']::public.member_role[]) then
    raise exception 'Hanya kepala madrasah yang dapat melihat daftar lengkap anggota.';
  end if;

  return query
    select m.user_id, coalesce(p.full_name,''), m.role, m.created_at
    from public.madrasah_memberships m
    left join public.profiles p on p.user_id = m.user_id
    where m.madrasah_id = p_madrasah_id and m.status = 'active'
    order by m.created_at asc;
end;
$function$
;

CREATE OR REPLACE FUNCTION private.review_kokurikuler_plan_impl(p_plan_id uuid, p_decision text, p_note text DEFAULT ''::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_plan public.kokurikuler_plans%rowtype;
begin
  if auth.uid() is null then raise exception 'Silakan masuk terlebih dahulu.'; end if;
  if p_decision is null or p_decision not in ('approved','revision') then
    raise exception 'Keputusan tidak valid.';
  end if;

  select * into v_plan from public.kokurikuler_plans where id = p_plan_id for update;
  if not found then raise exception 'Dokumen tidak ditemukan.'; end if;
  if not private.is_madrasah_member(v_plan.madrasah_id,array['head']::public.member_role[]) then
    raise exception 'Hanya kepala madrasah yang dapat memeriksa dan memutuskan dokumen.';
  end if;
  if v_plan.status <> 'submitted' then
    raise exception 'Dokumen belum diajukan atau sudah diproses.';
  end if;

  update public.kokurikuler_plans
  set status = p_decision::public.plan_status, updated_at = now()
  where id = p_plan_id;

  insert into public.plan_events(plan_id,madrasah_id,actor_id,event_type,note)
  values(p_plan_id,v_plan.madrasah_id,auth.uid(),p_decision,coalesce(p_note,''));
end;
$function$
;

CREATE OR REPLACE FUNCTION private.submit_kokurikuler_plan_impl(p_plan_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_plan public.kokurikuler_plans%rowtype;
begin
  if auth.uid() is null then raise exception 'Silakan masuk terlebih dahulu.'; end if;
  select * into v_plan from public.kokurikuler_plans where id = p_plan_id for update;
  if not found then raise exception 'Dokumen tidak ditemukan.'; end if;
  if v_plan.created_by is distinct from auth.uid() then
    raise exception 'Hanya guru penyusun yang dapat mengajukan dokumen ini.';
  end if;
  if not private.is_madrasah_member(v_plan.madrasah_id,array['teacher']::public.member_role[]) then
    raise exception 'Akun harus memiliki peran guru aktif pada madrasah ini.';
  end if;
  if v_plan.status not in ('draft','revision') then
    raise exception 'Status dokumen tidak memungkinkan pengajuan.';
  end if;

  update public.kokurikuler_plans set status = 'submitted', updated_at = now() where id = p_plan_id;
  insert into public.plan_events(plan_id,madrasah_id,actor_id,event_type,note)
  values(p_plan_id,v_plan.madrasah_id,auth.uid(),'submitted','Dokumen diajukan oleh guru.');
end;
$function$
;

CREATE OR REPLACE FUNCTION public.add_supervisor_note(p_plan_id uuid, p_note text)
 RETURNS void
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.add_supervisor_note_impl($1,$2); $function$
;

CREATE OR REPLACE FUNCTION public.create_madrasah(p_name text, p_level text, p_nsm text DEFAULT NULL::text, p_address text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.create_madrasah_impl($1,$2,$3,$4); $function$
;

CREATE OR REPLACE FUNCTION public.create_madrasah_invite(p_madrasah_id uuid, p_role member_role, p_code text, p_expires_at timestamp with time zone)
 RETURNS void
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.create_madrasah_invite_impl($1,$2,$3,$4); $function$
;

CREATE OR REPLACE FUNCTION public.join_by_invite(p_code text, p_expected_role member_role)
 RETURNS uuid
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.join_by_invite_impl($1,$2); $function$
;

CREATE OR REPLACE FUNCTION public.list_madrasah_members(p_madrasah_id uuid)
 RETURNS TABLE(user_id uuid, full_name text, role member_role, created_at timestamp with time zone)
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select * from private.list_madrasah_members_impl($1); $function$
;

CREATE OR REPLACE FUNCTION public.review_kokurikuler_plan(p_plan_id uuid, p_decision text, p_note text DEFAULT ''::text)
 RETURNS void
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.review_kokurikuler_plan_impl($1,$2,$3); $function$
;

CREATE OR REPLACE FUNCTION public.submit_kokurikuler_plan(p_plan_id uuid)
 RETURNS void
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.submit_kokurikuler_plan_impl($1); $function$
;


-- Privileged implementations are internal; only authenticated sessions can invoke them.
revoke all on function private.create_madrasah_impl(text,text,text,text) from public,anon;
revoke all on function private.create_madrasah_invite_impl(uuid,public.member_role,text,timestamptz) from public,anon;
revoke all on function private.join_by_invite_impl(text,public.member_role) from public,anon;
revoke all on function private.list_madrasah_members_impl(uuid) from public,anon;
revoke all on function private.submit_kokurikuler_plan_impl(uuid) from public,anon;
revoke all on function private.review_kokurikuler_plan_impl(uuid,text,text) from public,anon;
revoke all on function private.add_supervisor_note_impl(uuid,text) from public,anon;
grant execute on function private.create_madrasah_impl(text,text,text,text) to authenticated;
grant execute on function private.create_madrasah_invite_impl(uuid,public.member_role,text,timestamptz) to authenticated;
grant execute on function private.join_by_invite_impl(text,public.member_role) to authenticated;
grant execute on function private.list_madrasah_members_impl(uuid) to authenticated;
grant execute on function private.submit_kokurikuler_plan_impl(uuid) to authenticated;
grant execute on function private.review_kokurikuler_plan_impl(uuid,text,text) to authenticated;
grant execute on function private.add_supervisor_note_impl(uuid,text) to authenticated;
revoke all on function public.create_madrasah(text,text,text,text) from public,anon;
revoke all on function public.create_madrasah_invite(uuid,public.member_role,text,timestamptz) from public,anon;
revoke all on function public.join_by_invite(text,public.member_role) from public,anon;
revoke all on function public.list_madrasah_members(uuid) from public,anon;
revoke all on function public.submit_kokurikuler_plan(uuid) from public,anon;
revoke all on function public.review_kokurikuler_plan(uuid,text,text) from public,anon;
revoke all on function public.add_supervisor_note(uuid,text) from public,anon;
grant execute on function public.create_madrasah(text,text,text,text) to authenticated;
grant execute on function public.create_madrasah_invite(uuid,public.member_role,text,timestamptz) to authenticated;
grant execute on function public.join_by_invite(text,public.member_role) to authenticated;
grant execute on function public.list_madrasah_members(uuid) to authenticated;
grant execute on function public.submit_kokurikuler_plan(uuid) to authenticated;
grant execute on function public.review_kokurikuler_plan(uuid,text,text) to authenticated;
grant execute on function public.add_supervisor_note(uuid,text) to authenticated;
notify pgrst, 'reload schema';


-- GLOBAL SUPERVISOR ACCESS AND IMMUTABLE ROLE WORKFLOW

-- Central supervisory access. This schema mirrors the deployed global-supervisor migration.
create table if not exists private.platform_admins (
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);
create table if not exists private.global_supervisor_approvals (
  user_id uuid primary key references auth.users(id) on delete cascade,
  approved_by uuid not null references auth.users(id),
  approved_at timestamptz not null default now()
);
alter table private.platform_admins enable row level security;
alter table private.global_supervisor_approvals enable row level security;
revoke all on table private.platform_admins,private.global_supervisor_approvals from public,anon,authenticated;
drop policy if exists platform_admins_deny_direct_access on private.platform_admins;
create policy platform_admins_deny_direct_access on private.platform_admins for all to anon,authenticated using(false) with check(false);
drop policy if exists global_supervisor_approvals_deny_direct_access on private.global_supervisor_approvals;
create policy global_supervisor_approvals_deny_direct_access on private.global_supervisor_approvals for all to anon,authenticated using(false) with check(false);

-- Bootstrap project owner is a platform administrator (separate from the madrasah role).
insert into private.platform_admins(user_id)
select u.id from auth.users u
where u.id='bceec827-39e5-4834-bc33-e9fba980404c' and u.email_confirmed_at is not null
on conflict(user_id) do nothing;

-- Existing verified supervisor test account was approved as the first central supervisor.
insert into private.global_supervisor_approvals(user_id,approved_by)
select
  'e140a1c1-d141-4ff2-ab69-93cb159950fd'::uuid,
  'bceec827-39e5-4834-bc33-e9fba980404c'::uuid
where exists (
  select 1 from auth.users u
  join private.registration_intents ri on ri.user_id=u.id
  where u.id='e140a1c1-d141-4ff2-ab69-93cb159950fd'
    and u.email_confirmed_at is not null
    and ri.selected_role='supervisor'
)
on conflict(user_id) do nothing;

create or replace function private.is_platform_admin()
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists(select 1 from private.platform_admins a where a.user_id=(select auth.uid()));
$$;

create or replace function private.is_global_supervisor()
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists(
    select 1 from private.registration_intents ri
    join private.global_supervisor_approvals ga on ga.user_id=ri.user_id
    join auth.users u on u.id=ri.user_id
    where ri.user_id=(select auth.uid())
      and ri.selected_role='supervisor'
      and u.email_confirmed_at is not null
  );
$$;

create or replace function private.get_my_access_profile_impl()
returns table(registration_role text,access_status text,is_platform_admin boolean)
language plpgsql stable security definer set search_path = ''
as $$
declare v_role public.member_role; v_verified boolean;
begin
  if auth.uid() is null then return; end if;
  select ri.selected_role,u.email_confirmed_at is not null
  into v_role,v_verified
  from private.registration_intents ri join auth.users u on u.id=ri.user_id
  where ri.user_id=auth.uid();
  if not found then return; end if;
  registration_role:=v_role::text;
  is_platform_admin:=private.is_platform_admin();
  if not v_verified then access_status:='email_unverified';
  elsif v_role='supervisor' and private.is_global_supervisor() then access_status:='active_global';
  elsif v_role='supervisor' then access_status:='pending_approval';
  else access_status:='active';
  end if;
  return next;
end;
$$;

create or replace function public.get_my_access_profile()
returns table(registration_role text,access_status text,is_platform_admin boolean)
language sql stable security invoker set search_path = ''
as $$ select * from private.get_my_access_profile_impl(); $$;

create or replace function private.list_pending_global_supervisors_impl()
returns table(user_id uuid,full_name text,email text,registered_at timestamptz)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if auth.uid() is null or not private.is_platform_admin() then
    raise exception 'Hanya pengelola sistem SIKOKURI yang dapat melihat antrean pengesahan Pengawas.';
  end if;
  return query
    select ri.user_id,coalesce(p.full_name,''),u.email::text,u.created_at
    from private.registration_intents ri
    join auth.users u on u.id=ri.user_id
    left join public.profiles p on p.user_id=ri.user_id
    left join private.global_supervisor_approvals ga on ga.user_id=ri.user_id
    where ri.selected_role='supervisor' and u.email_confirmed_at is not null and ga.user_id is null
    order by u.created_at asc;
end;
$$;

create or replace function public.list_pending_global_supervisors()
returns table(user_id uuid,full_name text,email text,registered_at timestamptz)
language sql stable security invoker set search_path = ''
as $$ select * from private.list_pending_global_supervisors_impl(); $$;

create or replace function private.approve_global_supervisor_impl(p_user_id uuid)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  if auth.uid() is null or not private.is_platform_admin() then
    raise exception 'Hanya pengelola sistem SIKOKURI yang dapat mengesahkan Pengawas.';
  end if;
  if not exists(
    select 1 from private.registration_intents ri join auth.users u on u.id=ri.user_id
    where ri.user_id=p_user_id and ri.selected_role='supervisor' and u.email_confirmed_at is not null
  ) then raise exception 'Akun tidak ditemukan sebagai pendaftar Pengawas dengan email terverifikasi.'; end if;
  insert into private.global_supervisor_approvals(user_id,approved_by)
  values(p_user_id,auth.uid()) on conflict(user_id) do nothing;
end;
$$;

create or replace function public.approve_global_supervisor(p_user_id uuid)
returns void language sql security invoker set search_path = ''
as $$ select private.approve_global_supervisor_impl($1); $$;

drop policy if exists madrasah_member_read on public.madrasahs;
create policy madrasah_member_read on public.madrasahs for select to authenticated
using(private.is_madrasah_member(id) or (select private.is_global_supervisor()));
drop policy if exists membership_self_or_head_read on public.madrasah_memberships;
create policy membership_self_or_head_read on public.madrasah_memberships for select to authenticated
using(user_id=(select auth.uid())
  or private.is_madrasah_member(madrasah_id,array['head']::public.member_role[])
  or (select private.is_global_supervisor()));
drop policy if exists plan_member_read on public.kokurikuler_plans;
create policy plan_member_read on public.kokurikuler_plans for select to authenticated
using(private.is_madrasah_member(madrasah_id) or (select private.is_global_supervisor()));
drop policy if exists plan_events_member_read on public.plan_events;
create policy plan_events_member_read on public.plan_events for select to authenticated
using(private.is_madrasah_member(madrasah_id) or (select private.is_global_supervisor()));

create or replace function private.list_madrasah_members_impl(p_madrasah_id uuid)
returns table(user_id uuid,full_name text,role public.member_role,created_at timestamptz)
language plpgsql security definer set search_path = ''
as $$
begin
  if auth.uid() is null or not (
    private.is_madrasah_member(p_madrasah_id,array['head']::public.member_role[])
    or private.is_global_supervisor()
  ) then raise exception 'Akses daftar anggota tidak diizinkan.'; end if;
  return query
    select m.user_id,coalesce(p.full_name,''),m.role,m.created_at
    from public.madrasah_memberships m
    left join public.profiles p on p.user_id=m.user_id
    where m.madrasah_id=p_madrasah_id and m.status='active'
    order by m.created_at asc;
end;
$$;

create or replace function private.add_supervisor_note_impl(p_plan_id uuid,p_note text)
returns void language plpgsql security definer set search_path = ''
as $$
declare v_plan public.kokurikuler_plans%rowtype;
begin
  if auth.uid() is null then raise exception 'Silakan masuk terlebih dahulu.'; end if;
  if nullif(trim(coalesce(p_note,'')),'') is null then raise exception 'Catatan pembinaan wajib diisi.'; end if;
  select * into v_plan from public.kokurikuler_plans where id=p_plan_id;
  if not found then raise exception 'Dokumen tidak ditemukan.'; end if;
  if v_plan.status not in ('submitted','approved','revision') then
    raise exception 'Pengawas hanya dapat memberi catatan pada dokumen yang sudah diajukan.';
  end if;
  if not (private.is_global_supervisor()
    or private.is_madrasah_member(v_plan.madrasah_id,array['supervisor']::public.member_role[])) then
    raise exception 'Hanya Pengawas yang telah disahkan atau terdaftar pada madrasah ini yang dapat memberi catatan.';
  end if;
  insert into public.plan_events(plan_id,madrasah_id,actor_id,event_type,note)
  values(p_plan_id,v_plan.madrasah_id,auth.uid(),'supervisor_note',trim(p_note));
end;
$$;

create or replace function private.create_madrasah_invite_impl(
 p_madrasah_id uuid,p_role public.member_role,p_code text,p_expires_at timestamptz
) returns void language plpgsql security definer set search_path = ''
as $$
begin
  if auth.uid() is null then raise exception 'Silakan masuk terlebih dahulu.'; end if;
  if not private.is_madrasah_member(p_madrasah_id,array['head']::public.member_role[]) then
    raise exception 'Hanya kepala madrasah yang dapat membuat undangan Guru.';
  end if;
  if p_role is distinct from 'teacher'::public.member_role then
    raise exception 'Undangan dari madrasah hanya berlaku untuk Guru. Pengawas pusat disahkan oleh pengelola SIKOKURI.';
  end if;
  if p_code is null or length(trim(p_code))<40 then raise exception 'Kode undangan tidak memenuhi ketentuan keamanan.'; end if;
  if p_expires_at is null or p_expires_at<=now() or p_expires_at>now()+interval '90 days' then
    raise exception 'Masa berlaku undangan harus antara sekarang dan 90 hari.';
  end if;
  insert into public.madrasah_invites(madrasah_id,invite_code,target_role,expires_at,created_by)
  values(p_madrasah_id,trim(p_code),p_role,p_expires_at,auth.uid());
end;
$$;

create or replace function private.join_by_invite_impl(p_code text,p_expected_role public.member_role)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare v_inv public.madrasah_invites%rowtype; v_membership_status text; v_registration_role public.member_role;
begin
  if auth.uid() is null then raise exception 'Silakan masuk terlebih dahulu.'; end if;
  if not exists(select 1 from auth.users u where u.id=auth.uid() and u.email_confirmed_at is not null) then
    raise exception 'Verifikasi email terlebih dahulu sebelum bergabung.';
  end if;
  if p_code is null or trim(p_code)='' then raise exception 'Kode undangan wajib diisi.'; end if;
  if p_expected_role is distinct from 'teacher'::public.member_role then
    raise exception 'Undangan madrasah hanya berlaku untuk Guru. Pengawas tidak menggunakan kode undangan sekolah.';
  end if;
  select ri.selected_role into v_registration_role from private.registration_intents ri
  where ri.user_id=auth.uid() for update;
  if not found or v_registration_role<>'teacher' then raise exception 'Akun ini tidak terdaftar melalui jalur Guru.'; end if;
  select * into v_inv from public.madrasah_invites
  where invite_code=trim(p_code) and consumed_at is null and expires_at>now() for update;
  if not found then raise exception 'Kode undangan tidak valid, sudah digunakan, atau kedaluwarsa.'; end if;
  if v_inv.target_role<>'teacher' then raise exception 'Kode undangan ini bukan undangan Guru.'; end if;
  select m.status into v_membership_status from public.madrasah_memberships m
  where m.madrasah_id=v_inv.madrasah_id and m.user_id=auth.uid() for update;
  if found and v_membership_status='active' then raise exception 'Akun ini sudah menjadi anggota madrasah tersebut.'; end if;
  insert into public.madrasah_memberships(madrasah_id,user_id,role,status)
  values(v_inv.madrasah_id,auth.uid(),'teacher','active')
  on conflict(madrasah_id,user_id) do update set role='teacher',status='active';
  update public.madrasah_invites set consumed_at=now() where id=v_inv.id;
  return v_inv.madrasah_id;
end;
$$;

revoke all on function private.is_platform_admin() from public,anon;
revoke all on function private.is_global_supervisor() from public,anon;
revoke all on function private.get_my_access_profile_impl() from public,anon;
revoke all on function private.list_pending_global_supervisors_impl() from public,anon;
revoke all on function private.approve_global_supervisor_impl(uuid) from public,anon;
grant execute on function private.is_platform_admin() to authenticated;
grant execute on function private.is_global_supervisor() to authenticated;
grant execute on function private.get_my_access_profile_impl() to authenticated;
grant execute on function private.list_pending_global_supervisors_impl() to authenticated;
grant execute on function private.approve_global_supervisor_impl(uuid) to authenticated;

revoke all on function public.get_my_access_profile() from public,anon;
revoke all on function public.list_pending_global_supervisors() from public,anon;
revoke all on function public.approve_global_supervisor(uuid) from public,anon;
grant execute on function public.get_my_access_profile() to authenticated;
grant execute on function public.list_pending_global_supervisors() to authenticated;
grant execute on function public.approve_global_supervisor(uuid) to authenticated;
notify pgrst,'reload schema';
