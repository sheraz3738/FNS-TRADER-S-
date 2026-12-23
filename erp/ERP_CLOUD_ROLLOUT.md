# ERP Cloud Rollout Checklist

This checklist is mandatory before live ERP cloud data is enabled.

## Preserve production
- [ ] Export/backup Firestore and Authentication configuration.
- [ ] Confirm the deployed rules match the current root `firestore.rules`.
- [ ] Do not replace root rules with `erp/FIRESTORE_RULES_PROPOSAL.rules`.
- [ ] Keep existing POS/Admin top-level collections and paths unchanged.

## Security test matrix
- [ ] Unauthenticated user denied.
- [ ] Authenticated user without membership denied.
- [ ] Active owner limited to their own business.
- [ ] Manager/staff limited to assigned active branches.
- [ ] User cannot self-create membership or change role, permissions or branch assignments.
- [ ] Disabled Auth user cannot be provisioned.
- [ ] Cross-business and cross-branch reads/writes denied.
- [ ] Audit events cannot be edited or deleted by clients.

## Data integrity test matrix
- [ ] Duplicate operationId does not post duplicate sale/payment/stock movement.
- [ ] Concurrent edits detect stale versions.
- [ ] Posted transaction correction creates reversal/adjustment.
- [ ] Stock movement and cashbook posting are atomic on trusted backend.
- [ ] Device reconnect/retry does not duplicate writes.
- [ ] Backup restore tested on a disposable project.

## Release sequence
1. Firebase Emulator Suite tests.
2. Disposable test business and two test users/devices.
3. Read-only comparison with POS/Admin records.
4. ERP-only rules deployment after review.
5. Enable ERP writes behind feature flag.
6. POS/Admin adapter integration in a separate release.

No production deployment is authorized by this checklist or by merging these source changes.
