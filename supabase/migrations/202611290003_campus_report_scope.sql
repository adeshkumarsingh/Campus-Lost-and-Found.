begin;

create table if not exists public.campus_groups (
  slug text primary key check (slug ~ '^[a-z0-9-]+$'),
  name text not null
);
create table if not exists public.campus_group_domains (
  domain text primary key references public.campus_email_domains(domain) on delete cascade,
  campus text not null references public.campus_groups(slug)
);
create table if not exists public.campus_staff_groups (
  user_id uuid primary key references public.campus_profiles(user_id) on delete cascade,
  campus text not null references public.campus_groups(slug)
);
alter table public.campus_groups enable row level security;
alter table public.campus_group_domains enable row level security;
alter table public.campus_staff_groups enable row level security;
revoke all on public.campus_groups, public.campus_group_domains, public.campus_staff_groups from public, anon, authenticated;

insert into public.campus_groups (slug, name) values ('name-university', 'Name University')
on conflict (slug) do nothing;
insert into public.campus_group_domains (domain, campus) values ('name.university.in', 'name-university')
on conflict (domain) do nothing;

create or replace function public.campus_account_scope()
returns table (campus text, campus_name text, account_role text)
language sql stable security definer set search_path = ''
as $$
  select g.slug, g.name, p.role
  from public.campus_profiles p
  join auth.users u on u.id = p.user_id
  left join public.campus_group_domains d on d.domain = split_part(lower(u.email), '@', 2)
  left join public.campus_staff_groups s on s.user_id = p.user_id
  join public.campus_groups g on g.slug = case when p.role in ('main_admin', 'appointed_admin') then s.campus else d.campus end
  where p.user_id = (select auth.uid()) and u.email_confirmed_at is not null
    and (p.role <> 'student' or (p.mobile is not null and p.registration_number is not null));
$$;
revoke all on function public.campus_account_scope() from public, anon, authenticated;
grant execute on function public.campus_account_scope() to authenticated;

create table if not exists public.campus_reports (
  id uuid primary key,
  created_by uuid not null references auth.users(id),
  campus text not null references public.campus_groups(slug),
  kind text not null check (kind in ('lost', 'found')),
  title text not null check (length(btrim(title)) between 1 and 100),
  category text not null check (category in ('Electronics','Documents','ID cards','Bags','Books','Accessories','Clothing','Keys','Other')),
  location text not null check (length(btrim(location)) between 1 and 150),
  incident_date date not null,
  description text not null check (length(btrim(description)) between 1 and 600),
  photo_path text unique,
  status text not null check (status in ('open','awaiting_deposit','in_custody','returned')),
  created_at timestamptz not null default now()
);
create index if not exists campus_reports_scope_idx on public.campus_reports (campus, kind, status, created_at desc);

create table if not exists public.campus_report_private (
  report_id uuid primary key references public.campus_reports(id) on delete cascade,
  ownership_detail text not null check (length(ownership_detail) <= 600),
  color text not null check (length(color) <= 60),
  incident_time time
);
create table if not exists public.campus_claims (
  id uuid primary key default gen_random_uuid(),
  report_id uuid not null references public.campus_reports(id),
  claimant uuid not null references auth.users(id),
  evidence text not null check (length(btrim(evidence)) between 1 and 1000),
  status text not null default 'under_review' check (status in ('under_review','ready_for_pickup','rejected','returned','closed')),
  created_at timestamptz not null default now()
);
create unique index if not exists campus_active_claim_idx on public.campus_claims (report_id, claimant)
where status in ('under_review','ready_for_pickup');
alter table public.campus_reports enable row level security;
alter table public.campus_report_private enable row level security;
alter table public.campus_claims enable row level security;
revoke all on public.campus_reports, public.campus_report_private, public.campus_claims from public, anon, authenticated;

-- Safe listing projections keep lost-report details and finder identities out of peer responses.
create or replace function public.campus_list_reports(requested_kind text)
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
  order by r.created_at desc limit 200;
$$;

create or replace function public.campus_create_report(
  report_id uuid, report_kind text, report_title text, report_category text, report_location text,
  report_date date, report_description text, ownership_detail text, item_color text,
  item_time time, uploaded_photo text, redacted boolean
)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare scope record;
begin
  select * into scope from public.campus_account_scope();
  if scope.campus is null or scope.account_role not in ('student','security_official')
     or (scope.account_role = 'security_official' and report_kind <> 'found') then
    raise exception 'A verified campus account is required';
  end if;
  if report_kind = 'found' and coalesce(length(btrim(ownership_detail)), 0) = 0 then
    raise exception 'An ownership clue is required';
  end if;
  if report_kind = 'lost' and uploaded_photo is null then
    raise exception 'A listing photo is required';
  end if;
  if uploaded_photo is not null then
    if report_category in ('Documents','ID cards') and redacted is distinct from true then
      raise exception 'Confirm that private document details are covered';
    end if;
    if uploaded_photo <> scope.campus || '/' || auth.uid()::text || '/' || report_id::text
       or not exists (select 1 from storage.objects o where o.bucket_id = 'campus-report-photos' and o.name = uploaded_photo) then
      raise exception 'Photo does not belong to this report';
    end if;
  end if;
  insert into public.campus_reports (id, created_by, campus, kind, title, category, location, incident_date, description, photo_path, status)
  values (report_id, auth.uid(), scope.campus, report_kind, btrim(report_title), report_category, btrim(report_location),
    report_date, btrim(report_description), uploaded_photo, case when report_kind = 'lost' then 'open' else 'awaiting_deposit' end);
  insert into public.campus_report_private (report_id, ownership_detail, color, incident_time)
  values (report_id, btrim(coalesce(ownership_detail,'')), btrim(coalesce(item_color,'')), item_time);
  return report_id;
end;
$$;

create or replace function public.campus_my_reports()
returns table (id uuid, title text, kind text, status text)
language sql stable security definer set search_path = ''
as $$
  select r.id, r.title, r.kind, r.status from public.campus_reports r
  join public.campus_account_scope() s on s.campus = r.campus
  where r.created_by = (select auth.uid()) order by r.created_at desc;
$$;

create or replace function public.campus_claim_item(item_id uuid, proof text)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare new_id uuid;
begin
  perform r.id
  from public.campus_reports r join public.campus_account_scope() s on s.campus = r.campus
  where r.id = item_id and r.kind = 'found' and r.status = 'in_custody' and s.account_role = 'student'
    and r.created_by <> auth.uid()
  for update of r;
  if not found then raise exception 'Item is unavailable for this account'; end if;
  insert into public.campus_claims(report_id, claimant, evidence)
  values (item_id, auth.uid(), btrim(proof)) returning id into new_id;
  return new_id;
end;
$$;

create or replace function public.campus_my_claims()
returns table (id uuid, title text, status text)
language sql stable security definer set search_path = ''
as $$
  select c.id, r.title, c.status from public.campus_claims c join public.campus_reports r on r.id = c.report_id
  join public.campus_account_scope() s on s.campus = r.campus
  where c.claimant = (select auth.uid()) order by c.created_at desc;
$$;

create or replace function public.campus_staff_deposits()
returns table (id uuid, title text, location text)
language sql stable security definer set search_path = ''
as $$
  select r.id, r.title, r.location from public.campus_reports r
  join public.campus_account_scope() s on s.campus = r.campus
  where s.account_role = 'security_official' and r.status = 'awaiting_deposit' order by r.created_at;
$$;

create or replace function public.campus_confirm_deposit(item_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  update public.campus_reports r set status = 'in_custody'
  from public.campus_account_scope() s
  where r.id = item_id and r.campus = s.campus and r.status = 'awaiting_deposit'
    and s.account_role = 'security_official';
  if not found then raise exception 'Deposit is unavailable for this account'; end if;
end;
$$;

create or replace function public.campus_can_read_photo(photo_name text)
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.campus_reports r join public.campus_account_scope() s on s.campus = r.campus
    where r.photo_path = photo_name and ((r.kind = 'lost' and r.status = 'open') or r.created_by = (select auth.uid()))
  );
$$;
create or replace function public.campus_can_delete_photo(photo_name text)
returns boolean language sql stable security definer set search_path = ''
as $$
  select not exists (select 1 from public.campus_reports r where r.photo_path = photo_name);
$$;
revoke all on function public.campus_list_reports(text), public.campus_create_report(uuid,text,text,text,text,date,text,text,text,time,text,boolean),
  public.campus_my_reports(), public.campus_claim_item(uuid,text), public.campus_my_claims(),
  public.campus_staff_deposits(), public.campus_confirm_deposit(uuid),
  public.campus_can_read_photo(text), public.campus_can_delete_photo(text) from public, anon, authenticated;
grant execute on function public.campus_list_reports(text), public.campus_create_report(uuid,text,text,text,text,date,text,text,text,time,text,boolean),
  public.campus_my_reports(), public.campus_claim_item(uuid,text), public.campus_my_claims(),
  public.campus_staff_deposits(), public.campus_confirm_deposit(uuid),
  public.campus_can_read_photo(text), public.campus_can_delete_photo(text) to authenticated;

insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('campus-report-photos', 'campus-report-photos', false, 512000, array['image/jpeg','image/png','image/webp'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists campus_upload_report_photo on storage.objects;
create policy campus_upload_report_photo on storage.objects for insert to authenticated
with check (
  bucket_id = 'campus-report-photos'
  and (storage.foldername(name))[2] = (select auth.uid())::text
  and cardinality(storage.foldername(name)) = 2
  and exists (select 1 from public.campus_account_scope() s where s.campus = (storage.foldername(name))[1] and s.account_role in ('student','security_official'))
);
drop policy if exists campus_read_report_photo on storage.objects;
create policy campus_read_report_photo on storage.objects for select to authenticated
using (bucket_id = 'campus-report-photos' and (
  public.campus_can_read_photo(name)
  or ((storage.foldername(name))[2] = (select auth.uid())::text
    and exists (select 1 from public.campus_account_scope() s where s.campus = (storage.foldername(name))[1]))
));
drop policy if exists campus_delete_unused_photo on storage.objects;
create policy campus_delete_unused_photo on storage.objects for delete to authenticated
using (bucket_id = 'campus-report-photos' and (storage.foldername(name))[2] = (select auth.uid())::text
  and exists (select 1 from public.campus_account_scope() s where s.campus = (storage.foldername(name))[1])
  and public.campus_can_delete_photo(name));

create unique index if not exists campus_ready_claim_idx on public.campus_claims (report_id)
where status = 'ready_for_pickup';

create or replace function public.campus_staff_claims()
returns table (id uuid, report_id uuid, title text, evidence text, identifying_clue text, status text)
language sql stable security definer set search_path = ''
as $$
  select c.id, r.id, r.title, c.evidence, p.ownership_detail, c.status
  from public.campus_claims c join public.campus_reports r on r.id = c.report_id
  join public.campus_report_private p on p.report_id = r.id
  join public.campus_account_scope() s on s.campus = r.campus
  where s.account_role in ('appointed_admin', 'security_official')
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
  if action_name in ('verify', 'reject') and target.account_role in ('appointed_admin','security_official') then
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
revoke all on function public.campus_staff_claims(), public.campus_staff_claim_action(uuid,text) from public, anon, authenticated;
grant execute on function public.campus_staff_claims(), public.campus_staff_claim_action(uuid,text) to authenticated;

commit;
