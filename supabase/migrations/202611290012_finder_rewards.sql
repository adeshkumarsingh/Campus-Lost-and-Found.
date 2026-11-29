begin;

alter table public.campus_reports add column if not exists finder_user_id uuid references auth.users(id);

create table if not exists public.campus_return_credits (
  report_id uuid primary key references public.campus_reports(id),
  campus text not null references public.campus_groups(slug),
  finder uuid not null references auth.users(id),
  points integer not null default 100 check (points = 100),
  earned_at timestamptz not null default now()
);
create index if not exists campus_return_credits_scope_idx on public.campus_return_credits (campus, finder, earned_at);
create table if not exists public.campus_reward_settings (
  campus text primary key references public.campus_groups(slug),
  vouchers_enabled boolean not null default false
);
create table if not exists public.campus_reward_vouchers (
  id uuid primary key default gen_random_uuid(),
  campus text not null references public.campus_groups(slug),
  student uuid not null references auth.users(id),
  code text not null unique default upper(left(replace(gen_random_uuid()::text,'-',''),16)),
  issued_at timestamptz not null default now(),
  used_at timestamptz,
  used_by uuid references auth.users(id)
);
create index if not exists campus_reward_vouchers_scope_idx on public.campus_reward_vouchers (campus,student);
create table if not exists public.campus_reward_semesters (
  id uuid primary key default gen_random_uuid(),
  campus text not null references public.campus_groups(slug),
  name text not null check (length(btrim(name)) between 1 and 80),
  starts_on date not null,
  ends_on date not null check (ends_on >= starts_on),
  certificates_enabled boolean not null default false,
  unique (campus, starts_on)
);
create table if not exists public.campus_report_events (
  id bigint generated always as identity primary key,
  report_id uuid not null references public.campus_reports(id),
  campus text not null references public.campus_groups(slug),
  actor uuid references auth.users(id),
  event text not null,
  happened_at timestamptz not null default now()
);
alter table public.campus_return_credits enable row level security;
alter table public.campus_reward_settings enable row level security;
alter table public.campus_reward_vouchers enable row level security;
alter table public.campus_reward_semesters enable row level security;
alter table public.campus_report_events enable row level security;
revoke all on public.campus_return_credits, public.campus_reward_settings, public.campus_reward_vouchers,
  public.campus_reward_semesters, public.campus_report_events from public, anon, authenticated;

create or replace function public.campus_staff_file_found(
  report_id uuid, report_title text, report_category text, report_location text, report_date date,
  report_description text, ownership_detail text, item_color text, item_time time,
  uploaded_photo text, redacted boolean, finder_registration text
)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare
  scope record;
  finder_id uuid;
  saved_id uuid;
begin
  select * into scope from public.campus_account_scope();
  if scope.account_role is distinct from 'security_official' then raise exception 'Security Official access is required'; end if;
  select p.user_id into finder_id from public.campus_profiles p join auth.users u on u.id = p.user_id
    join public.campus_group_domains d on d.domain = split_part(lower(u.email),'@',2) and d.campus = scope.campus
    where p.role = 'student' and p.mobile is not null and u.email_confirmed_at is not null
      and p.registration_number = upper(btrim(finder_registration));
  if finder_id is null then raise exception 'No verified student in this university matches that registration number'; end if;
  saved_id := public.campus_create_report(report_id, 'found', report_title, report_category, report_location,
    report_date, report_description, ownership_detail, item_color, item_time, uploaded_photo, redacted);
  update public.campus_reports r set finder_user_id = finder_id where r.id = saved_id;
  return saved_id;
end;
$$;

create or replace function public.campus_my_reports()
returns table (id uuid, title text, kind text, status text)
language sql stable security definer set search_path = ''
as $$
  select r.id, r.title, r.kind, r.status from public.campus_reports r
  join public.campus_account_scope() s on s.campus = r.campus
  where r.created_by = (select auth.uid()) or r.finder_user_id = (select auth.uid())
  order by r.created_at desc;
$$;

create or replace function public.campus_no_finder_claim()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if exists (select 1 from public.campus_reports r where r.id = new.report_id
      and coalesce(r.finder_user_id, r.created_by) = new.claimant) then
    raise exception 'You cannot claim an item you reported as found';
  end if;
  return new;
end;
$$;
drop trigger if exists campus_no_finder_claim on public.campus_claims;
create trigger campus_no_finder_claim before insert on public.campus_claims
for each row execute function public.campus_no_finder_claim();

create or replace function public.campus_record_report_event()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  finder_id uuid;
  credited uuid;
begin
  if tg_op = 'UPDATE' and old.status is not distinct from new.status then return new; end if;
  insert into public.campus_report_events(report_id,campus,actor,event)
  values(new.id,new.campus,auth.uid(),new.status);

  if new.kind = 'found' and new.status = 'returned' then
    finder_id := coalesce(new.finder_user_id, new.created_by);
    if exists (select 1 from public.campus_profiles p join auth.users u on u.id = p.user_id
        join public.campus_group_domains d on d.domain = split_part(lower(u.email),'@',2)
        where p.user_id = finder_id and p.role = 'student' and p.mobile is not null and p.registration_number is not null
          and u.email_confirmed_at is not null and d.campus = new.campus)
      and exists (select 1 from public.campus_claims c where c.report_id = new.id and c.status = 'returned' and c.claimant <> finder_id) then
      insert into public.campus_return_credits(report_id,campus,finder)
      values(new.id,new.campus,finder_id) on conflict (report_id) do nothing
      returning report_id into credited;
      if credited is not null then
        perform public.campus_notify(new.campus, finder_id, 'reward:' || new.id, 'You earned 100 points for the verified return of ' || new.title || '.');
      end if;
    end if;
  end if;
  return new;
end;
$$;
drop trigger if exists campus_record_report_event on public.campus_reports;
create trigger campus_record_report_event after insert or update of status on public.campus_reports
for each row execute function public.campus_record_report_event();

create or replace function public.campus_reward_balance(campus_key text, student_key uuid)
returns bigint language sql stable set search_path = ''
as $$
  select coalesce((select sum(c.points) from public.campus_return_credits c where c.campus = campus_key and c.finder = student_key),0)
    - 1000 * (select count(*) from public.campus_reward_vouchers v where v.campus = campus_key and v.student = student_key);
$$;

create or replace function public.campus_my_wallet()
returns table (earned_points bigint, available_points bigint, vouchers_enabled boolean)
language sql stable security definer set search_path = ''
as $$
  select coalesce((select sum(c.points) from public.campus_return_credits c where c.campus = s.campus and c.finder = auth.uid()),0),
    public.campus_reward_balance(s.campus, auth.uid()),
    coalesce((select t.vouchers_enabled from public.campus_reward_settings t where t.campus = s.campus),false)
  from public.campus_account_scope() s where s.account_role = 'student';
$$;

create or replace function public.campus_my_vouchers()
returns table (code text, issued_at timestamptz, used_at timestamptz)
language sql stable security definer set search_path = ''
as $$
  select v.code,v.issued_at,v.used_at from public.campus_reward_vouchers v
  join public.campus_account_scope() s on s.campus = v.campus
  where s.account_role = 'student' and v.student = auth.uid() order by v.issued_at desc;
$$;

create or replace function public.campus_redeem_voucher()
returns text language plpgsql security definer set search_path = ''
as $$
declare
  scope record;
  voucher_code text;
begin
  select * into scope from public.campus_account_scope();
  if scope.account_role is distinct from 'student' then raise exception 'A verified student account is required'; end if;
  if not exists (select 1 from public.campus_reward_settings t where t.campus = scope.campus and t.vouchers_enabled) then
    raise exception 'Your university has not enabled voucher redemption';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(scope.campus || ':' || auth.uid()::text, 0));
  if public.campus_reward_balance(scope.campus, auth.uid()) < 1000 then raise exception 'At least 1,000 points are required'; end if;
  insert into public.campus_reward_vouchers as v(campus,student)
  values (scope.campus, auth.uid()) returning v.code into voucher_code;
  return voucher_code;
end;
$$;

create or replace function public.campus_use_voucher(voucher_code text)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  update public.campus_reward_vouchers v set used_at = now(), used_by = auth.uid()
  from public.campus_account_scope() s
  where s.account_role = 'security_official' and s.campus = v.campus
    and v.code = upper(btrim(voucher_code)) and v.used_at is null;
  if not found then raise exception 'This voucher is unavailable or was already used'; end if;
end;
$$;

create or replace function public.campus_my_semester_recognition()
returns table (semester text, end_date date, semester_points bigint, campus_rank bigint, badge text, certificate_ready boolean)
language sql stable security definer set search_path = ''
as $$
  with scope as (
    select * from public.campus_account_scope() where account_role = 'student'
  ), terms as (
    select sem.* from public.campus_reward_semesters sem join scope s on s.campus = sem.campus
    where sem.starts_on <= timezone('Asia/Kolkata',statement_timestamp())::date
  ), rankings as (
    select t.id,t.name,t.ends_on,t.certificates_enabled,c.finder,sum(c.points) as points,
      dense_rank() over (partition by t.id order by sum(c.points) desc) as position
    from terms t join public.campus_return_credits c on c.campus = t.campus
      and timezone('Asia/Kolkata',c.earned_at)::date between t.starts_on and t.ends_on
    group by t.id,t.name,t.ends_on,t.certificates_enabled,c.finder
  )
  select r.name,r.ends_on,r.points,r.position,
    case when r.position = 1 and r.ends_on < timezone('Asia/Kolkata',statement_timestamp())::date
      then 'Semester Top Finder' when r.points >= 100 then 'Good Samaritan' end,
    r.position = 1 and r.certificates_enabled and r.ends_on < timezone('Asia/Kolkata',statement_timestamp())::date
  from rankings r where r.finder = auth.uid() order by r.ends_on desc;
$$;

revoke all on function public.campus_staff_file_found(uuid,text,text,text,date,text,text,text,time,text,boolean,text),
  public.campus_no_finder_claim(), public.campus_record_report_event(), public.campus_reward_balance(text,uuid),
  public.campus_my_wallet(), public.campus_my_vouchers(), public.campus_redeem_voucher(), public.campus_use_voucher(text),
  public.campus_my_semester_recognition() from public, anon, authenticated;
grant execute on function public.campus_staff_file_found(uuid,text,text,text,date,text,text,text,time,text,boolean,text),
  public.campus_my_wallet(), public.campus_my_vouchers(), public.campus_redeem_voucher(), public.campus_use_voucher(text),
  public.campus_my_semester_recognition() to authenticated;

commit;
