begin;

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

commit;
