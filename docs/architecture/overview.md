# Mandalay Delivery — Architecture Overview

## Scale target and pilot

| Dimension | Pilot | Architecture target |
|---|---:|---:|
| Merchant shops | 3 | 100 |
| Riders | 2 | 50 |
| Daily parcel capacity per sorting batch | 15 | Configurable |
| City | Mandalay | Mandalay first; extensible |

The pilot is a deployment configuration, not a schema limitation. Do not hard-code a single shop or rider into the application.

## Application workspaces

- **Admin/Dispatch:** business setup, merchant and rider onboarding, pickup scheduling, manifest assignment, exceptions, routes, settlement oversight.
- **Merchant Portal:** parcel creation/import, pickup requests, manifest confirmation, parcel tracking, fees and COD statements.
- **Rider PWA:** assigned pickups/routes only, QR scan, handover confirmation, navigation, delivery proof, cash/COD reporting.
- **Sorting Workspace:** inbound scan, discrepancy handling, grouping by Way then Stop Number, outbound rider handover.

## Core domain boundaries

- Business tenant: the delivery operator.
- Merchant: a shop served by the operator.
- Rider: an individual authenticated user associated with the operator.
- Delivery order: one parcel shipment with sender, recipient, service, fee and COD details.
- Pickup request: a merchant request to collect one or more parcels.
- Pickup manifest: one rider's multi-shop pickup run.
- Manifest stop: one merchant visit within a manifest.
- Manifest item: one expected parcel at one shop stop.
- Custody event: immutable evidence of a parcel state/holder transition.

## Parcel chain of custody

Expected lifecycle:

1. Merchant creates parcel and marks it ready for pickup.
2. Dispatcher includes it in a pickup manifest and assigns a rider.
3. Rider scans the parcel at the merchant; expected/scanned/missing/extra counts reconcile.
4. Rider confirms custody; the event identifies the rider and source merchant.
5. Sorting staff scan inbound and take custody at the sorting centre.
6. Sorting staff complete Way/Stop sorting and record packing.
7. Delivery rider scans and accepts the outbound handover.
8. Rider records out-for-delivery and final delivered/failed/returned outcome.
9. Delivery proof and any exception are linked to the parcel history.

A parcel must not silently jump between holders. If a handover is disputed, record an exception and keep the previous confirmed holder until the handover is resolved.

## Event record requirements

Each custody event should capture:
- tenant/business and parcel/order
- action/event type
- authenticated actor user and role
- from-holder and to-holder (type and identifier)
- event time and server-recorded time
- optional GPS coordinates and scan method
- optional proof reference and structured metadata

Custody history is append-only. Corrections are represented by a compensating event, never by editing or deleting the original event.

## Scaling and reliability

- Use tenant-scoped UUID foreign keys and indexes.
- Keep operational writes transactional.
- Use idempotency keys for QR scan and handover requests to avoid duplicate events on poor mobile connections.
- Keep customer personal data out of logs and public repository fixtures.
- Add queues/background jobs for notifications, route optimization, and report generation as load requires.
- Do not rely on frontend checks for authorization; enforce access in PostgreSQL RLS and server-side business rules.

## Security gates before pilot

The existing database foundation has broad business-member policies. Before merchant and rider accounts are enabled, replace broad policies with least-privilege role/assignment rules and test cross-tenant, cross-merchant, and unassigned-rider access. The schema foundation alone does not mean those portals are production-safe.
