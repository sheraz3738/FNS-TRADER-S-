"use strict";

const {createHash} = require("node:crypto");

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

class SyncOperationError extends Error {
  constructor(code, message) {
    super(message);
    this.name = "SyncOperationError";
    this.code = code;
  }
}

function canonicalJson(value) {
  if (value === null || typeof value === "string" || typeof value === "boolean") {
    return JSON.stringify(value);
  }
  if (typeof value === "number") {
    if (!Number.isFinite(value)) throw new SyncOperationError("invalid-argument", "Payload numbers must be finite.");
    return JSON.stringify(value);
  }
  if (Array.isArray(value)) return "[" + value.map(canonicalJson).join(",") + "]";
  if (value && typeof value === "object") {
    const prototype = Object.getPrototypeOf(value);
    if (prototype !== Object.prototype && prototype !== null) {
      throw new SyncOperationError("invalid-argument", "Payload must contain plain JSON objects only.");
    }
    return "{" + Object.keys(value).sort().map((key) =>
      JSON.stringify(key) + ":" + canonicalJson(value[key])
    ).join(",") + "}";
  }
  throw new SyncOperationError("invalid-argument", "Payload must be valid JSON data.");
}

function hashSyncPayload(payload) {
  return createHash("sha256").update(canonicalJson(payload)).digest("hex");
}

function validateSyncOperation({businessId, actorUid, operationId, schemaVersion, payload}) {
  if (typeof businessId !== "string" || !businessId.trim() || businessId.length > 128) {
    throw new SyncOperationError("invalid-argument", "A valid businessId is required.");
  }
  if (typeof actorUid !== "string" || !actorUid.trim() || actorUid.length > 128) {
    throw new SyncOperationError("unauthenticated", "A valid authenticated actor UID is required.");
  }
  if (typeof operationId !== "string" || !UUID_PATTERN.test(operationId)) {
    throw new SyncOperationError("invalid-argument", "operationId must be a UUID.");
  }
  if (schemaVersion !== 1) {
    throw new SyncOperationError("failed-precondition", "Unsupported sync schemaVersion.");
  }
  return hashSyncPayload(payload);
}

/**
 * Run a business mutation and its idempotency marker in one Firestore transaction.
 * operationRef must point below businesses/{businessId}/syncEvents/{operationId}.
 * apply(tx) must perform all required reads before its first write and return a
 * Firestore-serializable result. createdAt should be FieldValue.serverTimestamp().
 */
async function runIdempotentOperation({
  db, operationRef, businessId, actorUid, operationId, schemaVersion = 1,
  payload, createdAt, apply
}) {
  const payloadHash = validateSyncOperation({
    businessId, actorUid, operationId, schemaVersion, payload
  });
  if (!db || typeof db.runTransaction !== "function" || !operationRef ||
      typeof operationRef.get !== "function" || typeof operationRef.path !== "string" ||
      !operationRef.path.startsWith("businesses/" + businessId + "/syncEvents/") ||
      !operationRef.path.endsWith("/" + operationId)) {
    throw new SyncOperationError("invalid-argument", "operationRef must be the tenant sync event document for this operation.");
  }
  if (createdAt === undefined || typeof apply !== "function") {
    throw new SyncOperationError("invalid-argument", "createdAt and an apply(tx) function are required.");
  }

  return db.runTransaction(async (tx) => {
    const existing = await tx.get(operationRef);
    if (existing.exists) {
      const saved = existing.data();
      if (saved.actorUid !== actorUid || saved.payloadHash !== payloadHash ||
          saved.businessId !== businessId || saved.schemaVersion !== schemaVersion) {
        throw new SyncOperationError("already-exists", "This operationId was already used for a different actor or payload.");
      }
      return {duplicate: true, result: saved.result};
    }

    const result = await apply(tx);
    tx.create(operationRef, {
      operationId, businessId, actorUid, schemaVersion, payloadHash,
      status: "completed", result, createdAt
    });
    return {duplicate: false, result};
  });
}

module.exports = {
  SyncOperationError,
  hashSyncPayload,
  validateSyncOperation,
  runIdempotentOperation
};
