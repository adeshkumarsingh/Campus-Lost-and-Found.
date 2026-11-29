begin;

create or replace function public.campus_change_my_mobile(new_mobile text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  current_user_id uuid := auth.uid();
  normalized text := regexp_replace(btrim(coalesce(new_mobile, '')), '[[:space:]()+-]', '', 'g');
  updated_mobile text;
begin
  if current_user_id is null then
    raise exception 'Sign in before editing your profile' using errcode = '42501';
  end if;
  if length(coalesce(new_mobile, '')) > 40 or normalized !~ '^[0-9]{10,15}$' then
    raise exception 'Enter a valid mobile number with 10 to 15 digits' using errcode = '22023';
  end if;

  update public.campus_profiles as p
  set mobile = normalized
  from auth.users as u
  where p.user_id = current_user_id and u.id = current_user_id
    and u.email_confirmed_at is not null
    and (p.role in ('main_admin', 'appointed_admin')
      or (public.campus_current_university_email()
        and (p.role = 'security_official' or p.registration_number is not null)))
  returning p.mobile into updated_mobile;

  if not found then
    raise exception 'Your verified profile is unavailable' using errcode = '42501';
  end if;
  return updated_mobile;
exception
  when unique_violation then
    raise exception 'That mobile number is already associated with an account' using errcode = '23505';
end;
$$;

revoke all on function public.campus_change_my_mobile(text) from public, anon, authenticated;
grant execute on function public.campus_change_my_mobile(text) to authenticated;

commit;
