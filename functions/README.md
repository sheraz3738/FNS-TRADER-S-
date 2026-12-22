# FNS ERP trusted provisioning backend

This folder contains callable Firebase Functions for trusted tenant provisioning.

## Functions
- `provisionErpBusiness`: platform-admin-only creation of a business, its first branch, and the platform-provisioned owner membership.
- `provisionErpMember`: platform-admin-only creation of an admin, manager, or staff membership with validated branch IDs.

Both functions use Firebase Admin SDK on the server, verify the signed-in account's email and `email_verified` claim, validate input, and write an audit event. Clients cannot choose their own role through these functions.

## Important deployment gates
- These functions are source code only; they have not been deployed.
- Cloud Functions deployment may require the Firebase project to be on the Blaze billing plan.
- The current production `firestore.rules` remains selected by `firebase.json` and is unchanged.
- Do NOT deploy `erp/FIRESTORE_RULES_PROPOSAL.rules` as production rules. It is not a complete standalone ruleset and needs Emulator Suite tests and security review.
- The ERP web UI does not call these functions yet; no cloud ERP records are being written by the browser.
- Before enabling cloud reads/writes, add and run emulator tests, review role/branch permissions, and integrate the UI with callable functions and Firestore using the tenant-aware rules.
- Do not put service-account JSON, private keys, passwords, or deploy tokens in this repository.

## Local checks
From the repository root:
```sh
cd functions
npm install
npm run lint
```

Then use Firebase CLI and the project's authorized deployment account only after the security gates above are complete.
