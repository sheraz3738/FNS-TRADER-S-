"use strict";

const {validateSyncOperation, SyncOperationError} = require("./sync-operations");
const {ErpAuthorizationError} = require("./authorization");

function assertAccess({business, member, branch, uid, businessId, branchId, permission}) {
  if (!business || business.status !== "active") {
    throw new ErpAuthorizationError("permission-denied", "The ERP business is missing or inactive.");
  }
  if (!member || member.uid !== uid || member.status !== "active") {
    throw new ErpAuthorizationError("permission-denied", "Active ERP membership is required.");
  }
  if (!["owner", "admin", "manager", "staff"].includes(member.role)) {
    throw new ErpAuthorizationError("permission-denied", "This ERP role cannot access branch operations.");
  }
  if (!branch || branch.status !== "active") {
    throw new ErpAuthorizationError("permission-denied", "The requested branch is missing or inactive.");
  }
  if (member.role !== "owner" && member.role !== "admin") {
    if (!Array.isArray(member.branchIds) || !member.branchIds.includes(branchId)) {
      throw new ErpAuthorizationError("permission-denied", "This member is not assigned to the requested branch.");
    }
    if (typeof permission !== "string" || !permission.trim() ||
        !member.permissions || member.permissions[permission] !== true) {
      throw new ErpAuthorizationError("permission-denied", "This member does not have the required permission.");
    }
  }
  return Object.freeze({
    uid, businessId, branchId, role: member.role,
    permissions: member.permissions && typeof member.permissions === "object" ? member.permissions : {}
  });
}

/**
 * Execute a tenant-authorized, idempotent mutation.
 * Authorization is rechecked even on duplicate retries, in the same transaction
 * as the operation marker. apply(tx, access) must finish all Firestore reads
 * before its first write.
 */
async function runAuthorizedIdempotentOperation({
  db, businessId, branchId, actorUid, operationId, schemaVersion = 1,
  payload, createdAt, permission, apply
}) {
  if (!db || typeof db.doc !== "function" || typeof db.runTransaction !== "function") {
    throw new ErpAuthorizationError("internal", "A Firestore database is required.");
  }
  if (typeof actorUid !== "string" || !actorUid.trim() || actorUid.length > 128 || actorUid.includes("/")) {
    throw new ErpAuthorizationError("unauthenticated", "A valid authenticated actor UID is required.");
  }
  if (typeof businessId !== "string" || !businessId.trim() || businessId.length > 128 || businessId.includes("/") ||
      typeof branchId !== "string" || !branchId.trim() || branchId.length > 128 || branchId.includes("/")) {
    throw new ErpAuthorizationError("invalid-argument", "Valid businessId and branchId are required.");
  }
  if (typeof apply !== "function" || createdAt === undefined) {
    throw new ErpAuthorizationError("invalid-argument", "createdAt and an apply(tx, access) function are required.");
  }

  let payloadHash;
  try {
    payloadHash = validateSyncOperation({businessId, actorUid, operationId, schemaVersion, payload});
  } catch (error) {
    throw error;
  }

  const businessRef = db.doc("businesses/" + businessId);
  const memberRef = db.doc("businesses/" + businessId + "/members/" + actorUid);
  const branchRef = db.doc("businesses/" + businessId + "/branches/" + branchId);
  const operationRef = db.doc("businesses/" + businessId + "/syncEvents/" + operationId);

  return db.runTransaction(async (tx) => {
    const [operationSnap, businessSnap, memberSnap, branchSnap] = await Promise.all([
      tx.get(operationRef), tx.get(businessRef), tx.get(memberRef), tx.get(branchRef)
    ]);
    const access = assertAccess({
      business: businessSnap.exists ? businessSnap.data() : null,
      member: memberSnap.exists ? memberSnap.data() : null,
      branch: branchSnap.exists ? branchSnap.data() : null,
      uid: actorUid, businessId, branchId, permission
    });

    if (operationSnap.exists) {
      const saved = operationSnap.data();
      if (saved.actorUid !== actorUid || saved.payloadHash !== payloadHash ||
          saved.businessId !== businessId || saved.schemaVersion !== schemaVersion) {
        throw new SyncOperationError("already-exists", "This operationId was already used for a different actor or payload.");
      }
      return {duplicate: true, result: saved.result};
    }

    const result = await apply(tx, access);
    tx.create(operationRef, {
      operationId, businessId, actorUid, schemaVersion, payloadHash,
      status: "completed", result, createdAt
    });
    return {duplicate: false, result};
  });
}

module.exports = {runAuthorizedIdempotentOperation};
