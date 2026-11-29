begin;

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

revoke all on function public.campus_staff_reviews(), public.campus_set_review_status(uuid,text,text) from public, anon, authenticated;
grant execute on function public.campus_staff_reviews(), public.campus_set_review_status(uuid,text,text) to authenticated;

commit;
