"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const {ErpAuthorizationError, authorizeErpBranch} = require("../authorization");

function fakeDb(records) {
  return {
    doc(path) {
      return {
        async get() {
          const value = records[path];
          return {exists: value !== undefined, data: () => value};
        }
      };
    }
  };
}

const base = {
  "businesses/shop-a": {status: "active"},
  "businesses/shop-a/members/user-1": {
    uid: "user-1", role: "manager", status: "active", branchIds: ["branch-a"]
  },
  "businesses/shop-a/branches/branch-a": {status: "active"}
};

test("allows active manager assigned to active branch", async () => {
  const access = await authorizeErpBranch({
    db: fakeDb(base), uid: "user-1", businessId: "shop-a", branchId: "branch-a"
  });
  assert.equal(access.role, "manager");
  assert.equal(access.businessId, "shop-a");
  assert.deepEqual(access.permissions, {});
  assert.equal(Object.isFrozen(access), true);
});

test("denies a member assigned to a different branch", async () => {
  await assert.rejects(authorizeErpBranch({
    db: fakeDb(base), uid: "user-1", businessId: "shop-a", branchId: "branch-b"
  }), {code: "permission-denied"});
});

test("denies inactive business, membership, and branch", async () => {
  const inactiveBusiness = {...base, "businesses/shop-a": {status: "paused"}};
  await assert.rejects(authorizeErpBranch({
    db: fakeDb(inactiveBusiness), uid: "user-1", businessId: "shop-a", branchId: "branch-a"
  }), {code: "permission-denied"});

  const inactiveMember = {...base, "businesses/shop-a/members/user-1": {
    ...base["businesses/shop-a/members/user-1"], status: "disabled"
  }};
  await assert.rejects(authorizeErpBranch({
    db: fakeDb(inactiveMember), uid: "user-1", businessId: "shop-a", branchId: "branch-a"
  }), {code: "permission-denied"});

  const inactiveBranch = {...base, "businesses/shop-a/branches/branch-a": {status: "inactive"}};
  await assert.rejects(authorizeErpBranch({
    db: fakeDb(inactiveBranch), uid: "user-1", businessId: "shop-a", branchId: "branch-a"
  }), {code: "permission-denied"});
});

test("owner and admin can access any active branch in their business", async () => {
  for (const role of ["owner", "admin"]) {
    const records = {
      ...base,
      "businesses/shop-a/members/user-1": {
        uid: "user-1", role, status: "active", branchIds: []
      },
      "businesses/shop-a/branches/branch-b": {status: "active"}
    };
    const access = await authorizeErpBranch({
      db: fakeDb(records), uid: "user-1", businessId: "shop-a", branchId: "branch-b"
    });
    assert.equal(access.role, role);
  }
});

test("rejects invalid IDs and unknown roles", async () => {
  await assert.rejects(authorizeErpBranch({
    db: fakeDb(base), uid: "user-1", businessId: "../other", branchId: "branch-a"
  }), {code: "invalid-argument"});
  const unknownRole = {...base, "businesses/shop-a/members/user-1": {
    uid: "user-1", role: "platformAdmin", status: "active", branchIds: ["branch-a"]
  }};
  await assert.rejects(authorizeErpBranch({
    db: fakeDb(unknownRole), uid: "user-1", businessId: "shop-a", branchId: "branch-a"
  }), {code: "permission-denied"});
});
