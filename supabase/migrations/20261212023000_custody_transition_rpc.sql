-- Phase 1C: validated custody transitions for sorting receipt,
-- sorting completion, rider handover/acceptance, and delivery outcomes.

begin;

create or replace function private.record_parcel_custody_transition(
  p_order_id uuid,
  p_event_type text,
  p_idempotency_key text,
  p_route_id uuid default null,
  p_scan_method text default 'qr',
  p_latitude double precision default null,
  p_longitude double precision default null,
  p_proof_reference text default null,
  p_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_order public.delivery_orders%rowtype;
  v_last public.parcel_custody_events%rowtype;
  v_actor_role text;
  v_rider public.rider_profiles%rowtype;
  v_route public.delivery_routes%rowtype;
  v_event_id uuid;
  v_from_type text;
  v_from_id uuid;
  v_to_type text;
  v_to_id uuid;
  v_new_order_status text;
  v_allowed boolean := false;
  v_event_metadata jsonb := '{}'::jsonb;
begin
  if v_uid is null then raise exception 'Authentication required'; end if;
  if p_idempotency_key is null or length(btrim(p_idempotency_key)) not between 8 and 128 then
    raise exception 'A valid idempotency key (8-128 chars) is required';
  end if;
  if p_event_type is null or p_event_type not in (
    'sorting_received','sorting_completed','rider_handover','rider_accepted',
    'out_for_delivery','delivered','delivery_failed','returned_to_sorting',
    'returned_to_merchant','custody_disputed'
  ) then
    raise exception 'Unsupported custody transition';
  end if;
  if p_scan_method is null or p_scan_method not in ('qr','barcode','manual','system') then
    raise exception 'Unsupported scan method';
  end if;
  if (p_latitude is null) <> (p_longitude is null)
     or (p_latitude is not null and (p_latitude not between -90 and 90 or p_longitude not between -180 and 180)) then
    raise exception 'Invalid GPS coordinates';
  end if;

  select * into v_order
  from public.delivery_orders
  where id=p_order_id
  for update;
  if not found then raise exception 'Parcel not found'; end if;

  select e.id into v_event_id
  from public.parcel_custody_events e
  where e.business_id=v_order.business_id
    and e.idempotency_key=btrim(p_idempotency_key)
  limit 1;

  if v_event_id is not null then
    if not exists (
      select 1 from public.parcel_custody_events e
      where e.id=v_event_id and e.order_id=p_order_id
        and e.actor_user_id=v_uid and e.event_type=p_event_type
    ) then
      raise exception 'Idempotency key was already used for a different operation';
    end if;
    return jsonb_build_object(
      'status','recorded',
      'event_id',v_event_id,
      'event_type',p_event_type,
      'idempotent',true
    );
  end if;

  if v_order.merchant_id is null then
    raise exception 'Parcel has no merchant account';
  end if;

  v_actor_role := private.phase1_actor_role(v_order.business_id,v_order.merchant_id);

  select * into v_last
  from public.parcel_custody_events e
  where e.business_id=v_order.business_id and e.order_id=p_order_id
  order by e.recorded_at desc,e.id desc
  limit 1;

  if not found or v_last.to_holder_type is null then
    raise exception 'Parcel has no confirmed current holder; pickup handover must complete first';
  end if;

  v_from_type:=v_last.to_holder_type;
  v_from_id:=v_last.to_holder_id;
  v_to_type:=v_from_type;
  v_to_id:=v_from_id;

  if p_event_type in ('sorting_received','sorting_completed','rider_handover','returned_to_merchant') then
    if v_actor_role not in ('owner','admin','dispatcher','sorting_staff') then
      raise exception 'Sorting/operator role required for this transition';
    end if;
  end if;

  if p_event_type in ('rider_accepted','out_for_delivery','delivered','delivery_failed','returned_to_sorting') then
    if v_actor_role<>'rider' then
      raise exception 'Assigned rider role required for this transition';
    end if;

    select * into v_rider
    from public.rider_profiles rp
    where rp.business_id=v_order.business_id
      and rp.user_id=v_uid
      and rp.status='active'
    limit 1;
    if not found then raise exception 'Active rider profile not found'; end if;

    if p_route_id is null then raise exception 'Route ID is required for rider transitions'; end if;

    select * into v_route
    from public.delivery_routes dr
    where dr.id=p_route_id
      and dr.business_id=v_order.business_id
      and dr.rider_profile_id=v_rider.id
      and dr.route_status in ('ready','in_progress')
    for update;
    if not found then raise exception 'Route is not assigned to this rider or is not active'; end if;

    if not exists (
      select 1 from public.route_order_assignments roa
      where roa.business_id=v_order.business_id
        and roa.route_id=p_route_id
        and roa.order_id=p_order_id
    ) then
      raise exception 'Parcel is not assigned to this route';
    end if;
  end if;

  case p_event_type
    when 'sorting_received' then
      if v_from_type<>'rider' then raise exception 'Parcel is not currently held by a rider'; end if;
      v_to_type:='sorting_center';
      v_to_id:=v_order.business_id;
      v_new_order_status:=v_order.order_status;

    when 'sorting_completed' then
      if v_from_type<>'sorting_center' or v_from_id is distinct from v_order.business_id then
        raise exception 'Parcel is not currently at this sorting centre';
      end if;
      v_new_order_status:='sorted';

    when 'rider_handover' then
      if v_from_type<>'sorting_center' or v_from_id is distinct from v_order.business_id then
        raise exception 'Parcel is not currently at this sorting centre';
      end if;
      if p_route_id is null then raise exception 'Route ID is required for rider handover'; end if;
      select * into v_route
      from public.delivery_routes dr
      where dr.id=p_route_id
        and dr.business_id=v_order.business_id
        and dr.route_status in ('ready','in_progress')
      for update;
      if not found or v_route.rider_profile_id is null then
        raise exception 'Target delivery route is not ready or has no rider';
      end if;
      if not exists (
        select 1 from public.route_order_assignments roa
        where roa.business_id=v_order.business_id
          and roa.route_id=p_route_id
          and roa.order_id=p_order_id
      ) then
        raise exception 'Parcel is not assigned to the target delivery route';
      end if;
      if not exists (
        select 1 from public.rider_profiles rp
        where rp.id=v_route.rider_profile_id
          and rp.business_id=v_order.business_id
          and rp.status='active'
      ) then
        raise exception 'Target delivery rider is not active';
      end if;
      -- Offer is recorded while the sorting centre remains the confirmed holder.
      v_event_metadata:=jsonb_build_object(
        'route_id',p_route_id,
        'offered_to_rider_profile_id',v_route.rider_profile_id,
        'awaiting_rider_acceptance',true
      );

    when 'rider_accepted' then
      if v_from_type<>'sorting_center' or v_from_id is distinct from v_order.business_id then
        raise exception 'Parcel is not awaiting acceptance from the sorting centre';
      end if;
      if v_last.event_type<>'rider_handover'
         or v_last.metadata->>'route_id' is distinct from p_route_id::text
         or v_last.metadata->>'offered_to_rider_profile_id' is distinct from v_rider.id::text then
        raise exception 'No matching pending handover exists for this rider and route';
      end if;
      v_to_type:='rider';
      v_to_id:=v_rider.id;
      v_new_order_status:='packed';
      v_event_metadata:=jsonb_build_object('route_id',p_route_id);

    when 'out_for_delivery' then
      if v_from_type<>'rider' or v_from_id is distinct from v_rider.id then
        raise exception 'Parcel is not held by this rider';
      end if;
      if v_last.event_type not in ('rider_accepted','out_for_delivery','delivery_failed') then
        raise exception 'Parcel is not ready for out-for-delivery status';
      end if;
      v_new_order_status:='in_transit';
      v_event_metadata:=jsonb_build_object('route_id',p_route_id);

    when 'delivered' then
      if v_from_type<>'rider' or v_from_id is distinct from v_rider.id then
        raise exception 'Parcel is not held by this rider';
      end if;
      if v_last.event_type not in ('out_for_delivery','delivery_failed') then
        raise exception 'Parcel must be out for delivery before completion';
      end if;
      if nullif(btrim(p_proof_reference),'') is null then
        raise exception 'Delivery proof reference is required';
      end if;
      v_to_type:='customer';
      v_to_id:=null;
      v_new_order_status:='delivered';
      v_event_metadata:=jsonb_build_object('route_id',p_route_id);

    when 'delivery_failed' then
      if v_from_type<>'rider' or v_from_id is distinct from v_rider.id then
        raise exception 'Parcel is not held by this rider';
      end if;
      if v_last.event_type not in ('out_for_delivery','delivery_failed') then
        raise exception 'Parcel must be out for delivery before a failed outcome';
      end if;
      if nullif(btrim(p_note),'') is null then
        raise exception 'A failed-delivery reason is required';
      end if;
      v_new_order_status:='failed';
      v_event_metadata:=jsonb_build_object('route_id',p_route_id);

    when 'returned_to_sorting' then
      if v_from_type<>'rider' or v_from_id is distinct from v_rider.id then
        raise exception 'Parcel is not held by this rider';
      end if;
      if v_last.event_type not in ('delivery_failed','rider_accepted','out_for_delivery') then
        raise exception 'Parcel is not eligible to return to sorting';
      end if;
      v_to_type:='sorting_center';
      v_to_id:=v_order.business_id;
      v_new_order_status:='returned';
      v_event_metadata:=jsonb_build_object('route_id',p_route_id);

    when 'returned_to_merchant' then
      if v_from_type<>'sorting_center' or v_from_id is distinct from v_order.business_id then
        raise exception 'Parcel is not currently at this sorting centre';
      end if;
      v_to_type:='merchant';
      v_to_id:=v_order.merchant_id;
      v_new_order_status:='returned';

    when 'custody_disputed' then
      if v_actor_role not in ('owner','admin','dispatcher','sorting_staff','rider',
                              'merchant_owner','merchant_manager','merchant_staff') then
        raise exception 'Actor is not authorized to report a custody dispute';
      end if;
      if nullif(btrim(p_note),'') is null then
        raise exception 'A dispute note is required';
      end if;
      if v_actor_role like 'merchant_%'
         and (v_from_type<>'merchant' or v_from_id is distinct from v_order.merchant_id) then
        raise exception 'Merchant can dispute only while it is the confirmed holder';
      end if;
      if v_actor_role='rider' and not exists (
        select 1 from public.rider_profiles rp
        where rp.id=v_from_id and rp.user_id=v_uid and rp.business_id=v_order.business_id
      ) then
        raise exception 'Rider can dispute only while holding the parcel';
      end if;
      v_event_metadata:=jsonb_build_object('dispute',true);
  end case;

  insert into public.parcel_custody_events (
    business_id,order_id,event_type,actor_user_id,actor_role,
    from_holder_type,from_holder_id,to_holder_type,to_holder_id,
    event_note,scan_method,latitude,longitude,proof_reference,idempotency_key,
    occurred_at,metadata
  ) values (
    v_order.business_id,p_order_id,p_event_type,v_uid,v_actor_role,
    v_from_type,v_from_id,v_to_type,v_to_id,
    nullif(btrim(p_note),''),p_scan_method,p_latitude,p_longitude,
    nullif(btrim(p_proof_reference),''),btrim(p_idempotency_key),
    clock_timestamp(),v_event_metadata
  ) returning id into v_event_id;

  if v_new_order_status is not null then
    update public.delivery_orders
    set order_status=v_new_order_status,
        delivered_at=case when v_new_order_status='delivered' then clock_timestamp() else delivered_at end,
        updated_at=clock_timestamp()
    where id=p_order_id and business_id=v_order.business_id;
  end if;

  if p_event_type='out_for_delivery' then
    update public.delivery_routes
    set route_status='in_progress',
        started_at=coalesce(started_at,clock_timestamp()),
        updated_at=clock_timestamp()
    where id=p_route_id and business_id=v_order.business_id;
  end if;

  return jsonb_build_object(
    'status','recorded',
    'event_id',v_event_id,
    'event_type',p_event_type,
    'from_holder_type',v_from_type,
    'from_holder_id',v_from_id,
    'to_holder_type',v_to_type,
    'to_holder_id',v_to_id,
    'idempotent',false
  );
end;
$$;

create or replace function public.record_parcel_custody_transition(
  p_order_id uuid,
  p_event_type text,
  p_idempotency_key text,
  p_route_id uuid default null,
  p_scan_method text default 'qr',
  p_latitude double precision default null,
  p_longitude double precision default null,
  p_proof_reference text default null,
  p_note text default null
)
returns jsonb
language sql
security invoker
set search_path = ''
as $$
  select private.record_parcel_custody_transition(
    p_order_id,p_event_type,p_idempotency_key,p_route_id,p_scan_method,
    p_latitude,p_longitude,p_proof_reference,p_note
  );
$$;

revoke all on function private.record_parcel_custody_transition(uuid,text,text,uuid,text,double precision,double precision,text,text) from public,anon;
grant execute on function private.record_parcel_custody_transition(uuid,text,text,uuid,text,double precision,double precision,text,text) to authenticated;
revoke all on function public.record_parcel_custody_transition(uuid,text,text,uuid,text,double precision,double precision,text,text) from public,anon;
grant execute on function public.record_parcel_custody_transition(uuid,text,text,uuid,text,double precision,double precision,text,text) to authenticated;

commit;
