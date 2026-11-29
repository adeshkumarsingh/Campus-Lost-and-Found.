begin;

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
  if length(note) < 1 or length(note) > 600 then raise exception 'Enter an outcome of up to 600 characters'; end if;
  if not ((request.status = 'screening' and next_status in ('closed','ineligible'))
      or (request.status = 'forwarded' and next_status = 'closed')) then
    raise exception 'This status change is unavailable';
  end if;
  if next_status = 'closed' then
    summary := 'Security recorded the outcome of your manual CCTV review. See the update in your dashboard.';
  else
    summary := 'Your review request was marked ineligible. See the update in your dashboard.';
  end if;
  update public.campus_reviews r set status = next_status, student_update = note
  where r.id = request_id;
  insert into public.campus_review_events(review_id, actor, status, note) values (request_id, auth.uid(), next_status, note);
  perform public.campus_notify(request.campus, request.student, 'review:' || request_id || ':' || next_status, summary);
end;
$$;

revoke all on function public.campus_set_review_status(uuid,text,text) from public, anon, authenticated;
grant execute on function public.campus_set_review_status(uuid,text,text) to authenticated;

commit;
