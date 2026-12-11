-- Phase 1A hardening: fail closed when no trusted actor role is found,
-- and require complete shop-confirmation decision fields.

begin;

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
    raise exception 'Authentication required';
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

  if v_role is null then
    raise exception 'Authenticated actor has no active role for this business';
  end if;

  return v_role;
end;
$$;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid='public.parcel_handover_confirmations'::regclass
      and conname='parcel_handover_shop_decision_consistency'
  ) then
    alter table public.parcel_handover_confirmations
      add constraint parcel_handover_shop_decision_consistency
      check (
        (shop_confirmed_by is null and shop_confirmed_at is null and shop_approved is null)
        or
        (shop_confirmed_by is not null and shop_confirmed_at is not null and shop_approved is not null)
      );
  end if;
end $$;

commit;
