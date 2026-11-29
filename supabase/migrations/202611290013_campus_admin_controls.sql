begin;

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

commit;
