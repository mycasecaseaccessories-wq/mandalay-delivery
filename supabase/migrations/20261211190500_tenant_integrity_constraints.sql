-- Enforce tenant consistency across parcel, manifest, stop and discrepancy relationships.
begin;

do $$
begin
  if not exists (select 1 from pg_constraint where conname='delivery_orders_id_business_unique' and conrelid='public.delivery_orders'::regclass) then
    alter table public.delivery_orders add constraint delivery_orders_id_business_unique unique (id,business_id);
  end if;
  if not exists (select 1 from pg_constraint where conname='pickup_manifests_id_business_unique' and conrelid='public.pickup_manifests'::regclass) then
    alter table public.pickup_manifests add constraint pickup_manifests_id_business_unique unique (id,business_id);
  end if;
  if not exists (select 1 from pg_constraint where conname='pickup_manifest_stops_id_manifest_business_unique' and conrelid='public.pickup_manifest_stops'::regclass) then
    alter table public.pickup_manifest_stops add constraint pickup_manifest_stops_id_manifest_business_unique unique (id,manifest_id,business_id);
  end if;
end $$;

do $$
begin
  if not exists (select 1 from pg_constraint where conname='pickup_stops_manifest_tenant_fk' and conrelid='public.pickup_manifest_stops'::regclass) then
    alter table public.pickup_manifest_stops
      add constraint pickup_stops_manifest_tenant_fk
      foreign key (manifest_id,business_id)
      references public.pickup_manifests(id,business_id) on delete restrict;
  end if;
  if not exists (select 1 from pg_constraint where conname='pickup_items_manifest_tenant_fk' and conrelid='public.pickup_manifest_items'::regclass) then
    alter table public.pickup_manifest_items
      add constraint pickup_items_manifest_tenant_fk
      foreign key (manifest_id,business_id)
      references public.pickup_manifests(id,business_id) on delete restrict;
  end if;
  if not exists (select 1 from pg_constraint where conname='pickup_items_stop_manifest_tenant_fk' and conrelid='public.pickup_manifest_items'::regclass) then
    alter table public.pickup_manifest_items
      add constraint pickup_items_stop_manifest_tenant_fk
      foreign key (manifest_stop_id,manifest_id,business_id)
      references public.pickup_manifest_stops(id,manifest_id,business_id) on delete restrict;
  end if;
  if not exists (select 1 from pg_constraint where conname='pickup_items_order_tenant_fk' and conrelid='public.pickup_manifest_items'::regclass) then
    alter table public.pickup_manifest_items
      add constraint pickup_items_order_tenant_fk
      foreign key (order_id,business_id)
      references public.delivery_orders(id,business_id) on delete restrict;
  end if;
  if not exists (select 1 from pg_constraint where conname='pickup_discrepancies_manifest_tenant_fk' and conrelid='public.pickup_discrepancies'::regclass) then
    alter table public.pickup_discrepancies
      add constraint pickup_discrepancies_manifest_tenant_fk
      foreign key (manifest_id,business_id)
      references public.pickup_manifests(id,business_id) on delete restrict;
  end if;
  if not exists (select 1 from pg_constraint where conname='pickup_discrepancies_stop_tenant_fk' and conrelid='public.pickup_discrepancies'::regclass) then
    alter table public.pickup_discrepancies
      add constraint pickup_discrepancies_stop_tenant_fk
      foreign key (manifest_stop_id,business_id)
      references public.pickup_manifest_stops(id,business_id) on delete restrict;
  end if;
  if not exists (select 1 from pg_constraint where conname='pickup_discrepancies_order_tenant_fk' and conrelid='public.pickup_discrepancies'::regclass) then
    alter table public.pickup_discrepancies
      add constraint pickup_discrepancies_order_tenant_fk
      foreign key (order_id,business_id)
      references public.delivery_orders(id,business_id) on delete restrict;
  end if;
  if not exists (select 1 from pg_constraint where conname='custody_events_order_tenant_fk' and conrelid='public.parcel_custody_events'::regclass) then
    alter table public.parcel_custody_events
      add constraint custody_events_order_tenant_fk
      foreign key (order_id,business_id)
      references public.delivery_orders(id,business_id) on delete restrict;
  end if;
end $$;

create index if not exists pickup_stops_manifest_business_idx on public.pickup_manifest_stops(manifest_id,business_id);
create index if not exists pickup_items_manifest_business_idx on public.pickup_manifest_items(manifest_id,business_id);
create index if not exists pickup_discrepancies_manifest_business_idx on public.pickup_discrepancies(manifest_id,business_id);
create index if not exists custody_events_order_business_idx on public.parcel_custody_events(order_id,business_id);

commit;