begin;

alter table public.campus_reports
  add column if not exists staff_contact_requested boolean not null default false;

alter table public.campus_groups
  add column if not exists security_phone text check (security_phone ~ '^[+]?[0-9]{7,15}$');

create or replace function public.campus_my_found_handoffs()
returns table (id uuid, contact_requested boolean, security_phone text)
language sql stable security definer set search_path = ''
as $$
  select r.id, r.staff_contact_requested, g.security_phone
  from public.campus_reports r
  join public.campus_account_scope() s on s.campus = r.campus
  join public.campus_groups g on g.slug = r.campus
  where s.account_role = 'student' and r.created_by = (select auth.uid())
    and r.kind = 'found' and r.status = 'awaiting_deposit';
$$;

create or replace function public.campus_request_finder_contact(item_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  update public.campus_reports r set staff_contact_requested = true
  from public.campus_account_scope() s, public.campus_profiles p
  where r.id = item_id and r.campus = s.campus and r.created_by = (select auth.uid())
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
  left join public.campus_profiles p on p.user_id = r.created_by
  where s.account_role = 'security_official' and r.kind = 'found' and r.status = 'awaiting_deposit'
  order by r.created_at;
$$;

revoke all on function public.campus_my_found_handoffs(), public.campus_request_finder_contact(uuid),
  public.campus_staff_deposit_queue() from public, anon, authenticated;
grant execute on function public.campus_my_found_handoffs(), public.campus_request_finder_contact(uuid),
  public.campus_staff_deposit_queue() to authenticated;

-- Projects that ran migration 007 may have the previous form-based RPC.
-- The active frontend uses campus_create_report, followed by the separate dashboard action.
do $$
begin
  if to_regprocedure('public.campus_create_found_report(uuid,text,text,text,date,text,text,text,time,text,boolean,boolean)') is not null then
    execute 'revoke execute on function public.campus_create_found_report(uuid,text,text,text,date,text,text,text,time,text,boolean,boolean) from public, anon, authenticated';
  end if;
end;
$$;

commit;
