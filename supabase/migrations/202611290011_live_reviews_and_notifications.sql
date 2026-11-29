begin;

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

commit;
