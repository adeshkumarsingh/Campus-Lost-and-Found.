begin;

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

commit;
