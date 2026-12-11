# Mandalay Delivery — Unified Master Development Roadmap

This document merges the Core Parcel & Custody plan, the five-phase Development Roadmap, and the seven additional platform capabilities into one dependency-ordered delivery plan. It is the single source of truth for implementation scope and completion gates.

## Product targets

- Architecture target: 100 merchant shops and 50 riders.
- Initial pilot: 3 shops, 2 riders, and 1 sorting point.
- City rollout: Mandalay first.
- Every parcel must have an auditable chain of custody from merchant handover to customer receipt.
- Repository remains public. Never commit secrets, production credentials, or real customer data.

## Delivery rules

1. Complete one phase and its acceptance tests before starting the next phase.
2. A phase is not complete merely because its schema exists; database, backend logic, user workflow, integration, security, and tests must pass.
3. Reuse existing Supabase/PostGIS foundations and current custody schema. Do not create duplicate systems for overlapping features.
4. All custody-changing operations must be server-validated, transactional, and idempotent.
5. Pilot with synthetic data first. Enable real merchant/rider accounts only after role isolation and workflow tests pass.

## Phase 1 — Core Parcel Identity, QR Scan & Chain of Custody

Scope:
- Parcel identity and unique tracking reference.
- QR scan validation for expected parcels and authorized actors.
- Pickup manifest and shop-stop reconciliation: expected, scanned, missing, extra, damaged, and wrong parcel.
- Rider pickup acceptance and merchant/shop confirmation.
- Sorting-centre inbound receipt and custody acceptance.
- Outbound sorting-to-delivery-rider handover and rider acceptance.
- Delivery completion, failed delivery, return, and exception events.
- Duplicate scan protection with idempotency keys.
- Append-only custody history; compensating events for corrections.
- Current-holder derivation and disputed-handover handling.

Acceptance:
- Every transition validates tenant, parcel, assignment, current holder, actor role, and allowed state.
- Handover writes and state changes commit atomically or not at all.
- Repeated requests do not create duplicate custody transitions.
- Unauthorized, out-of-order, cross-tenant, or unassigned-rider transitions are rejected.
- History identifies actor, source/destination holder, action, and trusted server timestamp.
- Automated tests cover successful, duplicate, invalid, concurrent, and rollback cases.

## Phase 2 — Address Intelligence (Mandalay)

Scope:
- Township, ward, street/road, street-number, and landmark reference data.
- Street-number and address parser.
- Address normalization and recognition, including Burmese and English input variants where data supports them.
- Address validation, incomplete/ambiguous address flags, and manual correction.
- Search by township, ward, street, landmark, and normalized address.
- Geocoding-ready address records and GPS coordinate association.
- Data import/curation workflow with source and confidence metadata.

Acceptance:
- Reference data has stable identifiers and deduplication rules.
- Parser returns structured components and confidence/ambiguity indicators rather than silently guessing.
- Invalid or incomplete addresses are flagged for correction.
- Representative Mandalay address fixtures pass Burmese/English and edge-case tests.
- Data provenance and update process are documented.

## Phase 3 — Map Integration & GPS Validation

Scope:
- Map provider integration behind a replaceable adapter.
- Map pin creation, editing, and parcel/customer location management.
- Address-to-coordinate association and coordinate validation.
- GPS accuracy, permission, and timestamp checks.
- Rider live-location capture with privacy and retention controls.
- Pickup, sorting, and delivery GPS evidence where appropriate.
- Custom route start point: current GPS, saved location, office, or manually selected point.

Acceptance:
- Invalid or low-accuracy coordinates are flagged, not treated as verified.
- Location permissions are explicit; GPS is optional where operationally possible.
- Map pins remain linked to the correct tenant and parcel/order.
- Location history and access are appropriately restricted.

## Phase 4 — Map Pin Management, Automatic Clustering & Zone Assignment

Scope:
- Nearby parcel clustering using validated coordinates and road/geographic constraints.
- Way/zone assignment and configurable boundaries.
- Stop grouping and stop-number assignment.
- Manual override, merge, split, and reassign controls.
- Re-clustering when new parcels arrive or addresses change.
- Sorting view organized by Way, then Stop Number.

Acceptance:
- Clusters are tenant- and service-area-scoped.
- Missing or uncertain coordinates are excluded or sent to manual review.
- Manual changes are audited and are not silently overwritten.
- Cluster quality is checked against representative Mandalay test data.

## Phase 5 — Automatic Route Optimization Engine

Scope:
- Road-network-based route planning, not straight-line-only ordering.
- Stop sequence optimization.
- Rider capacity and parcel/vehicle constraints.
- Multi-rider batch routing and instant routing for urgent additions.
- Custom start point and optional end point.
- Manual stop reordering and route adjustment.
- Dynamic re-routing when a stop is added, cancelled, blocked, or failed.
- Route assignment and version/history tracking.

Acceptance:
- Route results respect assigned rider, service zone, stop constraints, and configured capacity.
- Manual adjustments are preserved and audited.
- Batch and instant modes are tested.
- Fallback behavior is defined when road data or routing provider is unavailable.
- Optimization quality and runtime are benchmarked on pilot and scale-sized synthetic datasets.

## Phase 6 — QR Label, Parcel Sorting & Packing Assistant

Scope:
- QR and barcode generation tied to the canonical parcel identity.
- Printable label layouts for supported thermal label sizes/printers.
- Single and batch label printing, reprint audit, and print status.
- Sorting inbound scan and parcel verification.
- Packing lists by Way and Stop Number.
- Bag/container identification and parcel-to-container assignment.
- Packing checklist and outbound verification.
- Missing, extra, damaged, and wrong-parcel detection.
- Sorting-to-rider handover using the Phase 1 custody transaction.

Acceptance:
- Printed QR resolves to exactly one parcel and does not expose private customer data.
- Reprints do not create new parcel identities.
- Packed contents reconcile against the expected manifest.
- Outbound rider acceptance is required before custody changes.

## Phase 7 — Authentication, Invitations & Role Security

Scope:
- Secure login/session lifecycle.
- Admin, dispatcher, merchant/shop, rider, and sorting-staff roles.
- Admin-issued invitations, activation, suspension, and offboarding.
- Merchant-user and rider-profile linking.
- Least-privilege permissions and tenant/assignment isolation.
- Audit logs for administrative access and role changes.

Acceptance:
- Real test accounts verify allowed and denied access for every role.
- Cross-tenant, cross-merchant, unassigned-rider, suspended-user, and privilege-escalation tests pass.
- Service-role credentials remain server-side only.
- No live pilot onboarding until all security gates pass.

## Phase 8 — Admin & Dispatch Dashboard

Scope:
- Manage up to 100 shops and 50 riders without hard-coded limits.
- Shop, rider, staff, service-zone, and sorting-point management.
- Parcel, pickup, manifest, exception, cluster, route, and delivery oversight.
- Assignment and operational controls.
- Search, filters, dashboards, reports, and audit history.

Acceptance:
- Role-protected workflows operate against real database permissions.
- Pagination, filtering, and indexes support scale-sized test data.
- Admin actions are audited.

## Phase 9 — Merchant Portal

Scope:
- Merchant login and profile.
- Single and bulk parcel registration.
- Address entry, recognition, validation, and map pin correction.
- Pickup request and pickup readiness.
- QR label access/printing.
- Parcel status and custody timeline.
- Shop confirmation and discrepancy reporting.
- Delivery fee, COD, and merchant statement views.

Acceptance:
- A merchant can access only its own parcels, requests, labels, and statements.
- Invalid addresses and duplicate parcel submissions are handled safely.
- Merchant confirmations are attributable and auditable.

## Phase 10 — Rider PWA & Delivery Operations

Scope:
- Mobile-first installable Rider PWA.
- Assigned pickup manifests, routes, and parcel lists.
- QR scanning, pickup acceptance, sorting handover, and delivery handover.
- Map navigation / Google Maps deep-link integration where supported.
- Live tracking with consent and operational controls.
- Delivered, failed, rescheduled, and returned outcomes.
- Customer OTP and/or photo/signature proof with privacy controls.
- COD collection, reconciliation, and reporting.
- Offline queue, retry, idempotent sync, and conflict handling.
- Dynamic re-routing and daily rider reports.

Acceptance:
- Rider sees only assigned work.
- Offline retries do not duplicate scans, payments, or custody events.
- Delivery proof is linked to the correct parcel and protected from unauthorized access.
- COD totals reconcile with parcel and merchant records.

## Phase 11 — Sorting Workspace & Operational Reporting

Scope:
- Dedicated sorting dashboard for inbound, discrepancy, Way/Stop sorting, packing, and outbound handover.
- Sorting staff permissions separated from financial administration.
- Daily parcel, pickup, route, delivery, exception, and COD reports.
- Operational export and reconciliation tools.

Acceptance:
- Sorting staff cannot modify financial or unrelated tenant records.
- Every physical handover is reflected in custody history.
- Daily counts reconcile across pickup, sorting, dispatch, and delivery.

## Phase 12 — End-to-End Pilot

Pilot cohort:
- 3 shops, 2 riders, 1 sorting point.
- Admin/dispatcher and sorting operator accounts.
- Synthetic data first; real customer data only after go-live approval.

Test:
- Merchant parcel creation through customer receipt/failed delivery.
- Multi-shop pickup and manifest reconciliation.
- QR printing, scanning, duplicate/offline retries.
- Address recognition, GPS validation, clustering, route assignment.
- Sorting, packing, rider handover, proof of delivery, and COD.
- Role isolation, backup/restore, low-connectivity behavior, and operational recovery.

Acceptance:
- All pilot go-live gates in `docs/operations/pilot-plan.md` pass.
- No unresolved critical security issues.
- Known warnings and limitations are documented with an owner and mitigation.
- Pilot results and fixes are recorded before production rollout.

## Phase 13 — VPS Production Deployment & Scale Readiness

Scope:
- Production VPS provisioning and hardened runtime.
- Domain, DNS, SSL/TLS, reverse proxy, and deployment pipeline.
- Separate production secrets and environment configuration.
- Database backup schedule, restore drills, and retention policy.
- Monitoring, alerting, logs, uptime, and error tracking.
- Database/index and application performance checks.
- Rollback, incident response, and recovery documentation.
- Scale tests for 100 shops and 50 riders with representative parcel volume.

Acceptance:
- Deployment and rollback are repeatable.
- Backup restoration is demonstrated, not merely configured.
- No secrets are present in the public repository or client bundle.
- Scale tests meet agreed operational response-time and reliability targets.

## Phase 1 live implementation update (2026-12-12)

The following database/backend components have now been implemented in the Supabase project and committed as migrations:
- Two-party pickup handover: assigned rider QR scan plus owning shop confirmation are both required before custody moves from merchant to rider.
- Manifest-scoped QR token resolution through `parcel_labels.qr_token`.
- Idempotent scan and shop-confirmation replay handling.
- Rider discrepancy reporting for missing, extra, damaged, and wrong parcels.
- Custody transition RPCs for sorting receipt/completion, sorting-to-rider handover offer, rider acceptance, out-for-delivery, delivered, failed, return-to-sorting, return-to-merchant, and custody disputes.
- Direct authenticated INSERT is revoked for custody events, handover confirmations, and pickup discrepancies; validated RPCs perform these writes.
- Handover state is RLS-protected with a consolidated read policy.

Verification so far:
- Four public RPCs plus the manifest-scoped QR scan entry point are installed.
- Security-contract SQL assertions pass, including unauthenticated-call rejection and direct-write privilege checks.
- Supabase security/performance/health checks complete; 17 existing performance warnings remain on other operational tables.

Still required before Phase 1 can be marked complete:
- Authenticated end-to-end tests with separate merchant, rider, sorting-staff, and operator identities.
- Concurrency tests for simultaneous scan/confirmation and competing custody transitions.
- Full missing/extra/damaged/wrong parcel scenario tests.
- Delivery proof integration and operational UI integration.
- Review/fix any issues found by those tests.

The project currently has no Auth users, business, merchant, rider, parcel, or manifest records. No live or fabricated pilot identities have been created. Do not onboard production users until Phase 1 security and workflow acceptance tests pass.

## Existing foundation — status snapshot

The separate Supabase project `mandalay-delivery` already has eight recorded migrations, baseline PostGIS/schema foundations, merchant/rider/manifest/custody tables, role-scoped RLS foundations, immutable custody-event triggers, and a security-invoker current-custody view.

This is a database foundation only. Transactional scan/handover RPCs, complete RLS verification with real test identities, street reference data, map/routing integrations, application workspaces, end-to-end workflows, pilot, and production deployment remain incomplete until individually implemented and tested.

## Scope coverage checklist

- [x] Core parcel and custody architecture
- [x] QR scan and duplicate protection scope
- [x] Mandalay township/street/landmark/address intelligence
- [x] Map pins and GPS validation
- [x] Nearby clustering, zones, Way and Stop grouping
- [x] Road-based routing, stop sequence, batch/instant routing, manual adjustment
- [x] QR generation, thermal printing, packing lists, missing-parcel detection
- [x] Packing assistant and container tracking
- [x] Authentication, invitations, role-based access
- [x] Admin dashboard for 100 shops / 50 riders
- [x] Merchant portal and statements
- [x] Rider PWA, navigation, tracking, offline sync, proof, COD
- [x] Sorting dashboard and handover
- [x] Daily reports and operational reconciliation
- [x] 3-shop / 2-rider pilot
- [x] VPS, domain, SSL, backup, monitoring, restore and scale testing
