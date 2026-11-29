begin;

create table if not exists public.campus_email_domains (
  domain text primary key
    check (domain = lower(domain) and domain ~ '^[a-z0-9][a-z0-9.-]*[.][a-z]{2,}$')
);
insert into public.campus_email_domains (domain)
values ('name.university.in')
on conflict (domain) do nothing;

alter table public.campus_email_domains enable row level security;
revoke all on public.campus_email_domains from public, anon, authenticated;
grant select on public.campus_email_domains to anon, authenticated;
drop policy if exists campus_email_domains_read on public.campus_email_domains;
create policy campus_email_domains_read on public.campus_email_domains
  for select to anon, authenticated using (true);

create or replace function public.campus_is_university_email(email_address text)
returns boolean
language sql
stable
set search_path = ''
as $$
  select exists (
    select 1 from public.campus_email_domains d
    where d.domain = split_part(lower(btrim(email_address)), '@', 2)
  );
$$;
revoke all on function public.campus_is_university_email(text) from public, anon, authenticated;

create or replace function public.campus_check_profile_email()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  account_email text;
begin
  if new.role = 'security_official' or (new.role = 'student' and new.mobile is not null) then
    select email into account_email from auth.users where id = new.user_id;
    if not public.campus_is_university_email(account_email) then
      raise exception 'CampusFind requires an approved university email for this role';
    end if;
  end if;
  return new;
end;
$$;
revoke all on function public.campus_check_profile_email() from public, anon, authenticated;

drop trigger if exists campus_profile_email_before_write on public.campus_profiles;
create trigger campus_profile_email_before_write
  before insert or update of user_id, role, mobile on public.campus_profiles
  for each row execute function public.campus_check_profile_email();

create or replace function public.campus_current_university_email()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from auth.users u
    where u.id = (select auth.uid())
      and u.email_confirmed_at is not null
      and public.campus_is_university_email(u.email)
  );
$$;
revoke all on function public.campus_current_university_email() from public, anon, authenticated;
grant execute on function public.campus_current_university_email() to authenticated;

drop policy if exists campus_profile_read_own on public.campus_profiles;
create policy campus_profile_read_own on public.campus_profiles
  for select to authenticated using (
    (select auth.uid()) = user_id
    and (
      role in ('main_admin', 'appointed_admin')
      or (select public.campus_current_university_email())
    )
  );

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
    and u.email_confirmed_at is not null
    and public.campus_is_university_email(u.email)
    and ((identifier_type = 'mobile' and p.mobile = identifier)
      or (identifier_type = 'registration' and p.registration_number = identifier));
$$;
revoke all on function public.campus_student_email(text, text) from public, anon, authenticated;
grant execute on function public.campus_student_email(text, text) to service_role;

commit;
