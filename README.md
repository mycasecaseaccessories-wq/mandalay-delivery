# Mandalay Delivery

A multi-tenant, city-wide delivery platform for Mandalay, Myanmar.

## Product principles

- Designed from day one for **100 merchant shops and 50 riders**.
- Pilot configuration: **3 shops and 2 riders**.
- Every parcel has a traceable chain of custody from merchant handover to customer receipt.
- QR-based parcel identification and handover verification.
- Separate operational workspaces for Admin/Dispatch, Merchants, Riders, and Sorting.
- Business-scoped data isolation and role-based access control.

## Architecture

- Web/PWA: Next.js + TypeScript
- Data/Auth/Realtime: Supabase (PostgreSQL)
- Geospatial: PostGIS
- Deployment target: VPS; Vercel can be used for web previews if desired.

## Repository layout

- `apps/` — application workspaces (admin, merchant, rider, sorting)
- `packages/` — shared domain, database, QR, address, and routing code
- `supabase/migrations/` — database migrations
- `docs/` — architecture, workflows, security, and operations

## Unified development roadmap

The complete merged scope and phase-by-phase acceptance criteria are maintained in [docs/roadmap/master-development-roadmap.md](docs/roadmap/master-development-roadmap.md). This is the single source of truth for the full platform scope.

## Phase 1 API contract

See [Phase 1 Custody RPC Contract](docs/workflows/phase1-custody-rpc.md) for the current authenticated RPC arguments, state transitions, idempotency rules, and client integration requirements.

## Phase 1 implementation progress

Pickup handover transaction foundation has been added to the Supabase project:
- Manifest-scoped QR token resolution and rider scan RPC: `public.scan_pickup_qr` (with `public.scan_pickup_parcel` as the validated internal order-ID entry point).
- Merchant/shop handover confirmation RPC: `public.confirm_shop_pickup_handover`.
- Rider discrepancy reporting RPC: `public.report_pickup_discrepancy` for missing, extra, damaged, and wrong parcels.
- Custody transition RPC: `public.record_parcel_custody_transition` for sorting receipt/completion, sorting-to-rider handover offer and rider acceptance, out-for-delivery, delivered, failed, return-to-sorting, return-to-merchant, and custody disputes.
- A parcel's custody changes from merchant to the assigned pickup rider only after both confirmations succeed.
- Handover confirmation rows are protected by RLS and cannot be written directly by authenticated clients.
- Custody journal direct INSERT/UPDATE/DELETE is revoked from authenticated clients; custody writes are routed through validated RPC code.
- Scan and shop-confirmation requests use separate idempotency keys; retry lookup remains available after later manifest status changes.
- Actor roles are derived from trusted membership tables; unauthenticated or unrecognized actors fail closed.

Verification completed:
- Migration history includes the pickup handover transaction, read-policy consolidation, fail-closed role validation, and retry-idempotency hardening.
- Public RPCs are executable by authenticated users and not by anon.
- Internal actor-role and finalization helpers are not directly executable by authenticated users.
- Authenticated clients cannot directly insert custody events or handover rows.
- Unauthenticated RPC and actor-helper guard checks passed.
- Supabase linter currently reports 17 pre-existing performance warnings about multiple permissive RLS policies on other operational tables; the new handover table uses one consolidated SELECT policy.

Still incomplete in Phase 1:
- Real-account end-to-end tests for rider and merchant identities (no pilot identities have been provisioned).
- Real-account end-to-end tests for missing / extra / damaged / wrong-parcel reporting.
- Real-account end-to-end tests for sorting-centre receipt and sorting-to-delivery-rider custody transactions.
- Real-account end-to-end tests for delivery outcome and proof-of-delivery custody transactions.
- Full concurrency, rollback, cross-tenant, and retry integration tests.
- Frontend scan and confirmation workflows.

Current test-data state: the project has no Auth users, delivery business, merchants, riders, parcels, or manifests yet. No real or fabricated pilot accounts have been created.

Do not mark Phase 1 complete or onboard live users until the remaining items and real-role tests pass.

## Current implementation status

Implemented and applied to the separate `mandalay-delivery` Supabase project:
- Merchant accounts and merchant-user memberships.
- Individual rider profiles and route-to-rider assignment field.
- Multi-shop pickup requests, manifests, stops, manifest items, and discrepancy records.
- Tenant-consistent foreign keys across manifests, stops, orders, and custody records.
- Append-only parcel custody journal with actor identity, holder transition, scan method, GPS/proof fields, idempotency key, and server-recorded timestamp.
- `parcel_current_custody` security-invoker view to derive the latest known holder.
- Initial operator, merchant-self, and assigned-rider RLS policies.

Not yet complete: frontend applications, invitation/auth onboarding, rider scan/manifest transition RPCs, full sorting workflows, financial settlement, automated tests with real role accounts, and production deployment. Do not onboard live merchant/rider accounts until the remaining access-control and workflow tests pass.

## Pilot acceptance criteria

1. Three separate merchant accounts can submit parcels.
2. Two individual riders can be assigned pickup and delivery work.
3. Multi-shop pickup manifests reconcile expected, scanned, missing, and extra parcels.
4. Every custody handover records actor, timestamp, action, and optional GPS coordinates.
5. A parcel's current holder can be derived from its event history.
6. Unauthorized merchant/rider access is blocked by database policies, not merely hidden in the UI.

## Security

Never commit Supabase service-role keys, database passwords, bot tokens, or private customer data. Public repository means source code and documentation are public; secrets must remain in environment variables and secret stores.
