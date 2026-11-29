begin;

-- The student only receives the callback state. Staff contact details stay private.
drop function if exists public.campus_my_found_handoffs();
create function public.campus_my_found_handoffs()
returns table (id uuid, contact_requested boolean)
language sql stable security definer set search_path = ''
as $$
  select r.id, r.staff_contact_requested
  from public.campus_reports r
  join public.campus_account_scope() s on s.campus = r.campus
  where s.account_role = 'student' and r.created_by = (select auth.uid())
    and r.kind = 'found' and r.status = 'awaiting_deposit';
$$;
revoke all on function public.campus_my_found_handoffs() from public, anon, authenticated;
grant execute on function public.campus_my_found_handoffs() to authenticated;

commit;
