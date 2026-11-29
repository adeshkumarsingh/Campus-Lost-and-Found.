begin;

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
