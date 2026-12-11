-- Least-privilege operator, merchant, rider and sorting access foundation.
begin;

-- Idempotent policy reset so this migration can be replayed safely.
drop policy if exists rider_profiles_operator_manage on public.rider_profiles;
drop policy if exists rider_profiles_self_read on public.rider_profiles;
drop policy if exists merchant_accounts_operator_manage on public.merchant_accounts;
drop policy if exists merchant_accounts_self_read on public.merchant_accounts;
drop policy if exists merchant_users_operator_manage on public.merchant_users;
drop policy if exists merchant_users_self_read on public.merchant_users;
drop policy if exists merchant_pickup_requests_operator_manage on public.merchant_pickup_requests;
drop policy if exists merchant_pickup_requests_merchant_read on public.merchant_pickup_requests;
drop policy if exists merchant_pickup_requests_merchant_create on public.merchant_pickup_requests;
drop policy if exists pickup_manifests_operator_manage on public.pickup_manifests;
drop policy if exists pickup_manifests_assigned_rider_read on public.pickup_manifests;
drop policy if exists pickup_manifest_stops_operator_manage on public.pickup_manifest_stops;
drop policy if exists pickup_manifest_stops_assigned_rider_read on public.pickup_manifest_stops;
drop policy if exists pickup_manifest_items_operator_manage on public.pickup_manifest_items;
drop policy if exists pickup_manifest_items_assigned_rider_read on public.pickup_manifest_items;
drop policy if exists pickup_discrepancies_operator_manage on public.pickup_discrepancies;
drop policy if exists pickup_discrepancies_assigned_rider_read on public.pickup_discrepancies;
drop policy if exists pickup_discrepancies_assigned_rider_report on public.pickup_discrepancies;
drop policy if exists delivery_orders_operator_manage on public.delivery_orders;
drop policy if exists delivery_orders_merchant_read on public.delivery_orders;
drop policy if exists delivery_orders_merchant_create on public.delivery_orders;
drop policy if exists delivery_orders_assigned_rider_read on public.delivery_orders;
drop policy if exists delivery_orders_sorting_read on public.delivery_orders;
drop policy if exists delivery_routes_operator_manage on public.delivery_routes;
drop policy if exists delivery_routes_assigned_rider_read on public.delivery_routes;
drop policy if exists route_stops_operator_manage on public.route_stops;
drop policy if exists route_stops_assigned_rider_read on public.route_stops;
drop policy if exists route_assignments_operator_manage on public.route_order_assignments;
drop policy if exists route_assignments_assigned_rider_read on public.route_order_assignments;
drop policy if exists parcel_custody_events_operator_read on public.parcel_custody_events;
drop policy if exists parcel_custody_events_merchant_read on public.parcel_custody_events;
drop policy if exists parcel_custody_events_rider_read on public.parcel_custody_events;
drop policy if exists parcel_custody_events_sorting_read on public.parcel_custody_events;
drop policy if exists parcel_custody_events_operator_insert on public.parcel_custody_events;
drop policy if exists parcel_custody_events_assigned_rider_insert on public.parcel_custody_events;

alter table public.business_members drop constraint if exists business_members_role_check;
alter table public.business_members add constraint business_members_role_check
  check (role in ('owner','admin','dispatcher','rider','sorting_staff'));

create or replace function private.is_business_member(p_business_id uuid)
returns boolean
language sql
stable
set search_path = ''
as $$
  select exists (
    select 1 from public.business_members bm
    where bm.business_id = p_business_id
      and bm.user_id = (select auth.uid())
      and bm.role in ('owner','admin','dispatcher')
  );
$$;

create or replace function private.is_sorting_staff(p_business_id uuid)
returns boolean
language sql
stable
set search_path = ''
as $$
  select exists (
    select 1 from public.business_members bm
    where bm.business_id = p_business_id
      and bm.user_id = (select auth.uid())
      and bm.role = 'sorting_staff'
  );
$$;

alter table public.delivery_routes add column if not exists rider_profile_id uuid;

do $$
begin
  if not exists (select 1 from pg_constraint where conname='delivery_routes_id_business_unique' and conrelid='public.delivery_routes'::regclass) then
    alter table public.delivery_routes add constraint delivery_routes_id_business_unique unique (id,business_id);
  end if;
  if not exists (select 1 from pg_constraint where conname='delivery_routes_rider_business_fk' and conrelid='public.delivery_routes'::regclass) then
    alter table public.delivery_routes add constraint delivery_routes_rider_business_fk
      foreign key (rider_profile_id,business_id)
      references public.rider_profiles(id,business_id) on delete restrict;
  end if;
end $$;

create index if not exists delivery_routes_rider_status_idx
  on public.delivery_routes(rider_profile_id,route_status);

-- Rider identity: a rider can see their own profile only.
drop policy if exists rider_profiles_business_member_access on public.rider_profiles;
create policy rider_profiles_operator_manage on public.rider_profiles
  for all to authenticated
  using (private.is_business_member(business_id))
  with check (private.is_business_member(business_id));
create policy rider_profiles_self_read on public.rider_profiles
  for select to authenticated
  using (user_id = (select auth.uid()));

-- Merchant identity and shop-owned data.
drop policy if exists merchant_accounts_business_member_access on public.merchant_accounts;
create policy merchant_accounts_operator_manage on public.merchant_accounts
  for all to authenticated
  using (private.is_business_member(business_id))
  with check (private.is_business_member(business_id));
create policy merchant_accounts_self_read on public.merchant_accounts
  for select to authenticated
  using (exists (
    select 1 from public.merchant_users mu
    where mu.merchant_id = merchant_accounts.id
      and mu.user_id = (select auth.uid())
      and mu.status = 'active'
  ));

drop policy if exists merchant_users_business_member_access on public.merchant_users;
create policy merchant_users_operator_manage on public.merchant_users
  for all to authenticated
  using (private.is_business_member(business_id))
  with check (private.is_business_member(business_id));
create policy merchant_users_self_read on public.merchant_users
  for select to authenticated
  using (user_id = (select auth.uid()));

drop policy if exists merchant_pickup_requests_business_member_access on public.merchant_pickup_requests;
create policy merchant_pickup_requests_operator_manage on public.merchant_pickup_requests
  for all to authenticated
  using (private.is_business_member(business_id))
  with check (private.is_business_member(business_id));
create policy merchant_pickup_requests_merchant_read on public.merchant_pickup_requests
  for select to authenticated
  using (exists (
    select 1 from public.merchant_users mu
    where mu.merchant_id = merchant_pickup_requests.merchant_id
      and mu.user_id = (select auth.uid())
      and mu.status = 'active'
  ));
create policy merchant_pickup_requests_merchant_create on public.merchant_pickup_requests
  for insert to authenticated
  with check (
    exists (
      select 1 from public.merchant_users mu
      where mu.merchant_id = merchant_pickup_requests.merchant_id
        and mu.business_id = merchant_pickup_requests.business_id
        and mu.user_id = (select auth.uid())
        and mu.status = 'active'
    )
  );

-- A rider can only see the manifest assigned to their own rider profile.
drop policy if exists pickup_manifests_business_member_access on public.pickup_manifests;
create policy pickup_manifests_operator_manage on public.pickup_manifests
  for all to authenticated
  using (private.is_business_member(business_id))
  with check (private.is_business_member(business_id));
create policy pickup_manifests_assigned_rider_read on public.pickup_manifests
  for select to authenticated
  using (exists (
    select 1 from public.rider_profiles rp
    where rp.id = pickup_manifests.rider_profile_id
      and rp.business_id = pickup_manifests.business_id
      and rp.user_id = (select auth.uid())
      and rp.status = 'active'
  ));

drop policy if exists pickup_manifest_stops_business_member_access on public.pickup_manifest_stops;
create policy pickup_manifest_stops_operator_manage on public.pickup_manifest_stops
  for all to authenticated
  using (private.is_business_member(business_id))
  with check (private.is_business_member(business_id));
create policy pickup_manifest_stops_assigned_rider_read on public.pickup_manifest_stops
  for select to authenticated
  using (exists (
    select 1 from public.pickup_manifests pm
    join public.rider_profiles rp on rp.id = pm.rider_profile_id and rp.business_id = pm.business_id
    where pm.id = pickup_manifest_stops.manifest_id
      and pm.business_id = pickup_manifest_stops.business_id
      and rp.user_id = (select auth.uid())
      and rp.status = 'active'
  ));

drop policy if exists pickup_manifest_items_business_member_access on public.pickup_manifest_items;
create policy pickup_manifest_items_operator_manage on public.pickup_manifest_items
  for all to authenticated
  using (private.is_business_member(business_id))
  with check (private.is_business_member(business_id));
create policy pickup_manifest_items_assigned_rider_read on public.pickup_manifest_items
  for select to authenticated
  using (exists (
    select 1 from public.pickup_manifests pm
    join public.rider_profiles rp on rp.id = pm.rider_profile_id and rp.business_id = pm.business_id
    where pm.id = pickup_manifest_items.manifest_id
      and pm.business_id = pickup_manifest_items.business_id
      and rp.user_id = (select auth.uid())
      and rp.status = 'active'
  ));

drop policy if exists pickup_discrepancies_business_member_access on public.pickup_discrepancies;
create policy pickup_discrepancies_operator_manage on public.pickup_discrepancies
  for all to authenticated
  using (private.is_business_member(business_id))
  with check (private.is_business_member(business_id));
create policy pickup_discrepancies_assigned_rider_read on public.pickup_discrepancies
  for select to authenticated
  using (exists (
    select 1 from public.pickup_manifests pm
    join public.rider_profiles rp on rp.id = pm.rider_profile_id and rp.business_id = pm.business_id
    where pm.id = pickup_discrepancies.manifest_id
      and pm.business_id = pickup_discrepancies.business_id
      and rp.user_id = (select auth.uid())
      and rp.status = 'active'
  ));
create policy pickup_discrepancies_assigned_rider_report on public.pickup_discrepancies
  for insert to authenticated
  with check (
    reported_by = (select auth.uid())
    and exists (
      select 1 from public.pickup_manifests pm
      join public.rider_profiles rp on rp.id = pm.rider_profile_id and rp.business_id = pm.business_id
      where pm.id = pickup_discrepancies.manifest_id
        and pm.business_id = pickup_discrepancies.business_id
        and rp.user_id = (select auth.uid())
        and rp.status = 'active'
    )
  );

-- Orders: operator full control; merchants create/read their own; riders read only assigned parcels.
drop policy if exists "business members manage orders" on public.delivery_orders;
create policy delivery_orders_operator_manage on public.delivery_orders
  for all to authenticated
  using (private.is_business_member(business_id))
  with check (private.is_business_member(business_id));
create policy delivery_orders_merchant_read on public.delivery_orders
  for select to authenticated
  using (merchant_id is not null and exists (
    select 1 from public.merchant_users mu
    where mu.merchant_id = delivery_orders.merchant_id
      and mu.business_id = delivery_orders.business_id
      and mu.user_id = (select auth.uid())
      and mu.status = 'active'
  ));
create policy delivery_orders_merchant_create on public.delivery_orders
  for insert to authenticated
  with check (merchant_id is not null and exists (
    select 1 from public.merchant_users mu
    where mu.merchant_id = delivery_orders.merchant_id
      and mu.business_id = delivery_orders.business_id
      and mu.user_id = (select auth.uid())
      and mu.status = 'active'
  ));
create policy delivery_orders_assigned_rider_read on public.delivery_orders
  for select to authenticated
  using (
    exists (
      select 1 from public.route_order_assignments roa
      join public.delivery_routes dr on dr.id = roa.route_id and dr.business_id = roa.business_id
      join public.rider_profiles rp on rp.id = dr.rider_profile_id and rp.business_id = dr.business_id
      where roa.order_id = delivery_orders.id
        and roa.business_id = delivery_orders.business_id
        and rp.user_id = (select auth.uid())
        and rp.status = 'active'
    )
    or exists (
      select 1 from public.pickup_manifest_items pmi
      join public.pickup_manifests pm on pm.id = pmi.manifest_id and pm.business_id = pmi.business_id
      join public.rider_profiles rp on rp.id = pm.rider_profile_id and rp.business_id = pm.business_id
      where pmi.order_id = delivery_orders.id
        and pmi.business_id = delivery_orders.business_id
        and rp.user_id = (select auth.uid())
        and rp.status = 'active'
    )
  );

-- Delivery route and stop visibility is restricted to the assigned rider.
drop policy if exists "business members manage routes" on public.delivery_routes;
create policy delivery_routes_operator_manage on public.delivery_routes
  for all to authenticated
  using (private.is_business_member(business_id))
  with check (private.is_business_member(business_id));
create policy delivery_routes_assigned_rider_read on public.delivery_routes
  for select to authenticated
  using (exists (
    select 1 from public.rider_profiles rp
    where rp.id = delivery_routes.rider_profile_id
      and rp.business_id = delivery_routes.business_id
      and rp.user_id = (select auth.uid())
      and rp.status = 'active'
  ));

drop policy if exists "business members manage route stops" on public.route_stops;
create policy route_stops_operator_manage on public.route_stops
  for all to authenticated
  using (private.is_business_member(business_id))
  with check (private.is_business_member(business_id));
create policy route_stops_assigned_rider_read on public.route_stops
  for select to authenticated
  using (exists (
    select 1 from public.delivery_routes dr
    join public.rider_profiles rp on rp.id = dr.rider_profile_id and rp.business_id = dr.business_id
    where dr.id = route_stops.route_id
      and dr.business_id = route_stops.business_id
      and rp.user_id = (select auth.uid())
      and rp.status = 'active'
  ));

drop policy if exists "business members manage route assignments" on public.route_order_assignments;
create policy route_assignments_operator_manage on public.route_order_assignments
  for all to authenticated
  using (private.is_business_member(business_id))
  with check (private.is_business_member(business_id));
create policy route_assignments_assigned_rider_read on public.route_order_assignments
  for select to authenticated
  using (exists (
    select 1 from public.delivery_routes dr
    join public.rider_profiles rp on rp.id = dr.rider_profile_id and rp.business_id = dr.business_id
    where dr.id = route_order_assignments.route_id
      and dr.business_id = route_order_assignments.business_id
      and rp.user_id = (select auth.uid())
      and rp.status = 'active'
  ));

-- Custody journal: operators read/write, merchants read their own parcels,
-- and assigned riders read/write only the parcels in their manifests/routes.
drop policy if exists parcel_custody_events_business_read on public.parcel_custody_events;
create policy parcel_custody_events_operator_read on public.parcel_custody_events
  for select to authenticated using (private.is_business_member(business_id));
create policy parcel_custody_events_merchant_read on public.parcel_custody_events
  for select to authenticated using (exists (
    select 1 from public.delivery_orders o
    join public.merchant_users mu on mu.merchant_id = o.merchant_id and mu.business_id = o.business_id
    where o.id = parcel_custody_events.order_id
      and o.business_id = parcel_custody_events.business_id
      and mu.user_id = (select auth.uid())
      and mu.status = 'active'
  ));
create policy parcel_custody_events_rider_read on public.parcel_custody_events
  for select to authenticated using (
    exists (
      select 1 from public.pickup_manifest_items pmi
      join public.pickup_manifests pm on pm.id = pmi.manifest_id and pm.business_id = pmi.business_id
      join public.rider_profiles rp on rp.id = pm.rider_profile_id and rp.business_id = pm.business_id
      where pmi.order_id = parcel_custody_events.order_id
        and pmi.business_id = parcel_custody_events.business_id
        and rp.user_id = (select auth.uid())
        and rp.status = 'active'
    )
    or exists (
      select 1 from public.route_order_assignments roa
      join public.delivery_routes dr on dr.id = roa.route_id and dr.business_id = roa.business_id
      join public.rider_profiles rp on rp.id = dr.rider_profile_id and rp.business_id = dr.business_id
      where roa.order_id = parcel_custody_events.order_id
        and roa.business_id = parcel_custody_events.business_id
        and rp.user_id = (select auth.uid())
        and rp.status = 'active'
    )
  );

drop policy if exists parcel_custody_events_actor_insert on public.parcel_custody_events;
create policy parcel_custody_events_operator_insert on public.parcel_custody_events
  for insert to authenticated
  with check (
    actor_user_id = (select auth.uid())
    and private.is_business_member(business_id)
    and exists (select 1 from public.delivery_orders o
      where o.id = parcel_custody_events.order_id and o.business_id = parcel_custody_events.business_id)
  );
create policy parcel_custody_events_assigned_rider_insert on public.parcel_custody_events
  for insert to authenticated
  with check (
    actor_user_id = (select auth.uid())
    and actor_role = 'rider'
    and event_type in ('pickup_accepted','rider_accepted','out_for_delivery','delivered','delivery_failed','returned_to_sorting','custody_disputed')
    and (
      exists (
        select 1 from public.pickup_manifest_items pmi
        join public.pickup_manifests pm on pm.id = pmi.manifest_id and pm.business_id = pmi.business_id
        join public.rider_profiles rp on rp.id = pm.rider_profile_id and rp.business_id = pm.business_id
        where pmi.order_id = parcel_custody_events.order_id
          and pmi.business_id = parcel_custody_events.business_id
          and rp.user_id = (select auth.uid())
          and rp.status = 'active'
      )
      or exists (
        select 1 from public.route_order_assignments roa
        join public.delivery_routes dr on dr.id = roa.route_id and dr.business_id = roa.business_id
        join public.rider_profiles rp on rp.id = dr.rider_profile_id and rp.business_id = dr.business_id
        where roa.order_id = parcel_custody_events.order_id
          and roa.business_id = parcel_custody_events.business_id
          and rp.user_id = (select auth.uid())
          and rp.status = 'active'
      )
    )
  );

-- Sorting staff can inspect parcels and use packing workspace, but cannot edit
-- orders, rider assignments or merchant financial data.
create policy delivery_orders_sorting_read on public.delivery_orders
  for select to authenticated using (private.is_sorting_staff(business_id));
create policy parcel_custody_events_sorting_read on public.parcel_custody_events
  for select to authenticated using (private.is_sorting_staff(business_id));

commit;