-- Phase 1 database security contract checks.
-- These assertions require no pilot identities and can run in a clean test database.
-- Authenticated end-to-end behavior still requires dedicated test users and fixtures.

do $$
begin
  if not (select relrowsecurity from pg_class where oid='public.parcel_handover_confirmations'::regclass) then
    raise exception 'handover RLS must be enabled';
  end if;

  if has_function_privilege('anon','public.scan_pickup_parcel(uuid,uuid,text,text,double precision,double precision)','EXECUTE')
     or has_function_privilege('anon','public.scan_pickup_qr(uuid,uuid,text,text,double precision,double precision)','EXECUTE')
     or has_function_privilege('anon','public.confirm_shop_pickup_handover(uuid,uuid,text,boolean,text)','EXECUTE')
     or has_function_privilege('anon','public.report_pickup_discrepancy(uuid,text,text,text,text,uuid)','EXECUTE')
     or has_function_privilege('anon','public.record_parcel_custody_transition(uuid,text,text,uuid,text,double precision,double precision,text,text)','EXECUTE') then
    raise exception 'anon must not execute custody RPCs';
  end if;

  if has_table_privilege('authenticated','public.parcel_custody_events','INSERT')
     or has_table_privilege('authenticated','public.parcel_handover_confirmations','INSERT')
     or has_table_privilege('authenticated','public.pickup_discrepancies','INSERT') then
    raise exception 'authenticated clients must not directly insert custody/handover/discrepancy rows';
  end if;

  if has_function_privilege('authenticated','private.phase1_actor_role(uuid,uuid)','EXECUTE')
     or has_function_privilege('authenticated','private.finalize_pickup_handover(uuid)','EXECUTE') then
    raise exception 'internal role/finalization helpers must not be directly executable';
  end if;
end;
$$;

-- Unauthenticated-call guards: each RPC must fail before accessing parcel data.
do $$
declare
  v_blocked integer := 0;
begin
  begin
    perform public.scan_pickup_parcel(gen_random_uuid(),gen_random_uuid(),'test-scan-guard-001','qr',null,null);
  exception when others then
    if sqlerrm='Authentication required' then v_blocked:=v_blocked+1; else raise; end if;
  end;

  begin
    perform public.scan_pickup_qr(gen_random_uuid(),gen_random_uuid(),'test-qr-guard-001','qr',null,null);
  exception when others then
    if sqlerrm='Authentication required' then v_blocked:=v_blocked+1; else raise; end if;
  end;

  begin
    perform public.confirm_shop_pickup_handover(gen_random_uuid(),gen_random_uuid(),'test-shop-guard-001',true,null);
  exception when others then
    if sqlerrm='Authentication required' then v_blocked:=v_blocked+1; else raise; end if;
  end;

  begin
    perform public.report_pickup_discrepancy(gen_random_uuid(),'TEST-ORDER','missing','test','test-discrepancy-guard-001',null);
  exception when others then
    if sqlerrm='Authentication required' then v_blocked:=v_blocked+1; else raise; end if;
  end;

  begin
    perform public.record_parcel_custody_transition(gen_random_uuid(),'sorting_received','test-transition-guard-001',null,'qr',null,null,null,null);
  exception when others then
    if sqlerrm='Authentication required' then v_blocked:=v_blocked+1; else raise; end if;
  end;

  if v_blocked<>5 then
    raise exception 'Expected all 5 custody RPCs to reject unauthenticated calls; blocked %',v_blocked;
  end if;
end;
$$;
