begin;

create or replace function public.campus_reject_future_report_date()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.incident_date > (timezone('Asia/Kolkata', statement_timestamp()))::date then
    raise exception 'Select today or an earlier date' using errcode = '22023';
  end if;
  return new;
end;
$$;

revoke all on function public.campus_reject_future_report_date() from public, anon, authenticated;
drop trigger if exists campus_report_date_limit on public.campus_reports;
create trigger campus_report_date_limit
  before insert or update of incident_date on public.campus_reports
  for each row execute function public.campus_reject_future_report_date();

commit;
