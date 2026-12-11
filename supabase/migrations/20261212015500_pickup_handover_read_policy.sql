-- Consolidate the handover read policies into one predicate to avoid
-- multiple permissive SELECT policies for authenticated users.

begin;

drop policy if exists parcel_handover_operator_read on public.parcel_handover_confirmations;
drop policy if exists parcel_handover_merchant_read on public.parcel_handover_confirmations;
drop policy if exists parcel_handover_rider_read on public.parcel_handover_confirmations;

create policy parcel_handover_select_access
on public.parcel_handover_confirmations
for select to authenticated
using (
  private.is_business_member(business_id)
  or exists (
    select 1
    from public.delivery_orders o
    join public.merchant_users mu
      on mu.merchant_id=o.merchant_id and mu.business_id=o.business_id
    where o.id=parcel_handover_confirmations.order_id
      and o.business_id=parcel_handover_confirmations.business_id
      and mu.user_id=(select auth.uid())
      and mu.status='active'
  )
  or exists (
    select 1 from public.rider_profiles rp
    where rp.id=parcel_handover_confirmations.rider_profile_id
      and rp.business_id=parcel_handover_confirmations.business_id
      and rp.user_id=(select auth.uid())
      and rp.status='active'
  )
);

commit;
