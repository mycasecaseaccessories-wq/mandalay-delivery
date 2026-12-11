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

## Current implementation status

The Supabase database foundation exists in the separate `mandalay-delivery` project. The next implementation slice adds merchant/rider identities, pickup manifests, and append-only parcel custody events. UI applications and production deployment are not yet complete.

## Pilot acceptance criteria

1. Three separate merchant accounts can submit parcels.
2. Two individual riders can be assigned pickup and delivery work.
3. Multi-shop pickup manifests reconcile expected, scanned, missing, and extra parcels.
4. Every custody handover records actor, timestamp, action, and optional GPS coordinates.
5. A parcel's current holder can be derived from its event history.
6. Unauthorized merchant/rider access is blocked by database policies, not merely hidden in the UI.

## Security

Never commit Supabase service-role keys, database passwords, bot tokens, or private customer data. Public repository means source code and documentation are public; secrets must remain in environment variables and secret stores.
