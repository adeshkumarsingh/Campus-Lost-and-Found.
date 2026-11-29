begin;

create table if not exists public.campus_profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  mobile text unique check (mobile ~ '^[0-9]{10,15}$'),
  registration_number text unique check (registration_number ~ '^[A-Z0-9][A-Z0-9/_-]{1,39}$'),
  role text not null default 'student'
    check (role in ('student', 'main_admin', 'appointed_admin', 'security_official'))
);

alter table public.campus_profiles enable row level security;
revoke all on public.campus_profiles from public, anon, authenticated;
grant select on public.campus_profiles to authenticated;
drop policy if exists campus_profile_read_own on public.campus_profiles;
create policy campus_profile_read_own on public.campus_profiles
  for select to authenticated using ((select auth.uid()) = user_id);

create or replace function public.campus_create_profile()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  user_mobile text;
  user_registration text;
begin
  if new.raw_user_meta_data->>'campus_student' = 'true' then
    user_mobile := regexp_replace(coalesce(new.raw_user_meta_data->>'mobile', ''), '[^0-9]', '', 'g');
    user_registration := upper(btrim(coalesce(new.raw_user_meta_data->>'registration_number', '')));
    if user_mobile !~ '^[0-9]{10,15}$'
       or user_registration !~ '^[A-Z0-9][A-Z0-9/_-]{1,39}$' then
      raise exception 'Invalid CampusFind student details';
    end if;
  end if;
  insert into public.campus_profiles (user_id, mobile, registration_number)
    values (new.id, user_mobile, user_registration);
  return new;
end;
$$;
revoke all on function public.campus_create_profile() from public, anon, authenticated;

drop trigger if exists campus_profile_after_signup on auth.users;
create trigger campus_profile_after_signup
  after insert on auth.users for each row execute function public.campus_create_profile();

insert into public.campus_profiles (user_id)
select id from auth.users on conflict (user_id) do nothing;

create or replace function public.campus_student_email(identifier text, identifier_type text)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select u.email::text
  from public.campus_profiles p
  join auth.users u on u.id = p.user_id
  where p.role = 'student'
    and ((identifier_type = 'mobile' and p.mobile = identifier)
      or (identifier_type = 'registration' and p.registration_number = identifier));
$$;
revoke all on function public.campus_student_email(text, text) from public, anon, authenticated;
grant execute on function public.campus_student_email(text, text) to service_role;

commit;
