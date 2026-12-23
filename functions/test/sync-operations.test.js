"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const {
  SyncOperationError,
  hashSyncPayload,
  validateSyncOperation,
  runIdempotentOperation
} = require("../sync-operations");

const operationId = "123e4567-e89b-42d3-a456-426614174000";

function fakeFirestore() {
  const records = new Map();
  return {
    records,
    async runTransaction(callback) {
      const writes = [];
      const tx = {
        async get(ref) {
          const data = records.get(ref.path);
          return {exists: data !== undefined, data: () => data};
        },
        create(ref, data) {
          if (records.has(ref.path) || writes.some((entry) => entry.path === ref.path)) {
            throw new Error("document already exists");
          }
          writes.push({path: ref.path, data});
        }
      };
      const result = await callback(tx);
      for (const entry of writes) records.set(entry.path, entry.data);
      return result;
    }
  };
}

function operationRef(id = operationId) {
  return {
    path: "businesses/shop-1/syncEvents/" + id,
    get() {}
  };
}

test("payload hash is stable when object key order changes", () => {
  assert.equal(hashSyncPayload({b: 2, a: 1}), hashSyncPayload({a: 1, b: 2}));
});

test("validates tenant, actor, UUID and schema version", () => {
  const input = {businessId: "shop-1", actorUid: "user-1", operationId, schemaVersion: 1, payload: {amount: 10}};
  assert.match(validateSyncOperation(input), /^[a-f0-9]{64}$/);
  assert.throws(() => validateSyncOperation({...input, operationId: "not-a-uuid"}), SyncOperationError);
  assert.throws(() => validateSyncOperation({...input, schemaVersion: 2}), /schemaVersion/);
  assert.throws(() => validateSyncOperation({...input, businessId: ""}), /businessId/);
  assert.throws(() => validateSyncOperation({...input, actorUid: ""}), /actor UID/);
});

test("rejects non-JSON payload values", () => {
  assert.throws(() => hashSyncPayload({amount: Infinity}), /finite/);
  assert.throws(() => hashSyncPayload({date: new Date()}), /plain JSON/);
  assert.throws(() => hashSyncPayload({missing: undefined}), /valid JSON/);
});

test("posts once and returns saved result for an identical retry", async () => {
  const db = fakeFirestore();
  let applied = 0;
  const args = {
    db, operationRef: operationRef(), businessId: "shop-1", actorUid: "user-1",
    operationId, schemaVersion: 1, payload: {saleId: "sale-1", total: 250},
    createdAt: "server-time",
    apply: async () => ({saleId: "sale-1", total: 250})
  };
  const first = await runIdempotentOperation({...args, apply: async () => {
    applied += 1;
    return {saleId: "sale-1", total: 250};
  }});
  const retry = await runIdempotentOperation({...args, apply: async () => {
    applied += 1;
    return {saleId: "sale-1", total: 250};
  }});
  assert.deepEqual(first, {duplicate: false, result: {saleId: "sale-1", total: 250}});
  assert.deepEqual(retry, {duplicate: true, result: {saleId: "sale-1", total: 250}});
  assert.equal(applied, 1);
  assert.equal(db.records.size, 1);
});

test("rejects reuse of an operationId with a changed payload or actor", async () => {
  const db = fakeFirestore();
  const base = {
    db, operationRef: operationRef(), businessId: "shop-1", actorUid: "user-1",
    operationId, schemaVersion: 1, payload: {total: 250}, createdAt: "server-time",
    apply: async () => ({ok: true})
  };
  await runIdempotentOperation(base);
  await assert.rejects(
    runIdempotentOperation({...base, payload: {total: 251}}),
    (error) => error.code === "already-exists"
  );
  await assert.rejects(
    runIdempotentOperation({...base, actorUid: "user-2"}),
    (error) => error.code === "already-exists"
  );
});

test("requires the operation marker to be the exact tenant event document path", async () => {
  const db = fakeFirestore();
  await assert.rejects(runIdempotentOperation({
    db, operationRef: {path: "businesses/shop-2/syncEvents/" + operationId, get() {}},
    businessId: "shop-1", actorUid: "user-1", operationId,
    payload: {}, createdAt: "server-time", apply: async () => ({})
  }), /tenant sync event document/);
  await assert.rejects(runIdempotentOperation({
    db, operationRef: {path: "businesses/shop-1/syncEvents/nested/" + operationId, get() {}},
    businessId: "shop-1", actorUid: "user-1", operationId,
    payload: {}, createdAt: "server-time", apply: async () => ({})
  }), /tenant sync event document/);
});

test("does not commit the idempotency marker when the business mutation fails", async () => {
  const db = fakeFirestore();
  const args = {
    db, operationRef: operationRef(), businessId: "shop-1", actorUid: "user-1",
    operationId, schemaVersion: 1, payload: {saleId: "sale-fail"},
    createdAt: "server-time", apply: async () => { throw new Error("simulated write failure"); }
  };
  await assert.rejects(runIdempotentOperation(args), /simulated write failure/);
  assert.equal(db.records.size, 0);
});
