-- Phase 1A: transactional pickup scan + merchant confirmation.
-- A parcel changes custody only after BOTH the assigned rider has scanned it
-- and an active user of the owning merchant has confirmed the handover.
-- Internal SECURITY DEFINER routines validate auth.uid() and all assignments;
-- public RPC wrappers remain SECURITY INVOKER.

begin;

create table if not exists public.parcel_handover_confirmations (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null,
  manifest_id uuid not null,
  manifest_stop_id uuid not null,
  order_id uuid not null,
  handover_stage text not null default 'merchant_to_pickup_rider'
    check (handover_stage = 'merchant_to_pickup_rider'),
  rider_profile_id uuid not null,
  rider_scanned_by uuid references auth.users(id) on delete restrict,
  rider_scanned_at timestamptz,
  scan_method text not null default 'qr'
    check (scan_method in ('qr','barcode','manual')),
  scan_latitude double precision,
  scan_longitude double precision,
  shop_confirmed_by uuid references auth.users(id) on delete restrict,
  shop_confirmed_at timestamptz,
  shop_approved boolean,
  shop_note text,
  status text not null default 'awaiting_both'
    check (status in ('awaiting_both','awaiting_shop_confirmation','awaiting_rider_scan','confirmed','rejected')),
  scan_idempotency_key text,
  shop_idempotency_key text,
  custody_event_id uuid references public.parcel_custody_events(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key (manifest_id,business_id)
    references public.pickup_manifests(id,business_id) on delete restrict,
  foreign key (manifest_stop_id,manifest_id,business_id)
    references public.pickup_manifest_stops(id,manifest_id,business_id) on delete restrict,
  foreign key (order_id,business_id)
    references public.delivery_orders(id,business_id) on delete restrict,
  foreign key (rider_profile_id,business_id)
    references public.rider_profiles(id,business_id) on delete restrict,
  unique (business_id,manifest_id,order_id),
  unique (business_id,scan_idempotency_key),
  unique (business_id,shop_idempotency_key),
  check ((scan_latitude is null and scan_longitude is null)
      or (scan_latitude between -90 and 90 and scan_longitude between -180 and 180)),
  check ((shop_approved is null) or (shop_confirmed_by is not null and shop_confirmed_at is not null)),
  check ((rider_scanned_by is null) = (rider_scanned_at is null))
);

create index if not exists parcel_handover_status_idx
  on public.parcel_handover_confirmations(business_id,status,created_at desc);
create index if not exists parcel_handover_rider_idx
  on public.parcel_handover_confirmations(rider_profile_id,status,created_at desc);

alter table public.parcel_handover_confirmations enable row level security;
revoke all on public.parcel_handover_confirmations from anon;
revoke insert, update, delete on public.parcel_handover_confirmations from authenticated;
grant select on public.parcel_handover_confirmations to authenticated;

drop policy if exists parcel_handover_operator_read on public.parcel_handover_confirmations;
create policy parcel_handover_operator_read
on public.parcel_handover_confirmations for select to authenticated
using (private.is_business_member(business_id));

drop policy if exists parcel_handover_merchant_read on public.parcel_handover_confirmations;
create policy parcel_handover_merchant_read
on public.parcel_handover_confirmations for select to authenticated
using (exists (
  select 1
  from public.delivery_orders o
  join public.merchant_users mu
    on mu.merchant_id=o.merchant_id and mu.business_id=o.business_id
  where o.id=parcel_handover_confirmations.order_id
    and o.business_id=parcel_handover_confirmations.business_id
    and mu.user_id=(select auth.uid())
    and mu.status='active'
));

drop policy if exists parcel_handover_rider_read on public.parcel_handover_confirmations;
create policy parcel_handover_rider_read
on public.parcel_handover_confirmations for select to authenticated
using (exists (
  select 1 from public.rider_profiles rp
  where rp.id=parcel_handover_confirmations.rider_profile_id
    and rp.business_id=parcel_handover_confirmations.business_id
    and rp.user_id=(select auth.uid())
    and rp.status='active'
));

-- Resolve the caller's role from trusted membership tables, never from client input.
create or replace function private.phase1_actor_role(
  p_business_id uuid,
  p_merchant_id uuid
)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_role text;
begin
  if v_uid is null then
    return null;
  end if;

  select case mu.role
    when 'owner' then 'merchant_owner'
    when 'manager' then 'merchant_manager'
    when 'staff' then 'merchant_staff'
  end
  into v_role
  from public.merchant_users mu
  join public.merchant_accounts ma
    on ma.id=mu.merchant_id and ma.business_id=mu.business_id
  where mu.business_id=p_business_id
    and mu.merchant_id=p_merchant_id
    and mu.user_id=v_uid
    and mu.status='active'
    and ma.status='active'
  limit 1;

  if v_role is not null then
    return v_role;
  end if;

  if exists (
    select 1 from public.rider_profiles rp
    where rp.business_id=p_business_id
      and rp.user_id=v_uid
      and rp.status='active'
  ) then
    return 'rider';
  end if;

  select bm.role into v_role
  from public.business_members bm
  where bm.business_id=p_business_id
    and bm.user_id=v_uid
    and bm.role in ('owner','admin','dispatcher','sorting_staff')
  limit 1;

  return v_role;
end;
$$;

-- Finalize exactly once after both sides have confirmed.
create or replace function private.finalize_pickup_handover(p_confirmation_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_h public.parcel_handover_confirmations%rowtype;
  v_order public.delivery_orders%rowtype;
  v_actor_role text;
  v_event_id uuid;
  v_event_key text;
begin
  select * into v_h
  from public.parcel_handover_confirmations
  where id=p_confirmation_id
  for update;

  if not found then
    raise exception 'Handover confirmation not found';
  end if;

  if v_h.status='confirmed' then
    return jsonb_build_object(
      'status','confirmed',
      'handover_id',v_h.id,
      'custody_event_id',v_h.custody_event_id,
      'idempotent',true
    );
  end if;

  if v_h.status='rejected' then
    return jsonb_build_object('status','rejected','handover_id',v_h.id);
  end if;

  if v_h.rider_scanned_by is null or v_h.shop_confirmed_by is null
     or v_h.shop_approved is distinct from true then
    update public.parcel_handover_confirmations
    set status=case
      when shop_confirmed_by is null and rider_scanned_by is null then 'awaiting_both'
      when shop_confirmed_by is null then 'awaiting_shop_confirmation'
      else 'awaiting_rider_scan'
    end,
    updated_at=clock_timestamp()
    where id=p_confirmation_id
    returning * into v_h;

    return jsonb_build_object(
      'status',v_h.status,
      'handover_id',v_h.id,
      'rider_scanned',v_h.rider_scanned_by is not null,
      'shop_confirmed',v_h.shop_confirmed_by is not null
    );
  end if;

  select * into v_order
  from public.delivery_orders
  where id=v_h.order_id and business_id=v_h.business_id
  for update;

  if not found or v_order.merchant_id is null then
    raise exception 'Parcel is not linked to an active merchant';
  end if;

  if v_order.order_status not in ('pending','pickup_assigned','picked_up') then
    raise exception 'Parcel status does not allow pickup handover: %',v_order.order_status;
  end if;

  v_actor_role := private.phase1_actor_role(v_h.business_id,v_order.merchant_id);
  if v_actor_role is null then
    raise exception 'Authenticated actor has no active role for this handover';
  end if;

  v_event_key := 'pickup-handover:' || v_h.id::text;

  select e.id into v_event_id
  from public.parcel_custody_events e
  where e.business_id=v_h.business_id
    and e.idempotency_key=v_event_key
    and e.order_id=v_h.order_id
  limit 1;

  if v_event_id is null then
    if exists (
      select 1 from public.parcel_custody_events e
      where e.business_id=v_h.business_id
        and e.idempotency_key=v_event_key
        and e.order_id<>v_h.order_id
    ) then
      raise exception 'Internal idempotency key collision';
    end if;

    insert into public.parcel_custody_events (
      business_id,order_id,event_type,actor_user_id,actor_role,
      from_holder_type,from_holder_id,to_holder_type,to_holder_id,
      event_note,scan_method,latitude,longitude,idempotency_key,
      occurred_at,metadata
    ) values (
      v_h.business_id,v_h.order_id,'merchant_handover',(select auth.uid()),v_actor_role,
      'merchant',v_order.merchant_id,'rider',v_h.rider_profile_id,
      nullif(v_h.shop_note,''),v_h.scan_method,v_h.scan_latitude,v_h.scan_longitude,
      v_event_key,clock_timestamp(),
      jsonb_build_object(
        'handover_id',v_h.id,
        'manifest_id',v_h.manifest_id,
        'manifest_stop_id',v_h.manifest_stop_id,
        'rider_scanned_by',v_h.rider_scanned_by,
        'rider_scanned_at',v_h.rider_scanned_at,
        'shop_confirmed_by',v_h.shop_confirmed_by,
        'shop_confirmed_at',v_h.shop_confirmed_at
      )
    ) returning id into v_event_id;
  end if;

  update public.parcel_handover_confirmations
  set status='confirmed',
      custody_event_id=v_event_id,
      updated_at=clock_timestamp()
  where id=p_confirmation_id
  returning * into v_h;

  update public.delivery_orders
  set order_status='picked_up',
      pickup_confirmed_at=coalesce(pickup_confirmed_at,clock_timestamp()),
      updated_at=clock_timestamp()
  where id=v_h.order_id and business_id=v_h.business_id;

  update public.pickup_manifests
  set status='in_progress',
      started_at=coalesce(started_at,clock_timestamp()),
      scanned_parcel_count=(
        select count(*) from public.pickup_manifest_items i
        where i.manifest_id=v_h.manifest_id and i.scan_status='scanned'
      ),
      updated_at=clock_timestamp()
  where id=v_h.manifest_id and business_id=v_h.business_id;

  update public.pickup_manifest_stops
  set scanned_count=(
        select count(*) from public.pickup_manifest_items i
        where i.manifest_stop_id=v_h.manifest_stop_id and i.scan_status='scanned'
      ),
      status=case when status in ('pending','arrived') then 'scanning' else status end
  where id=v_h.manifest_stop_id and business_id=v_h.business_id;

  return jsonb_build_object(
    'status','confirmed',
    'handover_id',v_h.id,
    'custody_event_id',v_event_id,
    'current_holder_type','rider',
    'current_holder_id',v_h.rider_profile_id,
    'idempotent',false
  );
end;
$$;

create or replace function private.scan_pickup_parcel(
  p_manifest_id uuid,
  p_order_id uuid,
  p_idempotency_key text,
  p_scan_method text default 'qr',
  p_latitude double precision default null,
  p_longitude double precision default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_manifest public.pickup_manifests%rowtype;
  v_item public.pickup_manifest_items%rowtype;
  v_stop public.pickup_manifest_stops%rowtype;
  v_order public.delivery_orders%rowtype;
  v_rider public.rider_profiles%rowtype;
  v_h public.parcel_handover_confirmations%rowtype;
  v_result jsonb;
begin
  if v_uid is null then raise exception 'Authentication required'; end if;
  if p_idempotency_key is null or length(btrim(p_idempotency_key)) not between 8 and 128 then
    raise exception 'A valid idempotency key (8-128 chars) is required';
  end if;
  if p_scan_method is null or p_scan_method not in ('qr','barcode','manual') then
    raise exception 'Unsupported scan method';
  end if;
  if (p_latitude is null) <> (p_longitude is null)
     or (p_latitude is not null and (p_latitude not between -90 and 90 or p_longitude not between -180 and 180)) then
    raise exception 'Invalid GPS coordinates';
  end if;

  select * into v_manifest
  from public.pickup_manifests
  where id=p_manifest_id
  for update;
  if not found then raise exception 'Pickup manifest not found'; end if;

  select * into v_rider
  from public.rider_profiles
  where id=v_manifest.rider_profile_id
    and business_id=v_manifest.business_id
    and user_id=v_uid
    and status='active';
  if not found then raise exception 'Rider is not assigned to this manifest'; end if;

  if v_manifest.status not in ('assigned','in_progress') then
    raise exception 'Manifest is not open for pickup scanning';
  end if;

  select * into v_item
  from public.pickup_manifest_items
  where manifest_id=p_manifest_id
    and order_id=p_order_id
    and business_id=v_manifest.business_id
  for update;
  if not found then raise exception 'Parcel is not expected on this manifest'; end if;

  select * into v_stop
  from public.pickup_manifest_stops
  where id=v_item.manifest_stop_id
    and manifest_id=p_manifest_id
    and business_id=v_manifest.business_id
  for update;
  if not found then raise exception 'Manifest stop not found'; end if;

  select * into v_order
  from public.delivery_orders
  where id=p_order_id and business_id=v_manifest.business_id
  for update;
  if not found then raise exception 'Parcel not found in this business'; end if;

  if v_order.merchant_id is null or v_order.merchant_id<>v_stop.merchant_id then
    raise exception 'Parcel merchant does not match this manifest stop';
  end if;
  if not exists (
    select 1 from public.merchant_accounts ma
    where ma.id=v_order.merchant_id and ma.business_id=v_order.business_id and ma.status='active'
  ) then
    raise exception 'Merchant account is not active';
  end if;

  select * into v_h
  from public.parcel_handover_confirmations
  where business_id=v_manifest.business_id
    and scan_idempotency_key=p_idempotency_key
  for update;

  if found then
    if v_h.order_id<>p_order_id or v_h.manifest_id<>p_manifest_id or v_h.rider_scanned_by<>v_uid then
      raise exception 'Idempotency key was already used for a different operation';
    end if;
    return jsonb_build_object(
      'status',v_h.status,
      'handover_id',v_h.id,
      'custody_event_id',v_h.custody_event_id,
      'idempotent',true
    );
  end if;

  select * into v_h
  from public.parcel_handover_confirmations
  where business_id=v_manifest.business_id
    and manifest_id=p_manifest_id
    and order_id=p_order_id
  for update;

  if found and v_h.rider_scanned_by is not null then
    raise exception 'Parcel has already been scanned for this manifest';
  end if;

  if v_item.scan_status<>'expected' then
    raise exception 'Parcel scan status is not expected: %',v_item.scan_status;
  end if;

  update public.pickup_manifest_items
  set scan_status='scanned',scanned_by=v_uid,scanned_at=clock_timestamp()
  where id=v_item.id;

  if not found then raise exception 'Unable to record parcel scan'; end if;

  if v_h.id is null then
    insert into public.parcel_handover_confirmations (
      business_id,manifest_id,manifest_stop_id,order_id,rider_profile_id,
      rider_scanned_by,rider_scanned_at,scan_method,scan_latitude,scan_longitude,
      status,scan_idempotency_key
    ) values (
      v_manifest.business_id,p_manifest_id,v_stop.id,p_order_id,v_rider.id,
      v_uid,clock_timestamp(),p_scan_method,p_latitude,p_longitude,
      'awaiting_shop_confirmation',p_idempotency_key
    ) returning * into v_h;
  else
    update public.parcel_handover_confirmations
    set rider_scanned_by=v_uid,
        rider_scanned_at=clock_timestamp(),
        scan_method=p_scan_method,
        scan_latitude=p_latitude,
        scan_longitude=p_longitude,
        scan_idempotency_key=p_idempotency_key,
        status=case when shop_confirmed_by is not null then 'awaiting_rider_scan' else 'awaiting_shop_confirmation' end,
        updated_at=clock_timestamp()
    where id=v_h.id
    returning * into v_h;
  end if;

  update public.pickup_manifests
  set status='in_progress',
      started_at=coalesce(started_at,clock_timestamp()),
      scanned_parcel_count=(
        select count(*) from public.pickup_manifest_items i
        where i.manifest_id=p_manifest_id and i.scan_status='scanned'
      ),
      updated_at=clock_timestamp()
  where id=p_manifest_id;

  update public.pickup_manifest_stops
  set scanned_count=(
        select count(*) from public.pickup_manifest_items i
        where i.manifest_stop_id=v_stop.id and i.scan_status='scanned'
      ),
      status=case when status in ('pending','arrived') then 'scanning' else status end
  where id=v_stop.id;

  v_result := private.finalize_pickup_handover(v_h.id);
  return v_result || jsonb_build_object('idempotent',false);
end;
$$;

create or replace function private.confirm_shop_pickup_handover(
  p_manifest_id uuid,
  p_order_id uuid,
  p_idempotency_key text,
  p_confirmed boolean default true,
  p_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_manifest public.pickup_manifests%rowtype;
  v_item public.pickup_manifest_items%rowtype;
  v_stop public.pickup_manifest_stops%rowtype;
  v_order public.delivery_orders%rowtype;
  v_h public.parcel_handover_confirmations%rowtype;
  v_role text;
  v_result jsonb;
begin
  if v_uid is null then raise exception 'Authentication required'; end if;
  if p_idempotency_key is null or length(btrim(p_idempotency_key)) not between 8 and 128 then
    raise exception 'A valid idempotency key (8-128 chars) is required';
  end if;
  if not p_confirmed and nullif(btrim(p_note),'') is null then
    raise exception 'A rejection note is required';
  end if;

  select * into v_manifest
  from public.pickup_manifests
  where id=p_manifest_id
  for update;
  if not found then raise exception 'Pickup manifest not found'; end if;

  if v_manifest.status not in ('assigned','in_progress') then
    raise exception 'Manifest is not open for shop confirmation';
  end if;
  if not exists (
    select 1 from public.rider_profiles rp
    where rp.id=v_manifest.rider_profile_id and rp.business_id=v_manifest.business_id and rp.status='active'
  ) then
    raise exception 'Assigned pickup rider is not active';
  end if;

  select * into v_item
  from public.pickup_manifest_items
  where manifest_id=p_manifest_id
    and order_id=p_order_id
    and business_id=v_manifest.business_id
  for update;
  if not found then raise exception 'Parcel is not part of this manifest'; end if;

  select * into v_stop
  from public.pickup_manifest_stops
  where id=v_item.manifest_stop_id
    and manifest_id=p_manifest_id
    and business_id=v_manifest.business_id
  for update;

  select * into v_order
  from public.delivery_orders
  where id=p_order_id and business_id=v_manifest.business_id
  for update;
  if not found then raise exception 'Parcel not found'; end if;

  if v_order.merchant_id is null or v_order.merchant_id<>v_stop.merchant_id then
    raise exception 'Parcel does not belong to this shop stop';
  end if;

  v_role := private.phase1_actor_role(v_manifest.business_id,v_order.merchant_id);
  if v_role not in ('merchant_owner','merchant_manager','merchant_staff') then
    raise exception 'Only an active user of the owning shop can confirm pickup';
  end if;

  select * into v_h
  from public.parcel_handover_confirmations
  where business_id=v_manifest.business_id
    and shop_idempotency_key=p_idempotency_key
  for update;

  if found then
    if v_h.order_id<>p_order_id or v_h.manifest_id<>p_manifest_id or v_h.shop_confirmed_by<>v_uid then
      raise exception 'Idempotency key was already used for a different operation';
    end if;
    return jsonb_build_object(
      'status',v_h.status,
      'handover_id',v_h.id,
      'custody_event_id',v_h.custody_event_id,
      'idempotent',true
    );
  end if;

  select * into v_h
  from public.parcel_handover_confirmations
  where business_id=v_manifest.business_id
    and manifest_id=p_manifest_id
    and order_id=p_order_id
  for update;

  if found and v_h.shop_confirmed_by is not null then
    raise exception 'Shop has already confirmed or rejected this handover';
  end if;

  if v_h.id is null then
    insert into public.parcel_handover_confirmations (
      business_id,manifest_id,manifest_stop_id,order_id,rider_profile_id,
      shop_confirmed_by,shop_confirmed_at,shop_approved,shop_note,
      status,shop_idempotency_key
    ) values (
      v_manifest.business_id,p_manifest_id,v_stop.id,p_order_id,v_manifest.rider_profile_id,
      v_uid,clock_timestamp(),p_confirmed,nullif(btrim(p_note),''),
      case when p_confirmed then 'awaiting_rider_scan' else 'rejected' end,
      p_idempotency_key
    ) returning * into v_h;
  else
    update public.parcel_handover_confirmations
    set shop_confirmed_by=v_uid,
        shop_confirmed_at=clock_timestamp(),
        shop_approved=p_confirmed,
        shop_note=nullif(btrim(p_note),''),
        shop_idempotency_key=p_idempotency_key,
        status=case when p_confirmed then 'awaiting_rider_scan' else 'rejected' end,
        updated_at=clock_timestamp()
    where id=v_h.id
    returning * into v_h;
  end if;

  if not p_confirmed then
    insert into public.pickup_discrepancies (
      business_id,manifest_id,manifest_stop_id,order_id,
      discrepancy_type,description,reported_by
    ) values (
      v_manifest.business_id,p_manifest_id,v_stop.id,p_order_id,
      'other','Shop rejected parcel handover: ' || btrim(p_note),v_uid
    );
    return jsonb_build_object(
      'status','rejected',
      'handover_id',v_h.id,
      'discrepancy_recorded',true,
      'idempotent',false
    );
  end if;

  v_result := private.finalize_pickup_handover(v_h.id);
  return v_result || jsonb_build_object('idempotent',false);
end;
$$;

-- Expose only invoker wrappers through the public RPC schema.
create or replace function public.scan_pickup_parcel(
  p_manifest_id uuid,
  p_order_id uuid,
  p_idempotency_key text,
  p_scan_method text default 'qr',
  p_latitude double precision default null,
  p_longitude double precision default null
)
returns jsonb
language sql
security invoker
set search_path = ''
as $$
  select private.scan_pickup_parcel(
    p_manifest_id,p_order_id,p_idempotency_key,p_scan_method,p_latitude,p_longitude
  );
$$;

create or replace function public.confirm_shop_pickup_handover(
  p_manifest_id uuid,
  p_order_id uuid,
  p_idempotency_key text,
  p_confirmed boolean default true,
  p_note text default null
)
returns jsonb
language sql
security invoker
set search_path = ''
as $$
  select private.confirm_shop_pickup_handover(
    p_manifest_id,p_order_id,p_idempotency_key,p_confirmed,p_note
  );
$$;

revoke all on function private.phase1_actor_role(uuid,uuid) from public,anon;
revoke all on function private.finalize_pickup_handover(uuid) from public,anon;
revoke all on function private.scan_pickup_parcel(uuid,uuid,text,text,double precision,double precision) from public,anon;
revoke all on function private.confirm_shop_pickup_handover(uuid,uuid,text,boolean,text) from public,anon;
grant usage on schema private to authenticated;
grant execute on function private.phase1_actor_role(uuid,uuid) to authenticated;
grant execute on function private.finalize_pickup_handover(uuid) to authenticated;
grant execute on function private.scan_pickup_parcel(uuid,uuid,text,text,double precision,double precision) to authenticated;
grant execute on function private.confirm_shop_pickup_handover(uuid,uuid,text,boolean,text) to authenticated;

revoke all on function public.scan_pickup_parcel(uuid,uuid,text,text,double precision,double precision) from public,anon;
revoke all on function public.confirm_shop_pickup_handover(uuid,uuid,text,boolean,text) from public,anon;
grant execute on function public.scan_pickup_parcel(uuid,uuid,text,text,double precision,double precision) to authenticated;
grant execute on function public.confirm_shop_pickup_handover(uuid,uuid,text,boolean,text) to authenticated;

-- All custody writes must go through validated transactional RPCs.
revoke insert, update, delete on public.parcel_custody_events from anon,authenticated;

commit;
