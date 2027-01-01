-- SIKOKURI v1.0 database foundation
-- Run this script once in Supabase Dashboard > SQL Editor.
-- Every tenant-owned row is scoped by madrasah_id and protected by RLS.

create extension if not exists pgcrypto;

do $$ begin
  create type public.member_role as enum ('teacher','head','supervisor');
exception when duplicate_object then null; end $$;

do $$ begin
  create type public.plan_status as enum ('draft','submitted','approved','revision');
exception when duplicate_object then null; end $$;

create table if not exists public.profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null default '',
  created_at timestamptz not null default now()
);

create table if not exists public.madrasahs (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  level text not null check (level in ('RA','MI')),
  nsm text,
  address text,
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now()
);
create unique index if not exists madrasahs_nsm_unique on public.madrasahs(nsm) where nsm is not null and nsm <> '';

create table if not exists public.madrasah_memberships (
  id uuid primary key default gen_random_uuid(),
  madrasah_id uuid not null references public.madrasahs(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role public.member_role not null,
  status text not null default 'active' check (status in ('pending','active','revoked')),
  created_at timestamptz not null default now(),
  unique (madrasah_id,user_id)
);

create table if not exists public.madrasah_invites (
  id uuid primary key default gen_random_uuid(),
  madrasah_id uuid not null references public.madrasahs(id) on delete cascade,
  invite_code text not null unique,
  target_role public.member_role not null check (target_role in ('teacher','supervisor')),
  expires_at timestamptz not null,
  consumed_at timestamptz,
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now()
);

create table if not exists public.kokurikuler_plans (
  id uuid primary key default gen_random_uuid(),
  madrasah_id uuid not null references public.madrasahs(id) on delete cascade,
  title text not null,
  academic_year text not null default '',
  status public.plan_status not null default 'draft',
  payload jsonb not null default '{}'::jsonb,
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists kokurikuler_plans_madrasah_updated on public.kokurikuler_plans(madrasah_id,updated_at desc);

create table if not exists public.plan_events (
  id uuid primary key default gen_random_uuid(),
  plan_id uuid not null references public.kokurikuler_plans(id) on delete cascade,
  madrasah_id uuid not null references public.madrasahs(id) on delete cascade,
  actor_id uuid not null references auth.users(id),
  event_type text not null check (event_type in ('submitted','approved','revision','supervisor_note')),
  note text not null default '',
  created_at timestamptz not null default now()
);
create index if not exists plan_events_plan_created on public.plan_events(plan_id,created_at desc);

create or replace function public.is_madrasah_member(p_madrasah_id uuid, p_roles public.member_role[] default null)
returns boolean
language sql stable security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1 from public.madrasah_memberships m
    where m.madrasah_id = p_madrasah_id
      and m.user_id = auth.uid()
      and m.status = 'active'
      and (p_roles is null or m.role = any(p_roles))
  );
$$;

create or replace function public.handle_new_user()
returns trigger
language plpgsql security definer
set search_path = public, pg_temp
as $$
begin
  insert into public.profiles(user_id,full_name)
  values (new.id, coalesce(new.raw_user_meta_data->>'full_name',''))
  on conflict (user_id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created_sikokuri on auth.users;
create trigger on_auth_user_created_sikokuri
after insert on auth.users
for each row execute procedure public.handle_new_user();

create or replace function public.create_madrasah(p_name text,p_level text,p_nsm text default null,p_address text default null)
returns uuid
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare v_id uuid;
begin
  if auth.uid() is null then raise exception 'Silakan masuk terlebih dahulu.'; end if;
  if nullif(trim(p_name),'') is null then raise exception 'Nama madrasah wajib diisi.'; end if;
  if p_level not in ('RA','MI') then raise exception 'Jenjang harus RA atau MI.'; end if;
  insert into public.madrasahs(name,level,nsm,address,created_by)
  values(trim(p_name),p_level,nullif(trim(coalesce(p_nsm,'')),''),nullif(trim(coalesce(p_address,'')),''),auth.uid())
  returning id into v_id;
  insert into public.madrasah_memberships(madrasah_id,user_id,role,status)
  values(v_id,auth.uid(),'head','active');
  return v_id;
end;
$$;

create or replace function public.create_madrasah_invite(p_madrasah_id uuid,p_role public.member_role,p_code text,p_expires_at timestamptz)
returns void
language plpgsql security definer
set search_path = public, pg_temp
as $$
begin
  if not public.is_madrasah_member(p_madrasah_id,array['head']::public.member_role[]) then
    raise exception 'Hanya kepala madrasah yang dapat membuat kode undangan.';
  end if;
  if p_role not in ('teacher','supervisor') then raise exception 'Peran undangan tidak diizinkan.'; end if;
  if length(trim(p_code)) < 20 then raise exception 'Kode undangan terlalu pendek.'; end if;
  insert into public.madrasah_invites(madrasah_id,invite_code,target_role,expires_at,created_by)
  values(p_madrasah_id,trim(p_code),p_role,p_expires_at,auth.uid());
end;
$$;

create or replace function public.join_by_invite(p_code text)
returns uuid
language plpgsql security definer
set search_path = public, pg_temp
as $
declare v_inv public.madrasah_invites%rowtype;
begin
  if auth.uid() is null then raise exception 'Silakan masuk terlebih dahulu.'; end if;
  select * into v_inv from public.madrasah_invites
  where invite_code=trim(p_code) and consumed_at is null and expires_at > now()
  for update;
  if not found then raise exception 'Kode undangan tidak valid, sudah digunakan, atau kedaluwarsa.'; end if;
  insert into public.madrasah_memberships(madrasah_id,user_id,role,status)
  values(v_inv.madrasah_id,auth.uid(),v_inv.target_role,'active')
  on conflict(madrasah_id,user_id) do update set role=excluded.role,status='active';
  update public.madrasah_invites set consumed_at=now() where id=v_inv.id;
  return v_inv.madrasah_id;
end;
$;

create or replace function public.list_madrasah_members(p_madrasah_id uuid)
returns table(user_id uuid,full_name text,role public.member_role,created_at timestamptz)
language plpgsql security definer
set search_path = public, pg_temp
as $
begin
  if not public.is_madrasah_member(p_madrasah_id,array['head']::public.member_role[]) then
    raise exception 'Hanya kepala madrasah yang dapat melihat daftar lengkap anggota.';
  end if;
  return query
    select m.user_id,coalesce(p.full_name,''),m.role,m.created_at
    from public.madrasah_memberships m
    left join public.profiles p on p.user_id=m.user_id
    where m.madrasah_id=p_madrasah_id and m.status='active'
    order by m.created_at asc;
end;
$;

create or replace function public.submit_kokurikuler_plan(p_plan_id uuid)
returns void
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare v_plan public.kokurikuler_plans%rowtype;
begin
  select * into v_plan from public.kokurikuler_plans where id=p_plan_id for update;
  if not found then raise exception 'Dokumen tidak ditemukan.'; end if;
  if v_plan.created_by <> auth.uid() then raise exception 'Hanya guru penyusun yang dapat mengajukan dokumen ini.'; end if;
  if not public.is_madrasah_member(v_plan.madrasah_id,array['teacher']::public.member_role[]) then
    raise exception 'Akun harus memiliki peran guru aktif pada madrasah ini.';
  end if;
  if v_plan.status not in ('draft','revision') then raise exception 'Status dokumen tidak memungkinkan pengajuan.'; end if;
  update public.kokurikuler_plans set status='submitted',updated_at=now() where id=p_plan_id;
  insert into public.plan_events(plan_id,madrasah_id,actor_id,event_type,note)
  values(p_plan_id,v_plan.madrasah_id,auth.uid(),'submitted','Dokumen diajukan oleh guru.');
end;
$$;

create or replace function public.review_kokurikuler_plan(p_plan_id uuid,p_decision text,p_note text default '')
returns void
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare v_plan public.kokurikuler_plans%rowtype;
begin
  if p_decision not in ('approved','revision') then raise exception 'Keputusan tidak valid.'; end if;
  select * into v_plan from public.kokurikuler_plans where id=p_plan_id for update;
  if not found then raise exception 'Dokumen tidak ditemukan.'; end if;
  if not public.is_madrasah_member(v_plan.madrasah_id,array['head']::public.member_role[]) then
    raise exception 'Hanya kepala madrasah yang dapat memeriksa dan memutuskan dokumen.';
  end if;
  if v_plan.status <> 'submitted' then raise exception 'Dokumen belum diajukan atau sudah diproses.'; end if;
  update public.kokurikuler_plans set status=p_decision,updated_at=now() where id=p_plan_id;
  insert into public.plan_events(plan_id,madrasah_id,actor_id,event_type,note)
  values(p_plan_id,v_plan.madrasah_id,auth.uid(),p_decision,coalesce(p_note,''));
end;
$$;

create or replace function public.add_supervisor_note(p_plan_id uuid,p_note text)
returns void
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare v_plan public.kokurikuler_plans%rowtype;
begin
  if nullif(trim(coalesce(p_note,'')),'') is null then raise exception 'Catatan pembinaan wajib diisi.'; end if;
  select * into v_plan from public.kokurikuler_plans where id=p_plan_id;
  if not found then raise exception 'Dokumen tidak ditemukan.'; end if;
  if v_plan.status not in ('submitted','approved','revision') then
    raise exception 'Pengawas hanya dapat memberi catatan pada dokumen yang sudah diajukan.';
  end if;
  if not public.is_madrasah_member(v_plan.madrasah_id,array['supervisor']::public.member_role[]) then
    raise exception 'Hanya pengawas yang terdaftar pada madrasah ini yang dapat memberi catatan pembinaan.';
  end if;
  insert into public.plan_events(plan_id,madrasah_id,actor_id,event_type,note)
  values(p_plan_id,v_plan.madrasah_id,auth.uid(),'supervisor_note',trim(p_note));
end;
$$;

grant usage on schema public to authenticated;\n\nalter table public.profiles enable row level security;
alter table public.madrasahs enable row level security;
alter table public.madrasah_memberships enable row level security;
alter table public.madrasah_invites enable row level security;
alter table public.kokurikuler_plans enable row level security;
alter table public.plan_events enable row level security;

drop policy if exists "profile_self_read" on public.profiles;
create policy "profile_self_read" on public.profiles for select to authenticated using (user_id=auth.uid());
drop policy if exists "profile_self_update" on public.profiles;
create policy "profile_self_update" on public.profiles for update to authenticated using (user_id=auth.uid()) with check (user_id=auth.uid());

drop policy if exists "madrasah_member_read" on public.madrasahs;
create policy "madrasah_member_read" on public.madrasahs for select to authenticated using (public.is_madrasah_member(id));

drop policy if exists "membership_self_or_head_read" on public.madrasah_memberships;
create policy "membership_self_or_head_read" on public.madrasah_memberships for select to authenticated
using (user_id=auth.uid() or public.is_madrasah_member(madrasah_id,array['head']::public.member_role[]));

drop policy if exists "plan_member_read" on public.kokurikuler_plans;
create policy "plan_member_read" on public.kokurikuler_plans for select to authenticated using (public.is_madrasah_member(madrasah_id));
drop policy if exists "teacher_create_own_draft" on public.kokurikuler_plans;
create policy "teacher_create_own_draft" on public.kokurikuler_plans for insert to authenticated
with check (created_by=auth.uid() and status='draft' and public.is_madrasah_member(madrasah_id,array['teacher']::public.member_role[]));
drop policy if exists "teacher_edit_own_draft" on public.kokurikuler_plans;
create policy "teacher_edit_own_draft" on public.kokurikuler_plans for update to authenticated
using (created_by=auth.uid() and status in ('draft','revision') and public.is_madrasah_member(madrasah_id,array['teacher']::public.member_role[]))
with check (created_by=auth.uid() and status in ('draft','revision') and public.is_madrasah_member(madrasah_id,array['teacher']::public.member_role[]));

drop policy if exists "plan_events_member_read" on public.plan_events;
create policy "plan_events_member_read" on public.plan_events for select to authenticated using (public.is_madrasah_member(madrasah_id));

revoke all on public.madrasahs,public.madrasah_memberships,public.madrasah_invites,public.kokurikuler_plans,public.plan_events from anon;
grant select on public.profiles to authenticated;
grant update(full_name) on public.profiles to authenticated;
grant select on public.madrasahs,public.madrasah_memberships,public.kokurikuler_plans,public.plan_events to authenticated;
revoke insert,update on public.kokurikuler_plans from authenticated;
grant insert(madrasah_id,title,academic_year,payload,created_by) on public.kokurikuler_plans to authenticated;
grant update(title,academic_year,payload,updated_at) on public.kokurikuler_plans to authenticated;

revoke all on function public.is_madrasah_member(uuid,public.member_role[]) from public;
revoke all on function public.create_madrasah(text,text,text,text) from public;
revoke all on function public.create_madrasah_invite(uuid,public.member_role,text,timestamptz) from public;
revoke all on function public.join_by_invite(text) from public;
revoke all on function public.list_madrasah_members(uuid) from public;
revoke all on function public.submit_kokurikuler_plan(uuid) from public;
revoke all on function public.review_kokurikuler_plan(uuid,text,text) from public;
revoke all on function public.add_supervisor_note(uuid,text) from public;
grant execute on function public.is_madrasah_member(uuid,public.member_role[]) to authenticated;
grant execute on function public.create_madrasah(text,text,text,text) to authenticated;
grant execute on function public.create_madrasah_invite(uuid,public.member_role,text,timestamptz) to authenticated;
grant execute on function public.join_by_invite(text) to authenticated;
grant execute on function public.list_madrasah_members(uuid) to authenticated;
grant execute on function public.submit_kokurikuler_plan(uuid) to authenticated;
grant execute on function public.review_kokurikuler_plan(uuid,text,text) to authenticated;
grant execute on function public.add_supervisor_note(uuid,text) to authenticated;

-- End of schema. Test access policies before inviting real madrasahs.
