-- Mandalay Delivery: multi-shop / multi-rider and parcel custody foundation.
-- Apply to Supabase project kuwxcaoxruezzxksuzcz.
-- Existing business-level RLS is retained for this foundation; role/assignment
-- policies must be tightened before merchant or rider self-service is enabled.

begin;

create table if not exists public.merchant_accounts (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.delivery_businesses(id) on delete restrict,
  merchant_code text not null,
  name text not null,
  contact_name text,
  phone text,
  pickup_address_text text,
  pickup_township text,
  pickup_latitude double precision,
  pickup_longitude double precision,
  status text not null default 'active'
    check (status in ('active','paused','suspended','closed')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (business_id, merchant_code),
  unique (id, business_id)
);

create table if not exists public.merchant_users (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null,
  merchant_id uuid not null,
  user_id uuid not null references auth.users(id) on delete restrict,
  role text not null default 'staff' check (role in ('owner','manager','staff')),
  status text not null default 'active' check (status in ('invited','active','suspended')),
  created_at timestamptz not null default now(),
  unique (merchant_id, user_id),
  foreign key (merchant_id, business_id)
    references public.merchant_accounts(id, business_id) on delete restrict
);

create table if not exists public.rider_profiles (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.delivery_businesses(id) on delete restrict,
  user_id uuid not null references auth.users(id) on delete restrict,
  rider_code text not null,
  display_name text not null,
  phone text,
  vehicle_type text not null default 'motorcycle'
    check (vehicle_type in ('motorcycle','bicycle','car','van','other')),
  vehicle_registration text,
  daily_parcel_capacity integer not null default 15 check (daily_parcel_capacity > 0),
  status text not null default 'active'
    check (status in ('invited','active','off_duty','suspended')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (business_id, rider_code),
  unique (business_id, user_id),
  unique (id, business_id)
);

alter table public.delivery_orders
  add column if not exists merchant_id uuid;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'delivery_orders_merchant_business_fk'
      and conrelid = 'public.delivery_orders'::regclass
  ) then
    alter table public.delivery_orders
      add constraint delivery_orders_merchant_business_fk
      foreign key (merchant_id, business_id)
      references public.merchant_accounts(id, business_id)
      on delete restrict;
  end if;
end $$;

create index if not exists delivery_orders_merchant_id_idx
  on public.delivery_orders(merchant_id) where merchant_id is not null;

create table if not exists public.merchant_pickup_requests (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null,
  merchant_id uuid not null,
  request_code text not null,
  requested_window_start timestamptz,
  requested_window_end timestamptz,
  parcel_count_expected integer not null default 0 check (parcel_count_expected >= 0),
  status text not null default 'requested'
    check (status in ('requested','approved','assigned','in_progress','collected','cancelled','exception')),
  merchant_note text,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (business_id, request_code),
  foreign key (merchant_id, business_id)
    references public.merchant_accounts(id, business_id) on delete restrict
);

create table if not exists public.pickup_manifests (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.delivery_businesses(id) on delete restrict,
  manifest_code text not null,
  rider_profile_id uuid,
  manifest_date date not null default current_date,
  status text not null default 'draft'
    check (status in ('draft','assigned','in_progress','reconciliation','completed','cancelled','exception')),
  expected_parcel_count integer not null default 0 check (expected_parcel_count >= 0),
  scanned_parcel_count integer not null default 0 check (scanned_parcel_count >= 0),
  created_by uuid references auth.users(id) on delete set null,
  assigned_at timestamptz,
  started_at timestamptz,
  completed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (business_id, manifest_code),
  foreign key (rider_profile_id, business_id)
    references public.rider_profiles(id, business_id) on delete restrict
);

create table if not exists public.pickup_manifest_stops (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null,
  manifest_id uuid not null,
  merchant_id uuid not null,
  stop_number integer not null check (stop_number > 0),
  status text not null default 'pending'
    check (status in ('pending','arrived','scanning','reconciled','completed','exception','skipped')),
  expected_count integer not null default 0 check (expected_count >= 0),
  scanned_count integer not null default 0 check (scanned_count >= 0),
  arrived_at timestamptz,
  completed_at timestamptz,
  created_at timestamptz not null default now(),
  unique (manifest_id, stop_number),
  unique (manifest_id, merchant_id),
  unique (id, business_id),
  foreign key (manifest_id) references public.pickup_manifests(id) on delete restrict,
  foreign key (merchant_id, business_id)
    references public.merchant_accounts(id, business_id) on delete restrict
);

create table if not exists public.pickup_manifest_items (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null,
  manifest_id uuid not null,
  manifest_stop_id uuid not null,
  order_id uuid not null references public.delivery_orders(id) on delete restrict,
  scan_status text not null default 'expected'
    check (scan_status in ('expected','scanned','missing','extra','damaged','wrong_parcel','rejected')),
  scanned_by uuid references auth.users(id) on delete set null,
  scanned_at timestamptz,
  discrepancy_note text,
  created_at timestamptz not null default now(),
  unique (manifest_id, order_id),
  foreign key (manifest_stop_id, business_id)
    references public.pickup_manifest_stops(id, business_id) on delete restrict,
  foreign key (manifest_id) references public.pickup_manifests(id) on delete restrict
);

create table if not exists public.pickup_discrepancies (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null,
  manifest_id uuid not null references public.pickup_manifests(id) on delete restrict,
  manifest_stop_id uuid references public.pickup_manifest_stops(id) on delete restrict,
  order_id uuid references public.delivery_orders(id) on delete restrict,
  discrepancy_type text not null
    check (discrepancy_type in ('missing','extra','damaged','wrong_parcel','count_mismatch','other')),
  description text not null,
  status text not null default 'open'
    check (status in ('open','under_review','resolved','waived')),
  resolution_note text,
  reported_by uuid references auth.users(id) on delete set null,
  resolved_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  resolved_at timestamptz
);

-- Append-only custody journal. Current holder is derived from the latest
-- confirmed event; corrections must be new compensating events.
create table if not exists public.parcel_custody_events (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null,
  order_id uuid not null references public.delivery_orders(id) on delete restrict,
  event_type text not null check (event_type in (
    'merchant_handover','pickup_accepted','sorting_received','sorting_completed',
    'rider_handover','rider_accepted','out_for_delivery','delivered',
    'delivery_failed','returned_to_sorting','returned_to_merchant',
    'custody_disputed','custody_corrected'
  )),
  actor_user_id uuid not null default auth.uid() references auth.users(id) on delete restrict,
  actor_role text not null check (actor_role in ('owner','admin','dispatcher','merchant_owner','merchant_manager','merchant_staff','rider','sorting_staff')),
  from_holder_type text check (from_holder_type in ('merchant','rider','sorting_center','customer','unknown')),
  from_holder_id uuid,
  to_holder_type text check (to_holder_type in ('merchant','rider','sorting_center','customer','unknown')),
  to_holder_id uuid,
  event_note text,
  scan_method text not null default 'manual' check (scan_method in ('qr','barcode','manual','system')),
  latitude double precision,
  longitude double precision,
  proof_reference text,
  idempotency_key text,
  occurred_at timestamptz not null default now(),
  recorded_at timestamptz not null default now(),
  metadata jsonb not null default '{}'::jsonb,
  foreign key (business_id) references public.delivery_businesses(id) on delete restrict,
  unique (business_id, idempotency_key)
);

create index if not exists pickup_requests_business_status_idx
  on public.merchant_pickup_requests(business_id, status, created_at desc);
create index if not exists pickup_manifests_business_date_idx
  on public.pickup_manifests(business_id, manifest_date desc);
create index if not exists pickup_manifests_rider_status_idx
  on public.pickup_manifests(rider_profile_id, status);
create index if not exists pickup_stops_manifest_idx
  on public.pickup_manifest_stops(manifest_id, stop_number);
create index if not exists pickup_items_order_idx
  on public.pickup_manifest_items(order_id);
create index if not exists pickup_discrepancies_open_idx
  on public.pickup_discrepancies(business_id, status, created_at desc);
create index if not exists custody_events_order_time_idx
  on public.parcel_custody_events(order_id, occurred_at desc, recorded_at desc);
create index if not exists custody_events_business_time_idx
  on public.parcel_custody_events(business_id, recorded_at desc);
create index if not exists custody_events_actor_idx
  on public.parcel_custody_events(actor_user_id, recorded_at desc);

-- Keep custody evidence immutable even if a future policy is accidentally widened.
create or replace function private.reject_custody_event_mutation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'Parcel custody events are append-only; create a compensating event instead.';
end;
$$;

drop trigger if exists parcel_custody_events_immutable on public.parcel_custody_events;
create trigger parcel_custody_events_immutable
before update or delete on public.parcel_custody_events
for each row execute function private.reject_custody_event_mutation();

-- Enable RLS on all new tables.
alter table public.merchant_accounts enable row level security;
alter table public.merchant_users enable row level security;
alter table public.rider_profiles enable row level security;
alter table public.merchant_pickup_requests enable row level security;
alter table public.pickup_manifests enable row level security;
alter table public.pickup_manifest_stops enable row level security;
alter table public.pickup_manifest_items enable row level security;
alter table public.pickup_discrepancies enable row level security;
alter table public.parcel_custody_events enable row level security;

-- Initial operator-member policies. These are intentionally not merchant/rider
-- self-service policies; least-privilege policies are a required next security gate.
do $$
declare t text;
begin
  foreach t in array array[
    'merchant_accounts','merchant_users','rider_profiles',
    'merchant_pickup_requests','pickup_manifests',
    'pickup_manifest_stops','pickup_manifest_items','pickup_discrepancies'
  ] loop
    execute format('drop policy if exists %I on public.%I', t || '_business_member_access', t);
    execute format(
      'create policy %I on public.%I for all to authenticated using (private.is_business_member(business_id)) with check (private.is_business_member(business_id))',
      t || '_business_member_access', t
    );
  end loop;
end $$;

create policy parcel_custody_events_business_read
  on public.parcel_custody_events for select to authenticated
  using (private.is_business_member(business_id));

create policy parcel_custody_events_actor_insert
  on public.parcel_custody_events for insert to authenticated
  with check (
    actor_user_id = (select auth.uid())
    and private.is_business_member(business_id)
    and exists (
      select 1 from public.delivery_orders o
      where o.id = parcel_custody_events.order_id and o.business_id = parcel_custody_events.business_id
    )
  );

revoke all on public.merchant_accounts, public.merchant_users, public.rider_profiles,
  public.merchant_pickup_requests, public.pickup_manifests,
  public.pickup_manifest_stops, public.pickup_manifest_items,
  public.pickup_discrepancies, public.parcel_custody_events from anon;

grant select, insert, update, delete on public.merchant_accounts, public.merchant_users,
  public.rider_profiles, public.merchant_pickup_requests, public.pickup_manifests,
  public.pickup_manifest_stops, public.pickup_manifest_items, public.pickup_discrepancies
  to authenticated;
grant select, insert on public.parcel_custody_events to authenticated;

commit;
