begin;

alter table public.campus_claims
  add column if not exists lost_report_id uuid references public.campus_reports(id);

create unique index if not exists campus_one_active_linked_claim
  on public.campus_claims(lost_report_id)
  where lost_report_id is not null and status in ('under_review','ready_for_pickup');

create or replace function public.campus_claim_item_with_report(item_id uuid, proof text, lost_id uuid)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare saved_claim uuid;
begin
  -- The existing claim routine locks the found report first and checks campus and ownership.
  saved_claim := public.campus_claim_item(item_id, proof);
  if lost_id is not null then
    perform r.id from public.campus_reports r
    join public.campus_account_scope() s on s.campus = r.campus
    where r.id = lost_id and r.created_by = (select auth.uid()) and s.account_role = 'student'
      and r.kind = 'lost' and r.status = 'open'
    for update of r;
    if not found then raise exception 'Choose one of your open lost reports from this university'; end if;
    update public.campus_claims set lost_report_id = lost_id where id = saved_claim;
  end if;
  return saved_claim;
exception
  when unique_violation then raise exception 'There is already an active claim for this item or linked lost report';
end;
$$;
revoke all on function public.campus_claim_item_with_report(uuid,text,uuid) from public, anon, authenticated;
grant execute on function public.campus_claim_item_with_report(uuid,text,uuid) to authenticated;

create or replace function public.campus_close_linked_lost_report()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.status = 'returned' and old.status is distinct from new.status and new.lost_report_id is not null then
    update public.campus_reports lost set status = 'returned'
    from public.campus_reports found_item
    where found_item.id = new.report_id and lost.id = new.lost_report_id
      and lost.campus = found_item.campus and lost.created_by = new.claimant
      and lost.kind = 'lost' and lost.status = 'open';
  end if;
  return new;
end;
$$;
revoke all on function public.campus_close_linked_lost_report() from public, anon, authenticated;
drop trigger if exists campus_close_linked_lost_report on public.campus_claims;
create trigger campus_close_linked_lost_report
  after update of status on public.campus_claims for each row
  execute function public.campus_close_linked_lost_report();

commit;
