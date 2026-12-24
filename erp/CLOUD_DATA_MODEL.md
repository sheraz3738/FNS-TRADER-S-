# FNS ERP Cloud Data Model — Version 1

## Status and safety boundary
This is an implementation contract, not a live database migration. The existing root `firestore.rules`, `firebase.json`, POS/Admin collections and deployed security configuration are intentionally unchanged. ERP data will live only below `businesses/{businessId}`. Do not enable client writes until Emulator Suite tests and a controlled test-business rollout pass.

## Tenant structure
```
businesses/{businessId}
  members/{uid}
  branches/{branchId}
    stock/{productId}
    sales/{saleId}
    purchases/{purchaseId}
    expenses/{expenseId}
    cashbook/{entryId}
    dailyClosings/{closingId}
    transfers/{transferId}
  products/{productId}
  suppliers/{supplierId}
  customers/{customerId}
  auditLogs/{eventId}
  syncEvents/{eventId}
```

## Required record envelope
Every business record must include:
- `schemaVersion: 1`
- `businessId`, and `branchId` for branch-scoped records
- `createdAt`, `createdBy`, `updatedAt`, `updatedBy`
- `status` where lifecycle states apply
- `sourceSystem` and `sourceRecordId` for records imported from POS/Admin

Use server timestamps for authoritative audit timestamps. Never accept a role, owner UID, business ID, or branch assignment as authorization merely because the client supplied it.

## Identity and authorization
- Firebase Authentication establishes identity only.
- Access is granted by an active membership document at `businesses/{businessId}/members/{uid}`.
- Roles: platformAdmin, owner, admin, manager, staff. Membership is provisioned only by trusted Admin SDK functions.
- owner/admin are business-wide only when the membership record explicitly grants that role. Manager/staff must be assigned to specific active branch IDs.
- Staff permissions must be explicit allow-lists; a UI-hidden button is not a security control.
- A user must never create or update their own membership, role, permissions, or branchIds.

## Multi-device sync contract
- Firestore is the future shared source of truth; browser localStorage remains demo/cache only until a tested migration is approved.
- Every create/update/delete command must carry a stable client-generated `operationId` (UUID) and a `schemaVersion`.
- Trusted backend handlers must first resolve active tenant membership and branch scope using the shared read-only guard in `functions/authorization.js`, then store processed operation IDs and reject/replay duplicate commands safely. `functions/sync-operations.js` provides a transaction helper that hashes canonical JSON payloads, scopes operation markers to the tenant, and returns the original result for an identical retry; reuse with a changed actor or payload is rejected. A retry must not create a second sale, payment, stock movement, refund or cashbook row. The helper is not yet wired into production callable handlers.
- Stock changes must be ledgered as immutable movements with source document references. Do not sync a calculated stock number as the only record.
- Use server timestamps and explicit `updatedAt` ordering. Resolve concurrent edits with version checks; never silently overwrite a newer financial transaction.
- Keep audit events append-only. Corrections should be reversal/adjustment records, not destructive edits to posted transactions.
- Use pagination and branch-scoped queries; avoid downloading all businesses into every device.

## POS/Admin compatibility and migration
- Existing collections remain at their current paths: `products`, `orders`, `invoices`, `customers`, `app_settings`, `counters`, and `pos_workspaces`.
- Do not move, rename, delete, or bulk-copy existing POS/Admin documents as part of ERP setup.
- Integrate through a versioned adapter and explicit mapping table. Preserve original document IDs and add source references for traceability.
- First rollout: create a test business and test branch; validate two devices, offline/retry behaviour, duplicate prevention, permissions and backup/restore.
- Only after sign-off should production POS/Admin data be mapped into tenant records. Use a staged read-only comparison before enabling writes.

## Deployment gates
1. Review rules and run Firebase Emulator Suite tests for allowed and denied cases.
2. Confirm verified platform administrator and Firebase Auth users.
3. Provision a disposable test business and branch using callable functions.
4. Test cross-business, cross-branch, disabled-user and role-escalation denials.
5. Verify idempotent retries, audit trail, backup/restore and concurrent edits.
6. Deploy only the ERP rules after review; do not replace the existing root rules with a proposal.
7. Enable ERP cloud writes behind an explicit feature flag, then integrate POS/Admin separately.

## Current implementation status
- Existing POS/Admin Firestore rules are preserved.
- Trusted provisioning functions exist; member provisioning now validates the target Auth user, rejects disabled accounts and requires at least one valid branch.
- ERP screens still use browser localStorage. No cloud sync, data migration, or production deployment is enabled.


## Trusted handler authorization guard
- `functions/authorization.js` provides a read-only `authorizeErpBranch` guard for callable handlers.
- It requires an authenticated UID, active business, active membership, supported business role, and active branch.
- Owner/admin may access any active branch within their business. Manager/staff must have the requested branch in their membership `branchIds`.
- The guard is not yet wired into callable sales, purchase, stock or finance handlers; it does not itself write data.


## Transactional authorization wrapper
- `functions/authorized-operations.js` combines tenant/branch authorization with the idempotency marker in one Firestore transaction.
- Authorization is checked on every request, including duplicate retries, so a member whose access was revoked cannot replay a previously saved result.
- Owner/admin are allowed across active branches in their business. Manager/staff require both branch assignment and an explicit `permissions[permissionKey] === true` grant.
- The wrapper is a backend building block only. No callable sales, purchase, stock or finance endpoint is wired to it yet; the ERP browser screens remain localStorage demos.
- Any future `apply(tx, access)` callback must complete every required Firestore read before its first write. All financial/stock writes and the idempotency marker must remain in this same transaction.
