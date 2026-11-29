begin;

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

commit;
