# FNS ERP — Foundation

This is a separate ERP workspace. It does not replace or modify the existing FNS POS/Admin applications.

## Phase 1 scope
- Responsive dashboard for mobile and desktop.
- Business and branch management interface.
- Tenant-aware data model documented for future cloud integration.
- Integration boundary for existing POS/Admin apps.

## Important status
The current screen is a frontend prototype. Business/branch entries are stored only in this browser for demonstration. It is not yet connected to Firebase or a production database, and it must not be used for live financial or stock records.

## Planned production architecture
- Firebase Authentication for user identity.
- Firestore documents partitioned by business and branch.
- Server-enforced role and tenant permissions (never trust client-side filtering).
- Audit trail for stock, purchase, sales, cash and account changes.
- POS/Admin integration through a versioned shared data contract.
- Backup/export and consolidated reports.

## Data model direction
- businesses/{businessId}
- businesses/{businessId}/branches/{branchId}
- businesses/{businessId}/members/{userId}
- businesses/{businessId}/products/{productId}
- businesses/{businessId}/branches/{branchId}/stock/{stockId}
- businesses/{businessId}/branches/{branchId}/sales/{saleId}
- businesses/{businessId}/branches/{branchId}/purchases/{purchaseId}
- businesses/{businessId}/branches/{branchId}/expenses/{expenseId}
- businesses/{businessId}/auditLogs/{eventId}

Every business-owned record must carry a businessId; branch-scoped records must also carry a branchId. Production security rules and trusted server-side validation are required before enabling writes.

## Cloud rollout safety
See [CLOUD_DATA_MODEL.md](CLOUD_DATA_MODEL.md) and [ERP_CLOUD_ROLLOUT.md](ERP_CLOUD_ROLLOUT.md). Existing POS/Admin Firestore rules and collections must remain unchanged. ERP cloud writes are not enabled.

## Run locally
Open index.html in a modern browser. No build step is required for this prototype.
