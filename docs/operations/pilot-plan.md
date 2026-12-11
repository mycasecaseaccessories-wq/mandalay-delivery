# Pilot Plan

## Pilot cohort

- 3 merchant shops
- 2 riders
- 1 sorting point
- Admin/dispatcher and sorting operator accounts controlled by the operator

## Pilot sequence

1. Onboard shops and verify their pickup addresses and contacts.
2. Onboard riders with individual accounts and vehicle/contact details.
3. Create sample parcels from each shop.
4. Generate a multi-shop pickup manifest and assign one rider.
5. Scan all parcels and reconcile missing/extra/damaged items before completing pickup.
6. Receive parcels at sorting and record the custody transfer.
7. Sort by Way, then Stop Number; scan-check the outbound batch.
8. Assign the delivery route to one rider and record rider acceptance.
9. Capture delivery proof or a structured failed-delivery reason.
10. Reconcile parcel counts, delivery fees, COD and merchant statement.

## Go-live gates

- [ ] Tenant isolation verified
- [ ] Merchant can only access its own parcels and statements
- [ ] Rider can only access assigned pickups, manifests, routes and parcels
- [ ] Sorting staff cannot change financial records
- [ ] Custody event update/delete blocked
- [ ] Duplicate scans are idempotent
- [ ] Missing/extra parcel workflow tested
- [ ] GPS is optional and permission-based
- [ ] Backup and restore tested
- [ ] Rider low-connectivity retry tested
- [ ] Customer proof and privacy controls tested

## Important

Do not load real customer data into test fixtures. Start with synthetic parcel data and only onboard the pilot cohort after role policies have passed.
