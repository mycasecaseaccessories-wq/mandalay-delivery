-- Phase 1B: rider discrepancy reporting for missing, extra, damaged,
-- and wrong parcels. All writes are validated and idempotent.

begin;

alter table public.pickup_discrepancies
  add column if not exists scanned_reference text,
  add column if not exists idempotency_key text;

create unique index if not exists pickup_discrepancies_business_idempotency_uidx
  on public.pickup_discrepancies(business_id,idempotency_key)
  where idempotency_key is not null;

create index if not exists pickup_discrepancies_manifest_order_idx
  on public.pickup_discrepancies(manifest_id,order_id,created_at desc);

-- Discrepancies are submitted through a validated RPC rather than direct client INSERT.
revoke insert on public.pickup_discrepancies from anon,authenticated;

create or replace function private.report_pickup_discrepancy(
  p_manifest_id uuid,
  p_order_code text,
  p_discrepancy_type text,
  p_description text,
  p_idempotency_key text,
  p_manifest_stop_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_manifest public.pickup_manifests%rowtype;
  v_stop public.pickup_manifest_stops%rowtype;
  v_order public.delivery_orders%rowtype;
  v_item public.pickup_manifest_items%rowtype;
  v_existing public.pickup_discrepancies%rowtype;
  v_discrepancy_id uuid;
  v_order_id uuid;
  v_stop_id uuid;
  v_reference text := nullif(btrim(p_order_code),'');
begin
  if v_uid is null then raise exception 'Authentication required'; end if;
  if p_idempotency_key is null or length(btrim(p_idempotency_key)) not between 8 and 128 then
    raise exception 'A valid idempotency key (8-128 chars) is required';
  end if;
  if p_discrepancy_type is null or p_discrepancy_type not in ('missing','extra','damaged','wrong_parcel') then
    raise exception 'Unsupported pickup discrepancy type';
  end if;
  if v_reference is null then
    raise exception 'Parcel tracking code is required';
  end if;
  if nullif(btrim(p_description),'') is null then
    raise exception 'A discrepancy description is required';
  end if;
  if p_discrepancy_type in ('extra','wrong_parcel') and p_manifest_stop_id is null then
    raise exception 'Manifest stop is required for an extra or wrong parcel';
  end if;

  select * into v_manifest
  from public.pickup_manifests
  where id=p_manifest_id
  for update;
  if not found then raise exception 'Pickup manifest not found'; end if;

  select * into v_existing
  from public.pickup_discrepancies
  where business_id=v_manifest.business_id
    and idempotency_key=p_idempotency_key
  limit 1;
  if found then
    if v_existing.manifest_id<>p_manifest_id or v_existing.reported_by<>v_uid then
      raise exception 'Idempotency key was already used for a different operation';
    end if;
    return jsonb_build_object(
      'status','recorded',
      'discrepancy_id',v_existing.id,
      'discrepancy_type',v_existing.discrepancy_type,
      'idempotent',true
    );
  end if;

  if v_manifest.status not in ('assigned','in_progress','reconciliation') then
    raise exception 'Manifest is not open for discrepancy reporting';
  end if;

  if not exists (
    select 1 from public.rider_profiles rp
    where rp.id=v_manifest.rider_profile_id
      and rp.business_id=v_manifest.business_id
      and rp.user_id=v_uid
      and rp.status='active'
  ) then
    raise exception 'Rider is not assigned to this manifest';
  end if;

  if p_manifest_stop_id is not null then
    select * into v_stop
    from public.pickup_manifest_stops
    where id=p_manifest_stop_id
      and manifest_id=p_manifest_id
      and business_id=v_manifest.business_id
    for update;
    if not found then raise exception 'Manifest stop does not belong to this manifest'; end if;
    v_stop_id:=v_stop.id;
  end if;

  select * into v_order
  from public.delivery_orders
  where business_id=v_manifest.business_id
    and order_code=v_reference
  limit 1;
  v_order_id:=v_order.id;

  if p_discrepancy_type in ('missing','damaged') then
    if v_order_id is null then
      raise exception 'Expected parcel tracking code was not found';
    end if;

    select * into v_item
    from public.pickup_manifest_items
    where manifest_id=p_manifest_id
      and business_id=v_manifest.business_id
      and order_id=v_order_id
    for update;
    if not found then
      raise exception 'Parcel is not expected on this manifest';
    end if;

    if v_stop_id is not null and v_item.manifest_stop_id<>v_stop_id then
      raise exception 'Parcel belongs to a different manifest stop';
    end if;
    v_stop_id:=v_item.manifest_stop_id;

    if p_discrepancy_type='missing' and v_item.scan_status<>'expected' then
      raise exception 'Only an unscanned expected parcel can be marked missing';
    end if;
    if p_discrepancy_type='damaged' and v_item.scan_status not in ('expected','scanned') then
      raise exception 'Parcel cannot be marked damaged from its current scan state';
    end if;

    if exists (
      select 1 from public.parcel_handover_confirmations h
      where h.business_id=v_manifest.business_id
        and h.manifest_id=p_manifest_id
        and h.order_id=v_order_id
        and h.status='confirmed'
    ) then
      raise exception 'Custody has already transferred; use a custody exception workflow';
    end if;

    update public.pickup_manifest_items
    set scan_status=p_discrepancy_type,
        scanned_by=v_uid,
        scanned_at=clock_timestamp(),
        discrepancy_note=left(btrim(p_description),1000)
    where id=v_item.id;
  else
    if v_order_id is not null and exists (
      select 1 from public.pickup_manifest_items i
      where i.manifest_id=p_manifest_id
        and i.business_id=v_manifest.business_id
        and i.order_id=v_order_id
    ) then
      raise exception 'This parcel is already expected on the selected manifest';
    end if;
  end if;

  insert into public.pickup_discrepancies (
    business_id,manifest_id,manifest_stop_id,order_id,
    discrepancy_type,description,reported_by,scanned_reference,idempotency_key
  ) values (
    v_manifest.business_id,p_manifest_id,v_stop_id,v_order_id,
    p_discrepancy_type,left(btrim(p_description),2000),v_uid,v_reference,btrim(p_idempotency_key)
  ) returning id into v_discrepancy_id;

  return jsonb_build_object(
    'status','recorded',
    'discrepancy_id',v_discrepancy_id,
    'discrepancy_type',p_discrepancy_type,
    'order_id',v_order_id,
    'idempotent',false
  );
end;
$$;

create or replace function public.report_pickup_discrepancy(
  p_manifest_id uuid,
  p_order_code text,
  p_discrepancy_type text,
  p_description text,
  p_idempotency_key text,
  p_manifest_stop_id uuid default null
)
returns jsonb
language sql
security invoker
set search_path = ''
as $$
  select private.report_pickup_discrepancy(
    p_manifest_id,p_order_code,p_discrepancy_type,p_description,p_idempotency_key,p_manifest_stop_id
  );
$$;

revoke all on function private.report_pickup_discrepancy(uuid,text,text,text,text,uuid) from public,anon;
grant usage on schema private to authenticated;
grant execute on function private.report_pickup_discrepancy(uuid,text,text,text,text,uuid) to authenticated;
revoke all on function public.report_pickup_discrepancy(uuid,text,text,text,text,uuid) from public,anon;
grant execute on function public.report_pickup_discrepancy(uuid,text,text,text,text,uuid) to authenticated;

commit;
