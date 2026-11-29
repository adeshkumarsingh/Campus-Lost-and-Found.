-- CampusFind LPU release: requires the live core, callback migration 008, and staff-email migration 009.
-- Applies pending changes without resetting data.
begin;

-- 202611290006_report_date_limit.sql
create or replace function public.campus_reject_future_report_date()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.incident_date > (timezone('Asia/Kolkata', statement_timestamp()))::date then
    raise exception 'Select today or an earlier date' using errcode = '22023';
  end if;
  return new;
end;
$$;

revoke all on function public.campus_reject_future_report_date() from public, anon, authenticated;
drop trigger if exists campus_report_date_limit on public.campus_reports;
create trigger campus_report_date_limit
  before insert or update of incident_date on public.campus_reports
  for each row execute function public.campus_reject_future_report_date();

-- 202611290010_security_report_overview.sql
create or replace function public.campus_staff_reports()
returns table (
  id uuid, kind text, title text, category text, location text,
  incident_date date, status text, created_at timestamptz
)
language sql stable security definer set search_path = ''
as $$
  select r.id, r.kind, r.title, r.category, r.location, r.incident_date, r.status, r.created_at
  from public.campus_reports r
  join public.campus_account_scope() s on s.campus = r.campus
  where s.account_role in ('security_official', 'appointed_admin', 'main_admin')
  order by r.created_at desc;
$$;

revoke all on function public.campus_staff_reports() from public, anon, authenticated;
grant execute on function public.campus_staff_reports() to authenticated;

-- 202611290011_live_reviews_and_notifications.sql
create table if not exists public.campus_reviews (
  id uuid primary key default gen_random_uuid(),
  campus text not null references public.campus_groups(slug),
  student uuid not null references auth.users(id),
  lost_report uuid references public.campus_reports(id),
  item text not null check (length(item) between 1 and 100),
  incident text not null check (incident in ('Lost item','Suspected theft')),
  location text not null check (length(location) between 1 and 150),
  incident_date date not null,
  time_window text not null check (length(time_window) between 1 and 80),
  details text not null check (length(details) between 1 and 1200),
  reason text not null check (length(reason) between 1 and 600),
  status text not null default 'screening' check (status in ('screening','forwarded','ineligible','closed')),
  university_reference text,
  student_update text,
  created_at timestamptz not null default now()
);
create index if not exists campus_reviews_scope_idx on public.campus_reviews (campus, status, created_at desc);
create table if not exists public.campus_review_events (
  id bigint generated always as identity primary key,
  review_id uuid not null references public.campus_reviews(id) on delete cascade,
  actor uuid not null references auth.users(id),
  status text not null,
  note text,
  created_at timestamptz not null default now()
);
create table if not exists public.campus_notifications (
  id uuid primary key default gen_random_uuid(),
  campus text not null references public.campus_groups(slug),
  recipient uuid not null references auth.users(id),
  event_key text not null,
  message text not null,
  created_at timestamptz not null default now(),
  read_at timestamptz,
  unique (recipient, event_key)
);
create index if not exists campus_notification_owner_idx on public.campus_notifications (recipient, campus, created_at desc);
create table if not exists public.campus_watchlist (
  report_id uuid primary key references public.campus_reports(id) on delete cascade,
  created_at timestamptz not null default now()
);
alter table public.campus_reviews enable row level security;
alter table public.campus_review_events enable row level security;
alter table public.campus_notifications enable row level security;
alter table public.campus_watchlist enable row level security;
revoke all on public.campus_reviews, public.campus_review_events, public.campus_notifications, public.campus_watchlist from public, anon, authenticated;

create or replace function public.campus_notify(campus_key text, user_key uuid, event_id text, notification_text text)
returns void language sql set search_path = ''
as $$
  insert into public.campus_notifications(campus, recipient, event_key, message)
  values (campus_key, user_key, event_id, notification_text)
  on conflict (recipient, event_key) do nothing;
$$;
revoke all on function public.campus_notify(text,uuid,text,text) from public, anon, authenticated;

create or replace function public.campus_submit_review(
  item_name text, incident_type text, incident_location text, occurred_on date, occurred_at text,
  incident_details text, review_reason text, linked_report uuid, declared boolean
)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare
  scope record;
  new_id uuid;
begin
  select * into scope from public.campus_account_scope();
  if scope.account_role is distinct from 'student' then raise exception 'A verified student account is required'; end if;
  if declared is distinct from true then raise exception 'Confirm the declaration first'; end if;
  if occurred_on > timezone('Asia/Kolkata', statement_timestamp())::date then raise exception 'Incident date cannot be in the future'; end if;
  if linked_report is not null and not exists (
    select 1 from public.campus_reports r where r.id = linked_report and r.campus = scope.campus
      and r.created_by = auth.uid() and r.kind = 'lost'
  ) then raise exception 'Link only your own lost report'; end if;

  insert into public.campus_reviews(campus, student, lost_report, item, incident, location, incident_date, time_window, details, reason)
  values (scope.campus, auth.uid(), linked_report, btrim(item_name), incident_type, btrim(incident_location), occurred_on,
    btrim(occurred_at), btrim(incident_details), btrim(review_reason))
  returning id into new_id;
  insert into public.campus_review_events(review_id, actor, status) values (new_id, auth.uid(), 'screening');
  perform public.campus_notify(scope.campus, auth.uid(), 'review:' || new_id || ':screening', 'Your university review request was submitted.');
  return new_id;
end;
$$;

create or replace function public.campus_my_reviews()
returns table (id uuid, item text, status text, student_update text, created_at timestamptz)
language sql stable security definer set search_path = ''
as $$
  select r.id, r.item, r.status, r.student_update, r.created_at from public.campus_reviews r
  join public.campus_account_scope() s on s.campus = r.campus
  where s.account_role = 'student' and r.student = (select auth.uid()) order by r.created_at desc;
$$;

create or replace function public.campus_staff_reviews()
returns table (
  id uuid, item text, status text, incident text, location text, incident_date date, time_window text,
  details text, reason text, lost_report uuid, university_reference text, student_update text
)
language sql stable security definer set search_path = ''
as $$
  select r.id,r.item,r.status,r.incident,r.location,r.incident_date,r.time_window,r.details,r.reason,
    r.lost_report,r.university_reference,r.student_update
  from public.campus_reviews r join public.campus_account_scope() s on s.campus = r.campus
  where s.account_role = 'security_official' order by r.created_at desc;
$$;

create or replace function public.campus_set_review_status(request_id uuid, next_status text, reference_or_note text)
returns void language plpgsql security definer set search_path = ''
as $$
declare
  request record;
  note text := btrim(coalesce(reference_or_note, ''));
  summary text;
begin
  select r.* into request from public.campus_reviews r
  join public.campus_account_scope() s on s.campus = r.campus
  where r.id = request_id and s.account_role = 'security_official'
  for update of r;
  if request.id is null then raise exception 'This request is unavailable for your role'; end if;
  if length(note) < 1 or length(note) > 600 then raise exception 'Enter a reference or update of up to 600 characters'; end if;
  if not ((request.status = 'screening' and next_status in ('forwarded','ineligible'))
      or (request.status = 'forwarded' and next_status = 'closed')) then
    raise exception 'This status change is unavailable';
  end if;
  if next_status = 'forwarded' then
    summary := 'Your request was forwarded to the university for review.';
  elsif next_status = 'closed' then
    summary := 'The university review is closed. See the update in your dashboard.';
  else
    summary := 'Your review request was marked ineligible. See the update in your dashboard.';
  end if;
  update public.campus_reviews r set status = next_status,
    university_reference = case when next_status = 'forwarded' then note else r.university_reference end,
    student_update = case when next_status = 'forwarded' then summary else note end
  where r.id = request_id;
  insert into public.campus_review_events(review_id, actor, status, note) values (request_id, auth.uid(), next_status, note);
  perform public.campus_notify(request.campus, request.student, 'review:' || request_id || ':' || next_status, summary);
end;
$$;

create or replace function public.campus_my_notifications()
returns table (id uuid, message text, created_at timestamptz, read_at timestamptz)
language sql stable security definer set search_path = ''
as $$
  select n.id,n.message,n.created_at,n.read_at
  from public.campus_notifications n join public.campus_account_scope() s on s.campus = n.campus
  where n.recipient = (select auth.uid()) order by n.created_at desc limit 50;
$$;

create or replace function public.campus_read_notification(notification_id uuid)
returns void language sql security definer set search_path = ''
as $$
  update public.campus_notifications n set read_at = now()
  from public.campus_account_scope() s
  where n.id = notification_id and n.recipient = (select auth.uid()) and n.campus = s.campus and n.read_at is null;
$$;

create or replace function public.campus_my_watchlist()
returns setof uuid language sql stable security definer set search_path = ''
as $$
  select w.report_id from public.campus_watchlist w
  join public.campus_reports r on r.id = w.report_id
  join public.campus_account_scope() s on s.campus = r.campus
  where s.account_role = 'student' and r.created_by = (select auth.uid()) and r.status = 'open';
$$;

create or replace function public.campus_set_watch(report_key uuid, enabled boolean)
returns void language plpgsql security definer set search_path = ''
as $$
declare lost record;
begin
  select r.* into lost from public.campus_reports r
  join public.campus_account_scope() s on s.campus = r.campus
  where s.account_role = 'student' and r.id = report_key and r.created_by = (select auth.uid())
    and r.kind = 'lost' and r.status = 'open';
  if lost.id is null or enabled is null then raise exception 'This lost report is unavailable'; end if;
  if enabled then
    insert into public.campus_watchlist (report_id) values (report_key) on conflict do nothing;
    insert into public.campus_notifications(campus,recipient,event_key,message)
      select lost.campus,lost.created_by,'match:' || lost.id || ':' || r.id,
        'Possible match for ' || lost.title || ': ' || r.title
      from public.campus_reports r
      where r.campus = lost.campus and r.kind = 'found' and r.status = 'in_custody'
        and r.category = lost.category and r.created_by <> lost.created_by
        and abs(r.incident_date - lost.incident_date) <= 14
      on conflict (recipient,event_key) do nothing;
  else
    delete from public.campus_watchlist w where w.report_id = report_key;
  end if;
end;
$$;

create or replace function public.campus_report_status_notifications()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if new.kind = 'found' and new.status = 'in_custody' and old.status is distinct from new.status then
    perform public.campus_notify(new.campus, new.created_by, 'deposit:' || new.id, 'Security accepted the deposit for ' || new.title || '.');
    insert into public.campus_notifications(campus,recipient,event_key,message)
      select new.campus,r.created_by,'match:' || r.id || ':' || new.id,
        'Possible match for ' || r.title || ': ' || new.title
      from public.campus_watchlist w join public.campus_reports r on r.id = w.report_id
      where r.campus = new.campus and r.kind = 'lost' and r.status = 'open'
        and r.category = new.category and r.created_by <> new.created_by
        and abs(new.incident_date - r.incident_date) <= 14
      on conflict (recipient,event_key) do nothing;
  end if;
  return new;
end;
$$;
drop trigger if exists campus_report_status_notifications on public.campus_reports;
create trigger campus_report_status_notifications after update of status on public.campus_reports
for each row execute function public.campus_report_status_notifications();

create or replace function public.campus_claim_status_notifications()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare item record;
begin
  if tg_op = 'UPDATE' and old.status is not distinct from new.status then return new; end if;
  select r.campus, r.title into item from public.campus_reports r where r.id = new.report_id;
  perform public.campus_notify(item.campus, new.claimant, 'claim:' || new.id || ':' || new.status,
    case new.status
      when 'under_review' then 'Your claim for ' || item.title || ' was submitted.'
      when 'ready_for_pickup' then 'Your claim for ' || item.title || ' is approved. Visit the Security Office for pickup.'
      when 'rejected' then 'Your claim for ' || item.title || ' was declined.'
      when 'returned' then 'The handover for ' || item.title || ' was recorded.'
      else 'Your claim for ' || item.title || ' is closed.'
    end);
  return new;
end;
$$;
drop trigger if exists campus_claim_status_notifications on public.campus_claims;
create trigger campus_claim_status_notifications after insert or update of status on public.campus_claims
for each row execute function public.campus_claim_status_notifications();

revoke all on function public.campus_report_status_notifications(), public.campus_claim_status_notifications(),
  public.campus_submit_review(text,text,text,date,text,text,text,uuid,boolean), public.campus_my_reviews(),
  public.campus_staff_reviews(), public.campus_set_review_status(uuid,text,text), public.campus_my_notifications(),
  public.campus_read_notification(uuid), public.campus_my_watchlist(), public.campus_set_watch(uuid,boolean)
from public, anon, authenticated;
grant execute on function public.campus_submit_review(text,text,text,date,text,text,text,uuid,boolean),
  public.campus_my_reviews(), public.campus_staff_reviews(), public.campus_set_review_status(uuid,text,text),
  public.campus_my_notifications(), public.campus_read_notification(uuid), public.campus_my_watchlist(), public.campus_set_watch(uuid,boolean)
to authenticated;

-- 202611290012_finder_rewards.sql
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

-- 202611290013_campus_admin_controls.sql
alter table public.campus_profiles add column if not exists staff_active boolean not null default true;

create or replace function public.campus_admin_staff()
returns table (email text, role text)
language sql stable security definer set search_path = ''
as $$
  select u.email::text,p.role
  from public.campus_account_scope() s
  join public.campus_staff_groups a on a.campus = s.campus
  join public.campus_profiles p on p.user_id = a.user_id
  join auth.users u on u.id = p.user_id
  where s.account_role = 'main_admin' and p.role in ('main_admin','security_official') and p.staff_active
  order by p.role,u.email;
$$;

create or replace function public.campus_admin_assign(staff_email text, staff_role text)
returns void language plpgsql security definer set search_path = ''
as $$
declare
  scope record;
  candidate record;
begin
  select * into scope from public.campus_account_scope();
  if scope.account_role is distinct from 'main_admin' then raise exception 'Main Admin access is required'; end if;
  if staff_role is distinct from 'security_official' then raise exception 'Only the Security Officer role can be assigned here'; end if;
  select p.user_id,p.role,p.registration_number,a.campus as assigned_campus,d.campus as email_campus
  into candidate
  from public.campus_profiles p join auth.users u on u.id = p.user_id
  left join public.campus_staff_groups a on a.user_id = p.user_id
  left join public.campus_group_domains d on d.domain = split_part(lower(u.email),'@',2)
  where lower(u.email) = lower(btrim(staff_email)) and u.email_confirmed_at is not null
  for update of p;
  if candidate.user_id is null or candidate.role = 'main_admin'
    or (candidate.role = 'student' and candidate.registration_number is not null)
    or (candidate.assigned_campus is not null and candidate.assigned_campus <> scope.campus)
    or (candidate.assigned_campus is null and candidate.email_campus is not null and candidate.email_campus <> scope.campus) then
    raise exception 'Use a verified staff account available for your campus';
  end if;
  update public.campus_profiles set role = 'security_official', staff_active = true where user_id = candidate.user_id;
  insert into public.campus_staff_groups as a(user_id,campus) values (candidate.user_id,scope.campus)
  on conflict (user_id) do nothing;
  if not exists (select 1 from public.campus_staff_groups a where a.user_id = candidate.user_id and a.campus = scope.campus) then
    raise exception 'Staff account already assigned to another campus';
  end if;
end;
$$;

create or replace function public.campus_admin_settings()
returns table (security_phone text, vouchers_enabled boolean)
language sql stable security definer set search_path = ''
as $$
  select g.security_phone,coalesce(r.vouchers_enabled,false)
  from public.campus_account_scope() s join public.campus_groups g on g.slug = s.campus
  left join public.campus_reward_settings r on r.campus = s.campus where s.account_role = 'main_admin';
$$;

create or replace function public.campus_admin_save_settings(phone text, vouchers boolean)
returns void language plpgsql security definer set search_path = ''
as $$
declare
  scope record;
  normalized text := nullif(regexp_replace(btrim(coalesce(phone,'')), '[[:space:]()-]', '', 'g'),'');
begin
  select * into scope from public.campus_account_scope();
  if scope.account_role is distinct from 'main_admin' then raise exception 'Main Admin access is required'; end if;
  if normalized is not null and normalized !~ '^[+]?[0-9]{7,15}$' then
    raise exception 'Enter an official phone number with 7 to 15 digits';
  end if;
  update public.campus_groups set security_phone = normalized where slug = scope.campus;
  insert into public.campus_reward_settings as r(campus,vouchers_enabled) values (scope.campus,coalesce(vouchers,false))
  on conflict (campus) do update set vouchers_enabled = excluded.vouchers_enabled;
end;
$$;

create or replace function public.campus_admin_stats()
returns table (lost bigint, found bigint, returned bigint, pending_claims bigint, average_recovery_hours numeric)
language sql stable security definer set search_path = ''
as $$
  select count(*) filter (where r.kind = 'lost'),
    count(*) filter (where r.kind = 'found'),
    count(*) filter (where r.kind = 'found' and r.status = 'returned'),
    (select count(*) from public.campus_claims c join public.campus_reports cr on cr.id=c.report_id
       where cr.campus=s.campus and c.status in ('under_review','ready_for_pickup')),
    round(avg(extract(epoch from (closed.happened_at - r.created_at))/3600),1)
  from public.campus_account_scope() s
  left join public.campus_reports r on r.campus = s.campus
  left join lateral (
    select e.happened_at from public.campus_report_events e
    where e.report_id = r.id and e.event='returned' order by e.happened_at limit 1
  ) closed on true
  where s.account_role = 'main_admin' group by s.campus;
$$;

create or replace function public.campus_admin_add_semester(term_name text, begins date, ends date, certificates boolean)
returns void language plpgsql security definer set search_path = ''
as $$
declare scope record;
begin
  select * into scope from public.campus_account_scope();
  if scope.account_role is distinct from 'main_admin' then raise exception 'Main Admin access is required'; end if;
  if exists (select 1 from public.campus_reward_semesters t where t.campus=scope.campus and t.starts_on<>begins
    and daterange(t.starts_on,t.ends_on,'[]') && daterange(begins,ends,'[]'))
  then raise exception 'Semester dates overlap an existing term'; end if;
  insert into public.campus_reward_semesters as sem(campus,name,starts_on,ends_on,certificates_enabled)
  values (scope.campus,btrim(term_name),begins,ends,coalesce(certificates,false))
  on conflict (campus,starts_on) do update set name=excluded.name,ends_on=excluded.ends_on,
    certificates_enabled=excluded.certificates_enabled;
end;
$$;

create or replace function public.campus_priority_document_alert()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if new.category in ('Documents','ID cards') then
    insert into public.campus_notifications(campus,recipient,event_key,message)
      select new.campus,p.user_id,'priority-document:' || new.id,'Priority document report: ' || new.title
      from public.campus_profiles p join auth.users u on u.id=p.user_id
      left join public.campus_staff_groups a on a.user_id=p.user_id
      left join public.campus_group_domains d on d.domain=split_part(lower(u.email),'@',2)
      where u.email_confirmed_at is not null and p.staff_active and (
        (p.role='main_admin' and a.campus=new.campus)
        or (p.role='security_official' and coalesce(a.campus,d.campus)=new.campus)
      ) on conflict (recipient,event_key) do nothing;
  end if;
  return new;
end;
$$;
drop trigger if exists campus_priority_document_alert on public.campus_reports;
create trigger campus_priority_document_alert after insert on public.campus_reports
for each row execute function public.campus_priority_document_alert();

revoke all on function public.campus_admin_staff(), public.campus_admin_assign(text,text), public.campus_admin_settings(),
  public.campus_admin_save_settings(text,boolean), public.campus_admin_stats(), public.campus_admin_add_semester(text,date,date,boolean),
  public.campus_priority_document_alert() from public, anon, authenticated;
grant execute on function public.campus_admin_staff(), public.campus_admin_assign(text,text), public.campus_admin_settings(),
  public.campus_admin_save_settings(text,boolean), public.campus_admin_stats(), public.campus_admin_add_semester(text,date,date,boolean) to authenticated;

-- 202611290014_private_callback_details.sql
-- The student only receives the callback state. Staff contact details stay private.
drop function if exists public.campus_my_found_handoffs();
create function public.campus_my_found_handoffs()
returns table (id uuid, contact_requested boolean)
language sql stable security definer set search_path = ''
as $$
  select r.id, r.staff_contact_requested
  from public.campus_reports r
  join public.campus_account_scope() s on s.campus = r.campus
  where s.account_role = 'student' and r.created_by = (select auth.uid())
    and r.kind = 'found' and r.status = 'awaiting_deposit';
$$;
revoke all on function public.campus_my_found_handoffs() from public, anon, authenticated;
grant execute on function public.campus_my_found_handoffs() to authenticated;

-- 202611290015_two_staff_roles.sql
alter table public.campus_profiles add column if not exists staff_active boolean not null default true;

-- Preserve former staff accounts and all their records. Their roles must be explicitly reassigned.
update public.campus_profiles set role = 'security_official', staff_active = false where role = 'appointed_admin';
alter table public.campus_profiles drop constraint if exists campus_profiles_role_check;
alter table public.campus_profiles add constraint campus_profiles_role_check
  check (role in ('student','main_admin','security_official'));

drop policy if exists campus_profile_read_own on public.campus_profiles;
create policy campus_profile_read_own on public.campus_profiles
  for select to authenticated using (
    (select auth.uid()) = user_id and (
      (role in ('main_admin','security_official') and staff_active)
      or (role = 'student' and (select public.campus_current_university_email()))
    )
  );

create or replace function public.campus_account_scope()
returns table (campus text, campus_name text, account_role text)
language sql stable security definer set search_path = ''
as $$
  select g.slug, g.name, p.role
  from public.campus_profiles p
  join auth.users u on u.id = p.user_id
  left join public.campus_group_domains d on d.domain = split_part(lower(u.email), '@', 2)
  left join public.campus_staff_groups s on s.user_id = p.user_id
  join public.campus_groups g on g.slug = case
    when p.role = 'student' then d.campus
    when p.role = 'security_official' then coalesce(s.campus, d.campus)
    when p.role = 'main_admin' then s.campus
  end
  where p.user_id = (select auth.uid()) and u.email_confirmed_at is not null
    and ((p.role = 'student' and p.mobile is not null and p.registration_number is not null)
      or (p.role in ('main_admin','security_official') and p.staff_active));
$$;
revoke all on function public.campus_account_scope() from public, anon, authenticated;
grant execute on function public.campus_account_scope() to authenticated;

create or replace function public.campus_staff_claims()
returns table (id uuid, report_id uuid, title text, evidence text, identifying_clue text, status text)
language sql stable security definer set search_path = ''
as $$
  select c.id, r.id, r.title, c.evidence, p.ownership_detail, c.status
  from public.campus_claims c join public.campus_reports r on r.id = c.report_id
  join public.campus_report_private p on p.report_id = r.id
  join public.campus_account_scope() s on s.campus = r.campus
  where s.account_role = 'security_official'
    and c.status in ('under_review', 'ready_for_pickup')
  order by c.created_at;
$$;

create or replace function public.campus_staff_claim_action(claim_id uuid, action_name text)
returns void language plpgsql security definer set search_path = ''
as $$
declare target record;
begin
  select c.report_id, c.status, s.account_role into target
  from public.campus_claims c join public.campus_reports r on r.id = c.report_id
  join public.campus_account_scope() s on s.campus = r.campus
  where c.id = claim_id and r.status = 'in_custody'
  for update of r;
  if target.report_id is null then raise exception 'Claim is unavailable for this account'; end if;
  if action_name in ('verify', 'reject') and target.account_role = 'security_official' then
    update public.campus_claims c
      set status = case when action_name = 'verify' then 'ready_for_pickup' else 'rejected' end
      where c.id = claim_id and c.status = 'under_review';
    if not found then raise exception 'Claim is already reviewed'; end if;
  elsif action_name = 'handover' and target.account_role = 'security_official' then
    update public.campus_claims c set status = 'returned'
      where c.id = claim_id and c.status = 'ready_for_pickup';
    if not found then raise exception 'Verify the ownership claim before handover'; end if;
    update public.campus_reports r set status = 'returned' where r.id = target.report_id;
    update public.campus_claims c set status = 'closed'
      where c.report_id = target.report_id and c.status = 'under_review';
  else
    raise exception 'This action is unavailable for your role';
  end if;
end;
$$;

create or replace function public.campus_change_my_mobile(new_mobile text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  current_user_id uuid := auth.uid();
  normalized text := regexp_replace(btrim(coalesce(new_mobile, '')), '[[:space:]()+-]', '', 'g');
  updated_mobile text;
begin
  if current_user_id is null then
    raise exception 'Sign in before editing your profile' using errcode = '42501';
  end if;
  if length(coalesce(new_mobile, '')) > 40 or normalized !~ '^[0-9]{10,15}$' then
    raise exception 'Enter a valid mobile number with 10 to 15 digits' using errcode = '22023';
  end if;

  update public.campus_profiles as p
  set mobile = normalized
  from auth.users as u
  where p.user_id = current_user_id and u.id = current_user_id
    and u.email_confirmed_at is not null
    and ((p.role in ('main_admin','security_official') and p.staff_active)
      or (public.campus_current_university_email()
        and (p.role = 'student' and p.registration_number is not null)))
  returning p.mobile into updated_mobile;

  if not found then
    raise exception 'Your verified profile is unavailable' using errcode = '42501';
  end if;
  return updated_mobile;
exception
  when unique_violation then
    raise exception 'That mobile number is already associated with an account' using errcode = '23505';
end;
$$;
revoke all on function public.campus_change_my_mobile(text) from public, anon, authenticated;
grant execute on function public.campus_change_my_mobile(text) to authenticated;

-- Upgrade feature functions already installed on the hosted project.
do $upgrade$
begin
  if to_regclass('public.campus_reviews') is not null then
    execute $replace$
create or replace function public.campus_staff_reviews()
returns table (
  id uuid, item text, status text, incident text, location text, incident_date date, time_window text,
  details text, reason text, lost_report uuid, university_reference text, student_update text
)
language sql stable security definer set search_path = ''
as $$
  select r.id,r.item,r.status,r.incident,r.location,r.incident_date,r.time_window,r.details,r.reason,
    r.lost_report,r.university_reference,r.student_update
  from public.campus_reviews r join public.campus_account_scope() s on s.campus = r.campus
  where s.account_role = 'security_official' order by r.created_at desc;
$$;
$replace$;
    execute $replace$
create or replace function public.campus_set_review_status(request_id uuid, next_status text, reference_or_note text)
returns void language plpgsql security definer set search_path = ''
as $$
declare
  request record;
  note text := btrim(coalesce(reference_or_note, ''));
  summary text;
begin
  select r.* into request from public.campus_reviews r
  join public.campus_account_scope() s on s.campus = r.campus
  where r.id = request_id and s.account_role = 'security_official'
  for update of r;
  if request.id is null then raise exception 'This request is unavailable for your role'; end if;
  if length(note) < 1 or length(note) > 600 then raise exception 'Enter a reference or update of up to 600 characters'; end if;
  if not ((request.status = 'screening' and next_status in ('forwarded','ineligible'))
      or (request.status = 'forwarded' and next_status = 'closed')) then
    raise exception 'This status change is unavailable';
  end if;
  if next_status = 'forwarded' then
    summary := 'Your request was forwarded to the university for review.';
  elsif next_status = 'closed' then
    summary := 'The university review is closed. See the update in your dashboard.';
  else
    summary := 'Your review request was marked ineligible. See the update in your dashboard.';
  end if;
  update public.campus_reviews r set status = next_status,
    university_reference = case when next_status = 'forwarded' then note else r.university_reference end,
    student_update = case when next_status = 'forwarded' then summary else note end
  where r.id = request_id;
  insert into public.campus_review_events(review_id, actor, status, note) values (request_id, auth.uid(), next_status, note);
  perform public.campus_notify(request.campus, request.student, 'review:' || request_id || ':' || next_status, summary);
end;
$$;
$replace$;
  end if;
  if to_regprocedure('public.campus_admin_assign(text,text)') is not null then
    execute $replace$
create or replace function public.campus_admin_staff()
returns table (email text, role text)
language sql stable security definer set search_path = ''
as $$
  select u.email::text,p.role
  from public.campus_account_scope() s
  join public.campus_staff_groups a on a.campus = s.campus
  join public.campus_profiles p on p.user_id = a.user_id
  join auth.users u on u.id = p.user_id
  where s.account_role = 'main_admin' and p.role in ('main_admin','security_official') and p.staff_active
  order by p.role,u.email;
$$;
$replace$;
    execute $replace$
create or replace function public.campus_admin_assign(staff_email text, staff_role text)
returns void language plpgsql security definer set search_path = ''
as $$
declare
  scope record;
  candidate record;
begin
  select * into scope from public.campus_account_scope();
  if scope.account_role is distinct from 'main_admin' then raise exception 'Main Admin access is required'; end if;
  if staff_role is distinct from 'security_official' then raise exception 'Only the Security Officer role can be assigned here'; end if;
  select p.user_id,p.role,p.registration_number,a.campus as assigned_campus,d.campus as email_campus
  into candidate
  from public.campus_profiles p join auth.users u on u.id = p.user_id
  left join public.campus_staff_groups a on a.user_id = p.user_id
  left join public.campus_group_domains d on d.domain = split_part(lower(u.email),'@',2)
  where lower(u.email) = lower(btrim(staff_email)) and u.email_confirmed_at is not null
  for update of p;
  if candidate.user_id is null or candidate.role = 'main_admin'
    or (candidate.role = 'student' and candidate.registration_number is not null)
    or (candidate.assigned_campus is not null and candidate.assigned_campus <> scope.campus)
    or (candidate.assigned_campus is null and candidate.email_campus is not null and candidate.email_campus <> scope.campus) then
    raise exception 'Use a verified staff account available for your campus';
  end if;
  update public.campus_profiles set role = 'security_official', staff_active = true where user_id = candidate.user_id;
  insert into public.campus_staff_groups as a(user_id,campus) values (candidate.user_id,scope.campus)
  on conflict (user_id) do nothing;
  if not exists (select 1 from public.campus_staff_groups a where a.user_id = candidate.user_id and a.campus = scope.campus) then
    raise exception 'Staff account already assigned to another campus';
  end if;
end;
$$;
$replace$;
    execute $replace$
create or replace function public.campus_priority_document_alert()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if new.category in ('Documents','ID cards') then
    insert into public.campus_notifications(campus,recipient,event_key,message)
      select new.campus,p.user_id,'priority-document:' || new.id,'Priority document report: ' || new.title
      from public.campus_profiles p join auth.users u on u.id=p.user_id
      left join public.campus_staff_groups a on a.user_id=p.user_id
      left join public.campus_group_domains d on d.domain=split_part(lower(u.email),'@',2)
      where u.email_confirmed_at is not null and p.staff_active and (
        (p.role='main_admin' and a.campus=new.campus)
        or (p.role='security_official' and coalesce(a.campus,d.campus)=new.campus)
      ) on conflict (recipient,event_key) do nothing;
  end if;
  return new;
end;
$$;
$replace$;
  end if;
end;
$upgrade$;

-- 202611290016_security_cctv_reviews.sql
create or replace function public.campus_staff_reviews()
returns table (
  id uuid, item text, status text, incident text, location text, incident_date date, time_window text,
  details text, reason text, lost_report uuid, university_reference text, student_update text
)
language sql stable security definer set search_path = ''
as $$
  select r.id,r.item,r.status,r.incident,r.location,r.incident_date,r.time_window,r.details,r.reason,
    r.lost_report,r.university_reference,r.student_update
  from public.campus_reviews r join public.campus_account_scope() s on s.campus = r.campus
  where s.account_role = 'security_official' order by r.created_at desc;
$$;

create or replace function public.campus_set_review_status(request_id uuid, next_status text, reference_or_note text)
returns void language plpgsql security definer set search_path = ''
as $$
declare
  request record;
  note text := btrim(coalesce(reference_or_note, ''));
  summary text;
begin
  select r.* into request from public.campus_reviews r
  join public.campus_account_scope() s on s.campus = r.campus
  where r.id = request_id and s.account_role = 'security_official'
  for update of r;
  if request.id is null then raise exception 'This request is unavailable for your role'; end if;
  if length(note) < 1 or length(note) > 600 then raise exception 'Enter a reference or update of up to 600 characters'; end if;
  if not ((request.status = 'screening' and next_status in ('forwarded','ineligible'))
      or (request.status = 'forwarded' and next_status = 'closed')) then
    raise exception 'This status change is unavailable';
  end if;
  if next_status = 'forwarded' then
    summary := 'Your request was forwarded to the university for review.';
  elsif next_status = 'closed' then
    summary := 'The university review is closed. See the update in your dashboard.';
  else
    summary := 'Your review request was marked ineligible. See the update in your dashboard.';
  end if;
  update public.campus_reviews r set status = next_status,
    university_reference = case when next_status = 'forwarded' then note else r.university_reference end,
    student_update = case when next_status = 'forwarded' then summary else note end
  where r.id = request_id;
  insert into public.campus_review_events(review_id, actor, status, note) values (request_id, auth.uid(), next_status, note);
  perform public.campus_notify(request.campus, request.student, 'review:' || request_id || ':' || next_status, summary);
end;
$$;

revoke all on function public.campus_staff_reviews(), public.campus_set_review_status(uuid,text,text) from public, anon, authenticated;
grant execute on function public.campus_staff_reviews(), public.campus_set_review_status(uuid,text,text) to authenticated;

-- 202611290017_linked_lost_report_recovery.sql
alter table public.campus_claims
  add column if not exists lost_report_id uuid references public.campus_reports(id);

create unique index if not exists campus_one_active_linked_claim
  on public.campus_claims(lost_report_id)
  where lost_report_id is not null and status in ('under_review','ready_for_pickup');

create or replace function public.campus_claim_item_with_report(item_id uuid, proof text, lost_id uuid)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare saved_claim uuid;
begin
  -- The existing claim routine locks the found report first and checks campus and ownership.
  saved_claim := public.campus_claim_item(item_id, proof);
  if lost_id is not null then
    perform r.id from public.campus_reports r
    join public.campus_account_scope() s on s.campus = r.campus
    where r.id = lost_id and r.created_by = (select auth.uid()) and s.account_role = 'student'
      and r.kind = 'lost' and r.status = 'open'
    for update of r;
    if not found then raise exception 'Choose one of your open lost reports from this university'; end if;
    update public.campus_claims set lost_report_id = lost_id where id = saved_claim;
  end if;
  return saved_claim;
exception
  when unique_violation then raise exception 'There is already an active claim for this item or linked lost report';
end;
$$;
revoke all on function public.campus_claim_item_with_report(uuid,text,uuid) from public, anon, authenticated;
grant execute on function public.campus_claim_item_with_report(uuid,text,uuid) to authenticated;

create or replace function public.campus_close_linked_lost_report()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.status = 'returned' and old.status is distinct from new.status and new.lost_report_id is not null then
    update public.campus_reports lost set status = 'returned'
    from public.campus_reports found_item
    where found_item.id = new.report_id and lost.id = new.lost_report_id
      and lost.campus = found_item.campus and lost.created_by = new.claimant
      and lost.kind = 'lost' and lost.status = 'open';
  end if;
  return new;
end;
$$;
revoke all on function public.campus_close_linked_lost_report() from public, anon, authenticated;
drop trigger if exists campus_close_linked_lost_report on public.campus_claims;
create trigger campus_close_linked_lost_report
  after update of status on public.campus_claims for each row
  execute function public.campus_close_linked_lost_report();

-- 202611290018_report_followup_fixes.sql
create or replace function public.campus_my_found_handoffs()
returns table (id uuid, contact_requested boolean)
language sql stable security definer set search_path = ''
as $$
  select r.id, r.staff_contact_requested
  from public.campus_reports r
  join public.campus_account_scope() s on s.campus = r.campus
  where s.account_role = 'student' and coalesce(r.finder_user_id, r.created_by) = (select auth.uid())
    and r.kind = 'found' and r.status = 'awaiting_deposit';
$$;

create or replace function public.campus_request_finder_contact(item_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  update public.campus_reports r set staff_contact_requested = true
  from public.campus_account_scope() s, public.campus_profiles p
  where r.id = item_id and r.campus = s.campus
    and coalesce(r.finder_user_id, r.created_by) = (select auth.uid())
    and r.kind = 'found' and r.status = 'awaiting_deposit'
    and s.account_role = 'student' and p.user_id = (select auth.uid()) and p.mobile is not null;
  if not found then
    raise exception 'Callback requests require your own pending found report and a registered mobile number';
  end if;
end;
$$;

create or replace function public.campus_staff_deposit_queue()
returns table (id uuid, title text, location text, contact_requested boolean, finder_mobile text)
language sql stable security definer set search_path = ''
as $$
  select r.id, r.title, r.location, r.staff_contact_requested,
    case when r.staff_contact_requested then p.mobile end
  from public.campus_reports r
  join public.campus_account_scope() s on s.campus = r.campus
  left join public.campus_profiles p on p.user_id = coalesce(r.finder_user_id, r.created_by)
  where s.account_role = 'security_official' and r.kind = 'found' and r.status = 'awaiting_deposit'
  order by r.created_at;
$$;

create or replace function public.campus_report_status_notifications()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if new.kind = 'found' and new.status = 'in_custody' and old.status is distinct from new.status then
    perform public.campus_notify(new.campus, coalesce(new.finder_user_id, new.created_by),
      'deposit:' || new.id, 'Security accepted the deposit for ' || new.title || '.');
    insert into public.campus_notifications(campus,recipient,event_key,message)
      select new.campus,r.created_by,'match:' || r.id || ':' || new.id,
        'Possible match for ' || r.title || ': ' || new.title
      from public.campus_watchlist w join public.campus_reports r on r.id = w.report_id
      where r.campus = new.campus and r.kind = 'lost' and r.status = 'open'
        and r.category = new.category and r.created_by <> coalesce(new.finder_user_id, new.created_by)
        and abs(new.incident_date - r.incident_date) <= 14
      on conflict (recipient,event_key) do nothing;
  end if;
  return new;
end;
$$;

create or replace function public.campus_resolve_my_lost_report(item_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  perform r.id from public.campus_reports r
  join public.campus_account_scope() s on s.campus = r.campus
  where r.id = item_id and r.created_by = (select auth.uid()) and s.account_role = 'student'
    and r.kind = 'lost' and r.status = 'open'
  for update of r;
  if not found then raise exception 'Only your own open lost report can be marked Recovered'; end if;
  if exists (
    select 1 from public.campus_claims c
    where c.lost_report_id = item_id and c.status in ('under_review','ready_for_pickup')
  ) then
    raise exception 'This report has an active linked claim. Contact the Security Office before closing it';
  end if;
  update public.campus_reports set status = 'returned' where id = item_id;
end;
$$;
revoke all on function public.campus_resolve_my_lost_report(uuid) from public, anon, authenticated;
grant execute on function public.campus_resolve_my_lost_report(uuid) to authenticated;

-- 202611290019_paginated_campus_search.sql
create or replace function public.campus_search_reports(
  requested_kind text, keyword text, category_filter text, location_filter text,
  from_date date, requested_offset integer, requested_limit integer
)
returns table (id uuid, title text, category text, location text, incident_date date, description text, photo_path text)
language sql stable security definer set search_path = ''
as $$
  select r.id, r.title,
    case when r.kind = 'found' then r.category end,
    case when r.kind = 'found' then r.location end,
    case when r.kind = 'found' then r.incident_date end,
    case when r.kind = 'found' then r.description end,
    case when r.kind = 'lost' then r.photo_path end
  from public.campus_reports r join public.campus_account_scope() s on s.campus = r.campus
  where r.kind = requested_kind
    and ((r.kind = 'lost' and r.status = 'open') or (r.kind = 'found' and r.status = 'in_custody'))
    and (nullif(btrim(keyword), '') is null or strpos(
      lower(case when r.kind = 'found' then concat_ws(' ', r.title, r.description) else r.title end),
      lower(btrim(keyword))
    ) > 0)
    and (r.kind = 'lost' or (
      (nullif(btrim(category_filter), '') is null or r.category = category_filter)
      and (nullif(btrim(location_filter), '') is null or strpos(lower(r.location), lower(btrim(location_filter))) > 0)
      and (from_date is null or r.incident_date >= from_date)
    ))
  order by r.created_at desc, r.id desc
  limit least(51, greatest(1, coalesce(requested_limit, 25)))
  offset greatest(0, coalesce(requested_offset, 0));
$$;
revoke all on function public.campus_search_reports(text,text,text,text,date,integer,integer) from public, anon, authenticated;
grant execute on function public.campus_search_reports(text,text,text,text,date,integer,integer) to authenticated;

-- 202611290020_manual_cctv_review.sql
create or replace function public.campus_set_review_status(request_id uuid, next_status text, reference_or_note text)
returns void language plpgsql security definer set search_path = ''
as $$
declare
  request record;
  note text := btrim(coalesce(reference_or_note, ''));
  summary text;
begin
  select r.* into request from public.campus_reviews r
  join public.campus_account_scope() s on s.campus = r.campus
  where r.id = request_id and s.account_role = 'security_official'
  for update of r;
  if request.id is null then raise exception 'This request is unavailable for your role'; end if;
  if length(note) < 1 or length(note) > 600 then raise exception 'Enter an outcome of up to 600 characters'; end if;
  if not ((request.status = 'screening' and next_status in ('closed','ineligible'))
      or (request.status = 'forwarded' and next_status = 'closed')) then
    raise exception 'This status change is unavailable';
  end if;
  if next_status = 'closed' then
    summary := 'Security recorded the outcome of your manual CCTV review. See the update in your dashboard.';
  else
    summary := 'Your review request was marked ineligible. See the update in your dashboard.';
  end if;
  update public.campus_reviews r set status = next_status, student_update = note
  where r.id = request_id;
  insert into public.campus_review_events(review_id, actor, status, note) values (request_id, auth.uid(), next_status, note);
  perform public.campus_notify(request.campus, request.student, 'review:' || request_id || ':' || next_status, summary);
end;
$$;

revoke all on function public.campus_set_review_status(uuid,text,text) from public, anon, authenticated;
grant execute on function public.campus_set_review_status(uuid,text,text) to authenticated;

-- Found photos are visible to verified campus accounts during Security Office custody.
-- Found document and ID card photos stay private.

create or replace function public.campus_list_reports(requested_kind text)
returns table (id uuid, title text, category text, location text, incident_date date, description text, photo_path text)
language sql stable security definer set search_path = ''
as $$
  select r.id, r.title,
    case when r.kind = 'found' then r.category end,
    case when r.kind = 'found' then r.location end,
    case when r.kind = 'found' then r.incident_date end,
    case when r.kind = 'found' then r.description end,
    case when r.kind = 'lost' or r.category not in ('Documents', 'ID cards')
         then r.photo_path end
  from public.campus_reports r join public.campus_account_scope() s on s.campus = r.campus
  where r.kind = requested_kind
    and ((r.kind = 'lost' and r.status = 'open') or (r.kind = 'found' and r.status = 'in_custody'))
  order by r.created_at desc limit 200;
$$;

create or replace function public.campus_search_reports(
  requested_kind text, keyword text, category_filter text, location_filter text,
  from_date date, requested_offset integer, requested_limit integer
)
returns table (id uuid, title text, category text, location text, incident_date date, description text, photo_path text)
language sql stable security definer set search_path = ''
as $$
  select r.id, r.title,
    case when r.kind = 'found' then r.category end,
    case when r.kind = 'found' then r.location end,
    case when r.kind = 'found' then r.incident_date end,
    case when r.kind = 'found' then r.description end,
    case when r.kind = 'lost' or r.category not in ('Documents', 'ID cards')
         then r.photo_path end
  from public.campus_reports r join public.campus_account_scope() s on s.campus = r.campus
  where r.kind = requested_kind
    and ((r.kind = 'lost' and r.status = 'open') or (r.kind = 'found' and r.status = 'in_custody'))
    and (nullif(btrim(keyword), '') is null or strpos(
      lower(case when r.kind = 'found' then concat_ws(' ', r.title, r.description) else r.title end),
      lower(btrim(keyword))
    ) > 0)
    and (r.kind = 'lost' or (
      (nullif(btrim(category_filter), '') is null or r.category = category_filter)
      and (nullif(btrim(location_filter), '') is null or strpos(lower(r.location), lower(btrim(location_filter))) > 0)
      and (from_date is null or r.incident_date >= from_date)
    ))
  order by r.created_at desc, r.id desc
  limit least(51, greatest(1, coalesce(requested_limit, 25)))
  offset greatest(0, coalesce(requested_offset, 0));
$$;

create or replace function public.campus_can_read_photo(photo_name text)
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.campus_reports r join public.campus_account_scope() s on s.campus = r.campus
    where r.photo_path = photo_name and (
      r.created_by = (select auth.uid())
      or (r.kind = 'lost' and r.status = 'open')
      or (r.kind = 'found' and r.status = 'in_custody'
          and r.category not in ('Documents', 'ID cards'))
    )
  );
$$;

create sequence if not exists public.campus_report_number_seq
  as integer start with 100000 minvalue 100000 maxvalue 999999 no cycle;

alter table public.campus_reports
  add column if not exists report_number integer not null
  default nextval('public.campus_report_number_seq'::regclass);

alter sequence public.campus_report_number_seq owned by public.campus_reports.report_number;
create unique index if not exists campus_reports_report_number_idx
  on public.campus_reports (report_number);

create or replace function public.campus_report_numbers(report_ids uuid[])
returns table (id uuid, report_number integer)
language sql stable security definer set search_path = ''
as $$
  select r.id, r.report_number
  from public.campus_reports r join public.campus_account_scope() s on s.campus = r.campus
  where r.id = any(report_ids) and (
    r.created_by = (select auth.uid())
    or (r.kind = 'lost' and r.status = 'open')
    or (r.kind = 'found' and r.status = 'in_custody')
  );
$$;

create or replace function public.campus_found_report_by_number(found_number integer)
returns uuid
language sql stable security definer set search_path = ''
as $$
  select r.id
  from public.campus_reports r join public.campus_account_scope() s on s.campus = r.campus
  where r.report_number = found_number and r.kind = 'found'
    and s.account_role = 'student'
    and (r.status = 'in_custody' or r.created_by = (select auth.uid()));
$$;

revoke all on function public.campus_report_numbers(uuid[]), public.campus_found_report_by_number(integer) from public, anon, authenticated;
grant execute on function public.campus_report_numbers(uuid[]), public.campus_found_report_by_number(integer) to authenticated;

create or replace function public.campus_report_numbers(report_ids uuid[])
returns table (id uuid, report_number integer)
language sql stable security definer set search_path = ''
as $$
  select r.id, r.report_number
  from public.campus_reports r join public.campus_account_scope() s on s.campus = r.campus
  where r.id = any(report_ids) and (
    r.created_by = (select auth.uid())
    or r.finder_user_id = (select auth.uid())
    or s.account_role in ('security_official', 'main_admin')
    or (r.kind = 'lost' and r.status = 'open')
    or (r.kind = 'found' and r.status = 'in_custody')
  );
$$;

commit;
