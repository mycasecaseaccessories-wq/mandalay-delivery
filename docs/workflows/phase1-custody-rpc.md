# Phase 1 — Custody RPC Contract

This document describes the current database RPC contract for the Core Parcel & Custody workflow. All calls require a valid authenticated Supabase session. The application must generate a fresh idempotency key per user action and reuse that same key for network retries of that action.

## Pickup: rider scans the shop parcel QR

### `public.scan_pickup_qr`

Arguments:
- `p_manifest_id` — assigned pickup manifest UUID.
- `p_qr_token` — opaque UUID from `parcel_labels.qr_token`.
- `p_idempotency_key` — unique per scan action, 8–128 characters.
- `p_scan_method` — `qr`, `barcode`, or `manual` (default `qr`).
- `p_latitude`, `p_longitude` — optional pair; both must be null or valid coordinate values.

Behavior:
- Resolves the QR token only if its parcel belongs to the authenticated rider's manifest.
- Checks active rider identity, manifest assignment, manifest stop, merchant ownership, and expected parcel status.
- Records the rider scan but does not transfer custody yet.
- Returns the handover status and parcel ID.
- A retry with the same key returns the original result.

### `public.confirm_shop_pickup_handover`

Arguments:
- `p_manifest_id`, `p_order_id` — parcel's assigned manifest and order.
- `p_idempotency_key` — unique per shop confirmation, 8–128 characters.
- `p_confirmed` — true to confirm; false to reject.
- `p_note` — required when rejecting.

Behavior:
- Only an active user of the parcel's owning merchant can confirm.
- Confirmation may arrive before or after the rider scan.
- Custody transfers only after both rider scan and shop confirmation are present.
- Rejection creates a discrepancy and leaves custody with the merchant.
- The resulting `merchant_handover` custody event is written once, atomically with order/manifest state updates.

## Pickup discrepancies

### `public.report_pickup_discrepancy`

Arguments:
- `p_manifest_id`
- `p_order_code` — expected order code or scanned reference.
- `p_discrepancy_type` — `missing`, `extra`, `damaged`, or `wrong_parcel`.
- `p_description`
- `p_idempotency_key` — 8–128 characters.
- `p_manifest_stop_id` — required for `extra` and `wrong_parcel`.

Behavior:
- Only the active rider assigned to the manifest can report.
- Missing/damaged reports must refer to an expected parcel on the manifest.
- Extra/wrong-parcel reports cannot relabel an already expected parcel as wrong.
- A discrepancy does not create a custody transfer.
- Direct authenticated INSERT into `pickup_discrepancies` is revoked; use this RPC.

## Sorting, rider handover, and delivery custody

### `public.record_parcel_custody_transition`

Arguments:
- `p_order_id`
- `p_event_type`
- `p_idempotency_key` — 8–128 characters.
- `p_route_id` — required for rider/route transitions.
- `p_scan_method` — `qr`, `barcode`, `manual`, or `system`.
- `p_latitude`, `p_longitude` — optional coordinate pair.
- `p_proof_reference` — required for `delivered`.
- `p_note` — required for `delivery_failed` and `custody_disputed`.

Supported event types:
- `sorting_received` — sorting/operator role accepts from current rider holder.
- `sorting_completed` — sorting/operator role completes the sorting-centre step.
- `rider_handover` — sorting/operator offers the parcel to the rider assigned to the route; the sorting centre remains the current holder until acceptance.
- `rider_accepted` — assigned rider accepts the pending handover; custody moves to that rider.
- `out_for_delivery` — assigned rider starts delivery.
- `delivered` — assigned rider completes delivery with a proof reference; custody moves to customer.
- `delivery_failed` — assigned rider records a reason; custody remains with rider.
- `returned_to_sorting` — assigned rider returns custody to the sorting centre.
- `returned_to_merchant` — sorting/operator role returns custody to the merchant.
- `custody_disputed` — authorized current holder/operator records a dispute without silently changing custody.

Every transition:
- Locks the parcel row to serialize competing custody changes.
- Derives actor role from trusted membership tables.
- Checks the current confirmed holder and assignment.
- Uses a unique idempotency key.
- Appends an immutable custody event and updates order state in one transaction.
- Rejects unsupported, out-of-order, unauthorized, or invalid-coordinate actions.

## Security and implementation notes

- Do not write directly to `parcel_custody_events`, `parcel_handover_confirmations`, or `pickup_discrepancies` from a client. Authenticated direct INSERT is revoked.
- Public RPC wrappers are SECURITY INVOKER. Privileged implementation routines are in the non-exposed `private` schema and validate `auth.uid()` and trusted assignments.
- Custody event UPDATE/DELETE is blocked. Corrections require a new compensating event.
- The QR token is an opaque identifier; do not encode customer phone, address, or COD data in it.
- The project currently has no Auth users or operational fixtures. End-to-end tests must be run with approved test identities before enabling live operations.
