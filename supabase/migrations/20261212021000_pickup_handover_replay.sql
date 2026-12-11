-- Phase 1A: make completed pickup operations safely replayable after
-- a manifest has advanced to a later status.

begin;

create or replace function private.pickup_handover_replay(
  p_operation text,
  p_manifest_id uuid,
  p_order_id uuid,
  p_idempotency_key text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_business_id uuid;
  v_h public.parcel_handover_confirmations%rowtype;
begin
  if v_uid is null then raise exception 'Authentication required'; end if;
  if p_operation not in ('scan','shop_confirmation') then
    raise exception 'Unsupported idempotent operation';
  end if;

  select business_id into v_business_id
  from public.pickup_manifests
  where id=p_manifest_id;

  if v_business_id is null then
    return null;
  end if;

  if p_operation='scan' then
    select * into v_h
    from public.parcel_handover_confirmations
    where business_id=v_business_id
      and scan_idempotency_key=p_idempotency_key
    limit 1;
    if not found then return null; end if;

    if v_h.order_id<>p_order_id or v_h.manifest_id<>p_manifest_id
       or v_h.rider_scanned_by<>v_uid then
      raise exception 'Idempotency key was already used for a different operation';
    end if;
  else
    select * into v_h
    from public.parcel_handover_confirmations
    where business_id=v_business_id
      and shop_idempotency_key=p_idempotency_key
    limit 1;
    if not found then return null; end if;

    if v_h.order_id<>p_order_id or v_h.manifest_id<>p_manifest_id
       or v_h.shop_confirmed_by<>v_uid then
      raise exception 'Idempotency key was already used for a different operation';
    end if;
  end if;

  return jsonb_build_object(
    'status',v_h.status,
    'handover_id',v_h.id,
    'custody_event_id',v_h.custody_event_id,
    'idempotent',true
  );
end;
$$;

create or replace function public.scan_pickup_parcel(
  p_manifest_id uuid,
  p_order_id uuid,
  p_idempotency_key text,
  p_scan_method text default 'qr',
  p_latitude double precision default null,
  p_longitude double precision default null
)
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_replay jsonb;
begin
  v_replay := private.pickup_handover_replay('scan',p_manifest_id,p_order_id,p_idempotency_key);
  if v_replay is not null then
    return v_replay;
  end if;

  return private.scan_pickup_parcel(
    p_manifest_id,p_order_id,p_idempotency_key,p_scan_method,p_latitude,p_longitude
  );
end;
$$;

create or replace function public.confirm_shop_pickup_handover(
  p_manifest_id uuid,
  p_order_id uuid,
  p_idempotency_key text,
  p_confirmed boolean default true,
  p_note text default null
)
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_replay jsonb;
begin
  v_replay := private.pickup_handover_replay('shop_confirmation',p_manifest_id,p_order_id,p_idempotency_key);
  if v_replay is not null then
    return v_replay;
  end if;

  return private.confirm_shop_pickup_handover(
    p_manifest_id,p_order_id,p_idempotency_key,p_confirmed,p_note
  );
end;
$$;

revoke all on function private.pickup_handover_replay(text,uuid,uuid,text) from public,anon;
grant execute on function private.pickup_handover_replay(text,uuid,uuid,text) to authenticated;
revoke all on function public.scan_pickup_parcel(uuid,uuid,text,text,double precision,double precision) from public,anon;
revoke all on function public.confirm_shop_pickup_handover(uuid,uuid,text,boolean,text) from public,anon;
grant execute on function public.scan_pickup_parcel(uuid,uuid,text,text,double precision,double precision) to authenticated;
grant execute on function public.confirm_shop_pickup_handover(uuid,uuid,text,boolean,text) to authenticated;

commit;
