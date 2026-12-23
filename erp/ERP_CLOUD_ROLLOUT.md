# ERP Cloud Rollout Checklist

This checklist is mandatory before live ERP cloud data is enabled.

## Preserve production
- [ ] Export/backup Firestore and Authentication configuration.
- [ ] Confirm deployed rules match the current root `firestore.rules`.
- [ ] Never replace root rules with `erp/FIRESTORE_RULES_PROPOSAL.rules`.
- [ ] Keep existing POS/Admin top-level collections and paths unchanged.
- [x] Add an isolated Emulator config that points only to the ERP proposal rules.
- [x] Add automated allow/deny tests and a GitHub Actions workflow for those tests.

## Security test matrix
- [x] Unauthenticated user denied.
- [x] Active owner can read their business and branches.
- [x] Manager/staff limited to assigned active branches.
- [x] User cannot self-create membership or change role, permissions or branch assignments.
- [x] Unverified platform-admin email claim denied.
- [x] Cross-business and cross-branch reads/writes denied.
- [x] Client cannot create or modify audit events.
- [x] Client-side financial/stock writes denied until trusted posting handlers exist.
- [ ] Disabled Auth user cannot be provisioned (callable Functions integration test still required).

## Data integrity test matrix
- [ ] Duplicate operationId does not post duplicate sale/payment/stock movement.
- [ ] Concurrent edits detect stale versions.
- [ ] Posted transaction correction creates reversal/adjustment.
- [ ] Stock movement and cashbook posting are atomic on trusted backend.
- [ ] Device reconnect/retry does not duplicate writes.
- [ ] Backup restore tested on a disposable project.

## Release sequence
1. Run Firebase Emulator Suite tests in CI.
2. Verify test workflow passes on GitHub.
3. Add callable Functions integration tests for business/member provisioning.
4. Provision a disposable test business and two test users/devices.
5. Read-only comparison with POS/Admin records.
6. Deploy only ERP rules after review; do not replace the existing root rules.
7. Enable ERP writes behind a feature flag only after trusted posting handlers are implemented.
8. Integrate POS/Admin through a separate versioned adapter release.

No production deployment is authorized by this checklist or by merging these source changes.
