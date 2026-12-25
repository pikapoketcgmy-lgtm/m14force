-- M14 Force guard time clock: tables, access rules, clock-in functions
create table public.profiles(
  id uuid primary key references auth.users(id) on delete cascade,
  role text not null check (role in ('admin','guard','client')),
  name text not null,
  phone text not null unique,
  created_at timestamptz not null default now());
create table public.guard_pay(
  guard_id uuid primary key references public.profiles(id) on delete cascade,
  salary numeric not null default 0,
  std_hours numeric not null default 8,
  ot_rate numeric not null default 20,
  trip_rate numeric not null default 200);
create table public.jobs(
  id uuid primary key default gen_random_uuid(),
  name text not null,
  client_id uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now());
create table public.job_rates(
  job_id uuid primary key references public.jobs(id) on delete cascade,
  bill_rate numeric not null default 0);
create table public.job_guards(
  job_id uuid not null references public.jobs(id) on delete cascade,
  guard_id uuid not null references public.profiles(id) on delete cascade,
  primary key(job_id,guard_id));
create table public.shifts(
  id uuid primary key default gen_random_uuid(),
  guard_id uuid not null references public.profiles(id) on delete cascade,
  job_id uuid references public.jobs(id) on delete set null,
  clock_in timestamptz not null,
  clock_out timestamptz,
  trip boolean not null default false,
  rest boolean not null default false,
  entered_by text not null default 'guard',
  check (clock_out is null or clock_out > clock_in));
create index shifts_guard_in on public.shifts(guard_id, clock_in desc);
create index shifts_job on public.shifts(job_id);
create index jobs_client on public.jobs(client_id);
create index job_guards_guard on public.job_guards(guard_id);
create unique index shifts_one_open on public.shifts(guard_id) where clock_out is null;

create function public.is_admin() returns boolean language sql stable security definer set search_path = '' as
$$ select exists(select 1 from public.profiles where id = (select auth.uid()) and role = 'admin') $$;

alter table public.profiles enable row level security;
alter table public.guard_pay enable row level security;
alter table public.jobs enable row level security;
alter table public.job_rates enable row level security;
alter table public.job_guards enable row level security;
alter table public.shifts enable row level security;

create policy profiles_read on public.profiles for select to authenticated using (id = (select auth.uid()) or (select public.is_admin()));
create policy profiles_admin_upd on public.profiles for update to authenticated using ((select public.is_admin())) with check ((select public.is_admin()));
create policy pay_read on public.guard_pay for select to authenticated using (guard_id = (select auth.uid()) or (select public.is_admin()));
create policy pay_admin_ins on public.guard_pay for insert to authenticated with check ((select public.is_admin()));
create policy pay_admin_upd on public.guard_pay for update to authenticated using ((select public.is_admin())) with check ((select public.is_admin()));
create policy job_guards_read on public.job_guards for select to authenticated using (guard_id = (select auth.uid()) or (select public.is_admin()));
create policy job_guards_admin_ins on public.job_guards for insert to authenticated with check ((select public.is_admin()));
create policy job_guards_admin_del on public.job_guards for delete to authenticated using ((select public.is_admin()));
create policy jobs_read on public.jobs for select to authenticated using ((select public.is_admin()) or exists(select 1 from public.job_guards g where g.job_id = jobs.id and g.guard_id = (select auth.uid())));
create policy jobs_admin_ins on public.jobs for insert to authenticated with check ((select public.is_admin()));
create policy jobs_admin_upd on public.jobs for update to authenticated using ((select public.is_admin())) with check ((select public.is_admin()));
create policy jobs_admin_del on public.jobs for delete to authenticated using ((select public.is_admin()));
create policy rates_admin_read on public.job_rates for select to authenticated using ((select public.is_admin()));
create policy rates_admin_ins on public.job_rates for insert to authenticated with check ((select public.is_admin()));
create policy rates_admin_upd on public.job_rates for update to authenticated using ((select public.is_admin())) with check ((select public.is_admin()));
create policy shifts_read on public.shifts for select to authenticated using (guard_id = (select auth.uid()) or (select public.is_admin()));
create policy shifts_admin_ins on public.shifts for insert to authenticated with check ((select public.is_admin()));
create policy shifts_admin_upd on public.shifts for update to authenticated using ((select public.is_admin())) with check ((select public.is_admin()));
create policy shifts_admin_del on public.shifts for delete to authenticated using ((select public.is_admin()));

-- Guards clock in and out through these functions, so the time is the server's time.
create function public.clock_in(p_job uuid, p_trip boolean default false, p_rest boolean default false) returns uuid
language plpgsql security definer set search_path = '' as $$
declare v uuid; uid uuid := auth.uid();
begin
  if not exists(select 1 from public.profiles where id = uid and role = 'guard') then raise exception 'not a guard'; end if;
  if not exists(select 1 from public.job_guards where job_id = p_job and guard_id = uid) then raise exception 'job not assigned'; end if;
  if exists(select 1 from public.shifts where guard_id = uid and clock_out is null) then raise exception 'already on duty'; end if;
  insert into public.shifts(guard_id, job_id, clock_in, trip, rest, entered_by) values (uid, p_job, now(), coalesce(p_trip,false), coalesce(p_rest,false), 'guard') returning id into v;
  return v;
end $$;
create function public.clock_out() returns void
language sql security definer set search_path = '' as
$$ update public.shifts set clock_out = now() where guard_id = (select auth.uid()) and clock_out is null $$;
-- A client sees only shifts on jobs where they are the client: guard name, job name, times and their own rate.
create function public.my_client_shifts(p_from timestamptz, p_to timestamptz)
returns table(id uuid, job text, guard text, clock_in timestamptz, clock_out timestamptz, bill_rate numeric)
language sql stable security definer set search_path = '' as $$
  select s.id, j.name, p.name, s.clock_in, s.clock_out, coalesce(r.bill_rate,0)
  from public.shifts s join public.jobs j on j.id = s.job_id join public.profiles p on p.id = s.guard_id
  left join public.job_rates r on r.job_id = j.id
  where j.client_id = (select auth.uid()) and (s.clock_out is null or (s.clock_in >= p_from and s.clock_in < p_to))
  order by s.clock_in desc limit 1000 $$;
revoke execute on function public.is_admin(), public.clock_in(uuid, boolean, boolean), public.clock_out(), public.my_client_shifts(timestamptz, timestamptz) from public, anon;
grant execute on function public.is_admin(), public.clock_in(uuid, boolean, boolean), public.clock_out(), public.my_client_shifts(timestamptz, timestamptz) to authenticated;

-- Migration 2 (job_monthly_fee_billing): jobs are billed a fixed monthly fee per assigned guard (default) or by the hour.
alter table public.job_rates
  add column bill_mode text not null default 'monthly' check (bill_mode in ('monthly','hourly')),
  add column monthly_fee numeric not null default 0;
create or replace function public.my_client_shifts(p_from timestamptz, p_to timestamptz)
returns table(id uuid, job text, guard text, clock_in timestamptz, clock_out timestamptz, bill_rate numeric)
language sql stable security definer set search_path = '' as $$
  select s.id, j.name, p.name, s.clock_in, s.clock_out, case when r.bill_mode = 'hourly' then coalesce(r.bill_rate,0) else 0 end
  from public.shifts s join public.jobs j on j.id = s.job_id join public.profiles p on p.id = s.guard_id
  left join public.job_rates r on r.job_id = j.id
  where j.client_id = (select auth.uid()) and (s.clock_out is null or (s.clock_in >= p_from and s.clock_in < p_to))
  order by s.clock_in desc limit 1000 $$;
create function public.my_client_jobs()
returns table(id uuid, job text, bill_mode text, bill_rate numeric, monthly_fee numeric, guards integer, created_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select j.id, j.name, coalesce(r.bill_mode,'monthly'), coalesce(r.bill_rate,0), coalesce(r.monthly_fee,0),
    (select count(*)::int from public.job_guards g where g.job_id = j.id), j.created_at
  from public.jobs j left join public.job_rates r on r.job_id = j.id
  where j.client_id = (select auth.uid()) order by j.created_at $$;
revoke execute on function public.my_client_jobs() from public, anon;
grant execute on function public.my_client_jobs() to authenticated;

-- Migration 3 (attendance_billing_and_inactive_guards): removed guards with shifts are kept as inactive; clients get job and guard ids.
alter table public.profiles add column active boolean not null default true;
create or replace function public.clock_in(p_job uuid, p_trip boolean default false, p_rest boolean default false) returns uuid
language plpgsql security definer set search_path = '' as $$
declare v uuid; uid uuid := auth.uid();
begin
  if not exists(select 1 from public.profiles where id = uid and role = 'guard' and active) then raise exception 'not a guard'; end if;
  if not exists(select 1 from public.job_guards where job_id = p_job and guard_id = uid) then raise exception 'job not assigned'; end if;
  if exists(select 1 from public.shifts where guard_id = uid and clock_out is null) then raise exception 'already on duty'; end if;
  insert into public.shifts(guard_id, job_id, clock_in, trip, rest, entered_by) values (uid, p_job, now(), coalesce(p_trip,false), coalesce(p_rest,false), 'guard') returning id into v;
  return v;
end $$;
drop function public.my_client_shifts(timestamptz, timestamptz);
create function public.my_client_shifts(p_from timestamptz, p_to timestamptz)
returns table(id uuid, job text, guard text, clock_in timestamptz, clock_out timestamptz, bill_rate numeric, job_id uuid, guard_id uuid)
language sql stable security definer set search_path = '' as $$
  select s.id, j.name, p.name, s.clock_in, s.clock_out, case when r.bill_mode = 'hourly' then coalesce(r.bill_rate,0) else 0 end, j.id, s.guard_id
  from public.shifts s join public.jobs j on j.id = s.job_id join public.profiles p on p.id = s.guard_id
  left join public.job_rates r on r.job_id = j.id
  where j.client_id = (select auth.uid()) and (s.clock_out is null or (s.clock_in >= p_from and s.clock_in < p_to))
  order by s.clock_in desc limit 1000 $$;
revoke execute on function public.my_client_shifts(timestamptz, timestamptz) from public, anon;
grant execute on function public.my_client_shifts(timestamptz, timestamptz) to authenticated;

-- Migration 4 (lump_sum_billing): third billing type, a lump sum for the job (amount stored in monthly_fee).
alter table public.job_rates drop constraint job_rates_bill_mode_check;
alter table public.job_rates add constraint job_rates_bill_mode_check check (bill_mode in ('monthly','hourly','lump'));

-- Migration 5 (shift_photos): a guard must take a photo to clock in and to clock out. Photos live in a private bucket.
alter table public.shifts add column photo_in text, add column photo_out text;
insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('shift-photos', 'shift-photos', false, 2097152, array['image/jpeg']);
create policy shift_photos_guard_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'shift-photos' and (storage.foldername(name))[1] = (select auth.uid())::text);
create policy shift_photos_read on storage.objects for select to authenticated
  using (bucket_id = 'shift-photos' and ((storage.foldername(name))[1] = (select auth.uid())::text or (select public.is_admin())));
drop function public.clock_in(uuid, boolean, boolean);
drop function public.clock_out();
create function public.clock_in(p_job uuid, p_trip boolean default false, p_rest boolean default false, p_photo text default null) returns uuid
language plpgsql security definer set search_path = '' as $$
declare v uuid; uid uuid := auth.uid();
begin
  if not exists(select 1 from public.profiles where id = uid and role = 'guard' and active) then raise exception 'not a guard'; end if;
  if not exists(select 1 from public.job_guards where job_id = p_job and guard_id = uid) then raise exception 'job not assigned'; end if;
  if exists(select 1 from public.shifts where guard_id = uid and clock_out is null) then raise exception 'already on duty'; end if;
  if p_photo is null or p_photo not like uid::text || '/%'
     or not exists(select 1 from storage.objects o where o.bucket_id = 'shift-photos' and o.name = p_photo and o.created_at > now() - interval '15 minutes')
     or exists(select 1 from public.shifts where photo_in = p_photo or photo_out = p_photo) then raise exception 'photo required'; end if;
  insert into public.shifts(guard_id, job_id, clock_in, trip, rest, entered_by, photo_in) values (uid, p_job, now(), coalesce(p_trip,false), coalesce(p_rest,false), 'guard', p_photo) returning id into v;
  return v;
end $$;
create function public.clock_out(p_photo text default null) returns void
language plpgsql security definer set search_path = '' as $$
declare uid uuid := auth.uid();
begin
  if p_photo is null or p_photo not like uid::text || '/%'
     or not exists(select 1 from storage.objects o where o.bucket_id = 'shift-photos' and o.name = p_photo and o.created_at > now() - interval '15 minutes')
     or exists(select 1 from public.shifts where photo_in = p_photo or photo_out = p_photo) then raise exception 'photo required'; end if;
  update public.shifts set clock_out = now(), photo_out = p_photo where guard_id = uid and clock_out is null;
end $$;
revoke execute on function public.clock_in(uuid, boolean, boolean, text), public.clock_out(text) from public, anon;
grant execute on function public.clock_in(uuid, boolean, boolean, text), public.clock_out(text) to authenticated;

-- Migration 6 (profile_photos): a profile picture per person, set by the company; the person can see only their own.
alter table public.profiles add column photo text;
insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('profile-photos', 'profile-photos', false, 2097152, array['image/jpeg']);
create policy profile_photos_admin_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'profile-photos' and (select public.is_admin()));
create policy profile_photos_read on storage.objects for select to authenticated
  using (bucket_id = 'profile-photos' and ((storage.foldername(name))[1] = (select auth.uid())::text or (select public.is_admin())));

-- Migration 7 (shift_outstation_remark): a guard who clocks in as outstation must say where; the company can edit the remark.
alter table public.shifts add column remark text;
drop function public.clock_in(uuid, boolean, boolean, text);
create function public.clock_in(p_job uuid, p_trip boolean default false, p_rest boolean default false, p_photo text default null, p_remark text default null) returns uuid
language plpgsql security definer set search_path = '' as $$
declare v uuid; uid uuid := auth.uid(); rem text := nullif(left(btrim(coalesce(p_remark,'')), 200), '');
begin
  if not exists(select 1 from public.profiles where id = uid and role = 'guard' and active) then raise exception 'not a guard'; end if;
  if not exists(select 1 from public.job_guards where job_id = p_job and guard_id = uid) then raise exception 'job not assigned'; end if;
  if exists(select 1 from public.shifts where guard_id = uid and clock_out is null) then raise exception 'already on duty'; end if;
  if coalesce(p_trip,false) and rem is null then raise exception 'remark required'; end if;
  if p_photo is null or p_photo not like uid::text || '/%'
     or not exists(select 1 from storage.objects o where o.bucket_id = 'shift-photos' and o.name = p_photo and o.created_at > now() - interval '15 minutes')
     or exists(select 1 from public.shifts where photo_in = p_photo or photo_out = p_photo) then raise exception 'photo required'; end if;
  insert into public.shifts(guard_id, job_id, clock_in, trip, rest, entered_by, photo_in, remark) values (uid, p_job, now(), coalesce(p_trip,false), coalesce(p_rest,false), 'guard', p_photo, rem) returning id into v;
  return v;
end $$;
revoke execute on function public.clock_in(uuid, boolean, boolean, text, text) from public, anon;
grant execute on function public.clock_in(uuid, boolean, boolean, text, text) to authenticated;

-- Migration 8 (gps_clocking_replaces_photo): clocking records the phone's GPS position instead of a photo. Old photos stay viewable.
alter table public.shifts
  add column in_lat double precision, add column in_lng double precision, add column in_acc double precision,
  add column out_lat double precision, add column out_lng double precision, add column out_acc double precision;
drop function public.clock_in(uuid, boolean, boolean, text, text);
drop function public.clock_out(text);
create function public.clock_in(p_job uuid, p_trip boolean default false, p_rest boolean default false, p_remark text default null,
  p_lat double precision default null, p_lng double precision default null, p_acc double precision default null) returns uuid
language plpgsql security definer set search_path = '' as $$
declare v uuid; uid uuid := auth.uid(); rem text := nullif(left(btrim(coalesce(p_remark,'')), 200), '');
begin
  if not exists(select 1 from public.profiles where id = uid and role = 'guard' and active) then raise exception 'not a guard'; end if;
  if not exists(select 1 from public.job_guards where job_id = p_job and guard_id = uid) then raise exception 'job not assigned'; end if;
  if exists(select 1 from public.shifts where guard_id = uid and clock_out is null) then raise exception 'already on duty'; end if;
  if coalesce(p_trip,false) and rem is null then raise exception 'remark required'; end if;
  if p_lat is null or p_lng is null or p_lat not between -90 and 90 or p_lng not between -180 and 180 then raise exception 'location required'; end if;
  insert into public.shifts(guard_id, job_id, clock_in, trip, rest, entered_by, remark, in_lat, in_lng, in_acc)
    values (uid, p_job, now(), coalesce(p_trip,false), coalesce(p_rest,false), 'guard', rem, p_lat, p_lng, p_acc) returning id into v;
  return v;
end $$;
create function public.clock_out(p_lat double precision default null, p_lng double precision default null, p_acc double precision default null) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if p_lat is null or p_lng is null or p_lat not between -90 and 90 or p_lng not between -180 and 180 then raise exception 'location required'; end if;
  update public.shifts set clock_out = now(), out_lat = p_lat, out_lng = p_lng, out_acc = p_acc where guard_id = (select auth.uid()) and clock_out is null;
end $$;
revoke execute on function public.clock_in(uuid, boolean, boolean, text, double precision, double precision, double precision), public.clock_out(double precision, double precision, double precision) from public, anon;
grant execute on function public.clock_in(uuid, boolean, boolean, text, double precision, double precision, double precision), public.clock_out(double precision, double precision, double precision) to authenticated;

-- Migration 9 (gps_impossible_travel_flag): see the Supabase migration of this name. Adds shifts.in_flag / out_flag ("km|minutes"),
-- function gps_jump(...), and makes clock_in / clock_out set the flag when the position is over 2 km away and implies more than 150 km/h
-- since the guard's previous recorded position. The flag warns the company; it does not block the clock-in.

-- Migration 10 (clock_out_outstation): see the Supabase migration of this name. clock_out gains p_trip and p_remark so a guard can
-- mark the shift as outstation, with the location, when clocking out.

-- Migration 11 (guard_scheduled_start_time): the company can set each guard's scheduled start time; the app shows lateness against it.
alter table public.guard_pay add column start_time time;

-- Migration 12 (shift_public_holiday): see the Supabase migration of this name. Adds shifts.holiday and clock_in(..., p_holiday).
-- The rest flag now means normal hourly rate; the holiday flag means double hourly rate.

-- Migration 13 (shift_standby): see the Supabase migration of this name. Adds shifts.standby and p_standby on clock_in and clock_out.

-- Migration 14 (client_bill_includes_guard_extras): see the Supabase migration of this name. Adds my_client_extras(p_from, p_to),
-- which returns, per job of the calling client, the guards' overtime, rest-day and public holiday pay earned on that job.

-- Migration 15 (guard_one_client_only): see the Supabase migration of this name. Triggers job_guards_one_client and
-- jobs_client_change_check stop a guard from being assigned to jobs of more than one client.

-- Migration 16 (profile_job_position): each bodyguard can have a job position, set by the company.
alter table public.profiles add column position text;

-- Migration 17 (one_profile_per_client): each client has at most one billing/assignment record (kept in the jobs table).
create unique index jobs_one_per_client on public.jobs(client_id) where client_id is not null;

-- Migration 18 (client_sees_own_bodyguards): a client can see their own bodyguards' name, position, picture and duty status. Applied 2026-12-09.
create function public.client_has_guard(p_guard uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists(select 1 from public.job_guards g join public.jobs j on j.id = g.job_id where j.client_id = (select auth.uid()) and g.guard_id = p_guard)
      or exists(select 1 from public.shifts s join public.jobs j on j.id = s.job_id where j.client_id = (select auth.uid()) and s.guard_id = p_guard) $$;
create function public.my_client_guards()
returns table(guard_id uuid, name text, job_position text, photo text, since timestamptz, standby boolean)
language sql stable security definer set search_path = '' as $$
  select p.id, p.name, p.position, p.photo, o.clock_in, coalesce(o.standby, false)
  from public.profiles p
  left join lateral (select s.clock_in, s.standby from public.shifts s join public.jobs j on j.id = s.job_id
                     where s.guard_id = p.id and s.clock_out is null and j.client_id = (select auth.uid()) order by s.clock_in desc limit 1) o on true
  where p.role = 'guard' and p.active
    and (exists(select 1 from public.job_guards g join public.jobs j on j.id = g.job_id where j.client_id = (select auth.uid()) and g.guard_id = p.id) or o.clock_in is not null)
  order by p.name $$;
revoke execute on function public.client_has_guard(uuid), public.my_client_guards() from public, anon;
grant execute on function public.client_has_guard(uuid), public.my_client_guards() to authenticated;
drop policy profile_photos_read on storage.objects;
create policy profile_photos_read on storage.objects for select to authenticated
  using (bucket_id = 'profile-photos' and ((storage.foldername(name))[1] = (select auth.uid())::text or (select public.is_admin())
         or public.client_has_guard(((storage.foldername(name))[1])::uuid)));

-- Migration 19 (profile_photos_read_safe_cast): same photo rule, but a file whose folder is not a person id can never raise an error.
drop policy profile_photos_read on storage.objects;
create policy profile_photos_read on storage.objects for select to authenticated
  using (bucket_id = 'profile-photos' and ((storage.foldername(name))[1] = (select auth.uid())::text or (select public.is_admin())
         or case when (storage.foldername(name))[1] ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
                 then public.client_has_guard(((storage.foldername(name))[1])::uuid) else false end));

-- Migration public_holiday_dates: see the Supabase migration of this name. Adds table public_holidays and the date check in clock_in.
