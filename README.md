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
