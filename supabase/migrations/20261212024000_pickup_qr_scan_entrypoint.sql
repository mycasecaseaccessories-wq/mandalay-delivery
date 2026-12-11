-- Phase 1D: resolve the opaque QR token to a parcel only when it belongs
-- to the authenticated rider's assigned pickup manifest.

begin;

create or replace function private.resolve_pickup_qr_order_id(
  p_manifest_id uuid,
  p_qr_token uuid
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_manifest public.pickup_manifests%rowtype;
  v_order_id uuid;
begin
  if v_uid is null then raise exception 'Authentication required'; end if;
  if p_qr_token is null then raise exception 'QR token is required'; end if;

  select * into v_manifest
  from public.pickup_manifests
  where id=p_manifest_id;
  if not found then raise exception 'Pickup manifest not found'; end if;

  if not exists (
    select 1 from public.rider_profiles rp
    where rp.id=v_manifest.rider_profile_id
      and rp.business_id=v_manifest.business_id
      and rp.user_id=v_uid
      and rp.status='active'
  ) then
    raise exception 'Rider is not assigned to this manifest';
  end if;

  select o.id into v_order_id
  from public.parcel_labels pl
  join public.delivery_orders o
    on o.id=pl.order_id and o.business_id=pl.business_id
  join public.pickup_manifest_items pmi
    on pmi.order_id=o.id and pmi.business_id=o.business_id
  where pl.business_id=v_manifest.business_id
    and pl.qr_token=p_qr_token
    and pmi.manifest_id=p_manifest_id
  limit 1;

  if v_order_id is null then
    raise exception 'QR code does not belong to a parcel expected on this manifest';
  end if;

  return v_order_id;
end;
$$;

create or replace function public.scan_pickup_qr(
  p_manifest_id uuid,
  p_qr_token uuid,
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
  v_order_id uuid;
  v_result jsonb;
begin
  v_order_id := private.resolve_pickup_qr_order_id(p_manifest_id,p_qr_token);
  v_result := public.scan_pickup_parcel(
    p_manifest_id,v_order_id,p_idempotency_key,p_scan_method,p_latitude,p_longitude
  );
  return v_result || jsonb_build_object('order_id',v_order_id);
end;
$$;

revoke all on function private.resolve_pickup_qr_order_id(uuid,uuid) from public,anon;
grant execute on function private.resolve_pickup_qr_order_id(uuid,uuid) to authenticated;
revoke all on function public.scan_pickup_qr(uuid,uuid,text,text,double precision,double precision) from public,anon;
grant execute on function public.scan_pickup_qr(uuid,uuid,text,text,double precision,double precision) to authenticated;

commit;
