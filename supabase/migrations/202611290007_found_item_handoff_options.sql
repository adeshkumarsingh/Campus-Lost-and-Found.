begin;

alter table public.campus_reports
  add column if not exists staff_contact_requested boolean not null default false;

create or replace function public.campus_create_found_report(
  report_id uuid, report_title text, report_category text, report_location text,
  report_date date, report_description text, ownership_detail text, item_color text,
  item_time time, uploaded_photo text, redacted boolean, request_staff_contact boolean
)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  saved_id uuid;
begin
  if request_staff_contact and not exists (
    select 1 from public.campus_account_scope() s
    join public.campus_profiles p on p.user_id = (select auth.uid())
    where s.account_role = 'student' and p.mobile is not null
  ) then
    raise exception 'Contact requests require a verified student account with a mobile number';
  end if;

  saved_id := public.campus_create_report(
    report_id, 'found', report_title, report_category, report_location, report_date,
    report_description, ownership_detail, item_color, item_time, uploaded_photo, redacted
  );
  if request_staff_contact then
    update public.campus_reports r set staff_contact_requested = true
    where r.id = saved_id and r.created_by = (select auth.uid());
  end if;
  return saved_id;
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

revoke all on function public.campus_create_found_report(uuid,text,text,text,date,text,text,text,time,text,boolean,boolean),
  public.campus_staff_deposit_queue() from public, anon, authenticated;
grant execute on function public.campus_create_found_report(uuid,text,text,text,date,text,text,text,time,text,boolean,boolean),
  public.campus_staff_deposit_queue() to authenticated;

commit;
