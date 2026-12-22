# FNS ERP Cloud Data Model (Implementation Plan)

## Status
This document defines the proposed Firestore structure and permission boundary. It is not a live deployment. Existing POS/Admin rules and records remain unchanged.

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
  products/{productId}
  suppliers/{supplierId}
  customers/{customerId}
  auditLogs/{eventId}
```

## Required fields
- Business document: name, businessType, status, createdAt, createdBy.
- Member document: uid, role, branchIds, permissions, status, createdAt.
- Branch document: name, city, status, createdAt.
- Every branch-scoped transaction: businessId, branchId, createdAt, createdBy, updatedAt, updatedBy.
- Every stock-changing transaction must keep a reference to its source document and use a transaction/batch on the trusted backend to prevent duplicate stock changes.

## Roles
- platformAdmin: trusted FNS platform operator; provisions businesses and memberships.
- owner: full access within one business, once provisioned by platformAdmin.
- admin: manages allowed business operations and members only through a trusted server workflow.
- manager: operational access only to assigned branches.
- staff: only explicitly granted actions in assigned branches.

## Security rules
Firestore rules must check membership from the server-side document at:
`businesses/{businessId}/members/{request.auth.uid}`.
Never rely on a businessId or role supplied only by the client. A user cannot create their own membership, grant themselves owner/admin, expand their branchIds, or change their permissions. Membership provisioning must be performed by a trusted Admin SDK backend or the existing platform administrator.

## Existing system compatibility
- Keep current top-level collections (products, orders, invoices, customers, app_settings, counters and pos_workspaces) working under their existing rules.
- New ERP records use the businesses/{businessId}/... namespace.
- Do not copy/migrate live POS records until field mapping, duplicate handling, branch assignment and rollback have been tested.
- Do not enable two-way sync until idempotency keys and audit logs are implemented.

## Rollout gates
1. Review and test proposed rules in Firebase Emulator Suite.
2. Confirm Firebase Authentication providers and provision the first platform administrator securely.
3. Provision one test business and test users through trusted Admin SDK.
4. Test cross-business and cross-branch denial cases.
5. Only then deploy rules and enable cloud writes.
6. Integrate POS/Admin through a versioned adapter, then migrate/dual-read in a controlled test.

## Explicitly not live yet
No cloud writes, cloud sync, staff invitations, branch transfers, accounting ledger, or POS/Admin integration are enabled by this proposal.
