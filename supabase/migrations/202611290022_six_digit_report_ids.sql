begin;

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

commit;
