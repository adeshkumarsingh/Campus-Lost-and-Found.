begin;

insert into public.campus_email_domains (domain)
values ('lpu.in')
on conflict (domain) do nothing;

insert into public.campus_groups (slug, name)
values ('lpu', 'Lovely Professional University')
on conflict (slug) do nothing;

insert into public.campus_group_domains (domain, campus)
values ('lpu.in', 'lpu')
on conflict (domain) do nothing;

commit;
