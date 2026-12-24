"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const {runAuthorizedIdempotentOperation} = require("../authorized-operations");

const UUID = "123e4567-e89b-42d3-a456-426614174000";
function fixture(role = "manager", permissions = {salesCreate: true}) {
  const records = {
    "businesses/shop-a": {status: "active"},
    "businesses/shop-a/members/user-1": {
      uid: "user-1", role, status: "active", branchIds: ["branch-a"], permissions
    },
    "businesses/shop-a/branches/branch-a": {status: "active"}
  };
  const committed = new Map();
  const db = {
    doc(path) { return {path, get: async () => snap(records[path])}; },
    async runTransaction(callback) {
      const pending = new Map();
      const tx = {
        async get(ref) { return snap(pending.has(ref.path) ? pending.get(ref.path) : records[ref.path]); },
        create(ref, data) {
          if (pending.has(ref.path) || records[ref.path] !== undefined) {
            const error = new Error("already exists"); error.code = "already-exists"; throw error;
          }
          pending.set(ref.path, data);
        },
        set(ref, data) { pending.set(ref.path, data); }
      };
      const result = await callback(tx);
      for (const [path, value] of pending) {
        records[path] = value;
        committed.set(path, value);
      }
      return result;
    }
  };
  return {db, records, committed};
}
function snap(value) { return {exists: value !== undefined, data: () => value}; }
function run(f, apply = async (tx) => {
  tx.set(f.db.doc("businesses/shop-a/branches/branch-a/stock/item-1"), {qty: 4});
  return {saved: true};
}, operationId = UUID) {
  return runAuthorizedIdempotentOperation({
    db: f.db, businessId: "shop-a", branchId: "branch-a", actorUid: "user-1",
    operationId, payload: {kind: "stock.adjust", qty: 4}, createdAt: "server-time",
    permission: "salesCreate", apply
  });
}

test("authorized manager mutation commits with tenant marker", async () => {
  const f = fixture();
  const result = await run(f);
  assert.deepEqual(result, {duplicate: false, result: {saved: true}});
  assert.equal(f.committed.size, 2);
  assert.equal(f.records["businesses/shop-a/syncEvents/" + UUID].status, "completed");
});

test("identical retry does not apply a second mutation", async () => {
  const f = fixture();
  let applied = 0;
  const apply = async () => ({count: ++applied});
  assert.deepEqual(await run(f, apply), {duplicate: false, result: {count: 1}});
  assert.deepEqual(await run(f, apply), {duplicate: true, result: {count: 1}});
  assert.equal(applied, 1);
});

test("revoked permission blocks duplicate-result replay", async () => {
  const f = fixture();
  let applied = 0;
  const apply = async () => ({count: ++applied});
  await run(f, apply);
  f.records["businesses/shop-a/members/user-1"].permissions = {};
  await assert.rejects(run(f, apply), {code: "permission-denied"});
  assert.equal(applied, 1);
});

test("manager without explicit permission is denied without writes", async () => {
  const f = fixture("manager", {});
  await assert.rejects(run(f), {code: "permission-denied"});
  assert.equal(f.committed.size, 0);
});

test("manager cannot write to an unassigned branch", async () => {
  const f = fixture();
  await assert.rejects(runAuthorizedIdempotentOperation({
    db: f.db, businessId: "shop-a", branchId: "branch-b", actorUid: "user-1",
    operationId: UUID, payload: {x: 1}, createdAt: "server-time",
    permission: "salesCreate", apply: async () => ({})
  }), {code: "permission-denied"});
  assert.equal(f.committed.size, 0);
});

test("inactive tenant membership and branch are denied", async () => {
  for (const [path, value] of [
    ["businesses/shop-a", {status: "inactive"}],
    ["businesses/shop-a/members/user-1", {uid: "user-1", role: "manager", status: "disabled", branchIds: ["branch-a"], permissions: {salesCreate: true}}],
    ["businesses/shop-a/branches/branch-a", {status: "inactive"}]
  ]) {
    const f = fixture(); f.records[path] = value;
    await assert.rejects(run(f), {code: "permission-denied"});
    assert.equal(f.committed.size, 0);
  }
});

test("owner and admin do not require per-action branch permissions", async () => {
  for (const role of ["owner", "admin"]) {
    const f = fixture(role, {});
    assert.deepEqual(await run(f), {duplicate: false, result: {saved: true}});
  }
});

test("failed mutation does not commit idempotency marker", async () => {
  const f = fixture();
  await assert.rejects(run(f, async () => { throw new Error("business mutation failed"); }), /business mutation failed/);
  assert.equal(f.records["businesses/shop-a/syncEvents/" + UUID], undefined);
});
