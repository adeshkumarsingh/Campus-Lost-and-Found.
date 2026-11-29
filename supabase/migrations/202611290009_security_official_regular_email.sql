begin;

create or replace function public.campus_check_profile_email()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  account_email text;
begin
  if new.role = 'student' and new.mobile is not null then
    select email into account_email from auth.users where id = new.user_id;
    if not public.campus_is_university_email(account_email) then
      raise exception 'CampusFind requires an approved university email for students';
    end if;
  end if;
  return new;
end;
$$;
revoke all on function public.campus_check_profile_email() from public, anon, authenticated;

drop policy if exists campus_profile_read_own on public.campus_profiles;
create policy campus_profile_read_own on public.campus_profiles
  for select to authenticated using (
    (select auth.uid()) = user_id
    and (
      role in ('main_admin','appointed_admin','security_official')
      or (select public.campus_current_university_email())
    )
  );

create or replace function public.campus_account_scope()
returns table (campus text, campus_name text, account_role text)
language sql stable security definer set search_path = ''
as $$
  select g.slug, g.name, p.role
  from public.campus_profiles p
  join auth.users u on u.id = p.user_id
  left join public.campus_group_domains d on d.domain = split_part(lower(u.email), '@', 2)
  left join public.campus_staff_groups s on s.user_id = p.user_id
  join public.campus_groups g on g.slug = case
    when p.role = 'student' then d.campus
    when p.role = 'security_official' then coalesce(s.campus, d.campus)
    when p.role in ('main_admin', 'appointed_admin') then s.campus
  end
  where p.user_id = (select auth.uid()) and u.email_confirmed_at is not null
    and (p.role <> 'student' or (p.mobile is not null and p.registration_number is not null));
$$;
revoke all on function public.campus_account_scope() from public, anon, authenticated;
grant execute on function public.campus_account_scope() to authenticated;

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
    and (p.role in ('main_admin', 'appointed_admin', 'security_official')
      or (public.campus_current_university_email()
        and (p.role = 'student' and p.registration_number is not null)))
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
