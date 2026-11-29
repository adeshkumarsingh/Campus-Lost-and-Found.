begin;

-- Found photos are visible to verified campus accounts during Security Office custody.
-- Found document and ID card photos stay private.

create or replace function public.campus_list_reports(requested_kind text)
returns table (id uuid, title text, category text, location text, incident_date date, description text, photo_path text)
language sql stable security definer set search_path = ''
as $$
  select r.id, r.title,
    case when r.kind = 'found' then r.category end,
    case when r.kind = 'found' then r.location end,
    case when r.kind = 'found' then r.incident_date end,
    case when r.kind = 'found' then r.description end,
    case when r.kind = 'lost' or r.category not in ('Documents', 'ID cards')
         then r.photo_path end
  from public.campus_reports r join public.campus_account_scope() s on s.campus = r.campus
  where r.kind = requested_kind
    and ((r.kind = 'lost' and r.status = 'open') or (r.kind = 'found' and r.status = 'in_custody'))
  order by r.created_at desc limit 200;
$$;

create or replace function public.campus_search_reports(
  requested_kind text, keyword text, category_filter text, location_filter text,
  from_date date, requested_offset integer, requested_limit integer
)
returns table (id uuid, title text, category text, location text, incident_date date, description text, photo_path text)
language sql stable security definer set search_path = ''
as $$
  select r.id, r.title,
    case when r.kind = 'found' then r.category end,
    case when r.kind = 'found' then r.location end,
    case when r.kind = 'found' then r.incident_date end,
    case when r.kind = 'found' then r.description end,
    case when r.kind = 'lost' or r.category not in ('Documents', 'ID cards')
         then r.photo_path end
  from public.campus_reports r join public.campus_account_scope() s on s.campus = r.campus
  where r.kind = requested_kind
    and ((r.kind = 'lost' and r.status = 'open') or (r.kind = 'found' and r.status = 'in_custody'))
    and (nullif(btrim(keyword), '') is null or strpos(
      lower(case when r.kind = 'found' then concat_ws(' ', r.title, r.description) else r.title end),
      lower(btrim(keyword))
    ) > 0)
    and (r.kind = 'lost' or (
      (nullif(btrim(category_filter), '') is null or r.category = category_filter)
      and (nullif(btrim(location_filter), '') is null or strpos(lower(r.location), lower(btrim(location_filter))) > 0)
      and (from_date is null or r.incident_date >= from_date)
    ))
  order by r.created_at desc, r.id desc
  limit least(51, greatest(1, coalesce(requested_limit, 25)))
  offset greatest(0, coalesce(requested_offset, 0));
$$;

create or replace function public.campus_can_read_photo(photo_name text)
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.campus_reports r join public.campus_account_scope() s on s.campus = r.campus
    where r.photo_path = photo_name and (
      r.created_by = (select auth.uid())
      or (r.kind = 'lost' and r.status = 'open')
      or (r.kind = 'found' and r.status = 'in_custody'
          and r.category not in ('Documents', 'ID cards'))
    )
  );
$$;

commit;
