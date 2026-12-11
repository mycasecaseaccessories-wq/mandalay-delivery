-- Reliable current-holder projection and trusted server recording time.
begin;

create or replace function private.stamp_parcel_custody_event()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if (select auth.uid()) is not null then
    new.actor_user_id := (select auth.uid());
  end if;
  new.recorded_at := clock_timestamp();
  return new;
end;
$$;

drop trigger if exists parcel_custody_events_stamp on public.parcel_custody_events;
create trigger parcel_custody_events_stamp
before insert on public.parcel_custody_events
for each row execute function private.stamp_parcel_custody_event();

create or replace view public.parcel_current_custody
with (security_invoker = true)
as
select distinct on (e.business_id,e.order_id)
  e.business_id,
  e.order_id,
  e.event_type as latest_custody_event,
  e.to_holder_type as current_holder_type,
  e.to_holder_id as current_holder_id,
  e.actor_user_id as last_confirmed_by,
  e.occurred_at as last_handover_at,
  e.recorded_at as last_recorded_at
from public.parcel_custody_events e
where e.to_holder_type is not null
order by e.business_id,e.order_id,e.recorded_at desc,e.id desc;

revoke all on public.parcel_current_custody from anon;
grant select on public.parcel_current_custody to authenticated;

commit;