"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const {
  requiredText,
  validateBranchIds,
  assertProvisionableUser
} = require("../validation");

test("requiredText trims valid values", () => {
  assert.equal(requiredText("  FNS Traders  ", "Business name"), "FNS Traders");
});

test("requiredText rejects missing, non-string and overlong values", () => {
  for (const value of [undefined, null, "", "   ", 123, "x".repeat(81)]) {
    assert.throws(() => requiredText(value, "Business name"), error =>
      error.code === "invalid-argument");
  }
});

test("branch IDs accept a unique trimmed list", () => {
  const ids = ["branch-1", "branch-2"];
  assert.equal(validateBranchIds(ids), ids);
});

test("branch IDs reject empty, oversized, duplicate and whitespace-padded values", () => {
  const invalid = [
    [], Array(101).fill("branch"),
    ["branch-1", "branch-1"], [" branch-1"],
    ["branch-1 "], [""], [42], ["x".repeat(129)]
  ];
  for (const ids of invalid) {
    assert.throws(() => validateBranchIds(ids), error =>
      error.code === "invalid-argument");
  }
});

test("verified and enabled Firebase users may be provisioned", () => {
  assert.equal(assertProvisionableUser({disabled: false, emailVerified: true}, "member"), true);
});

test("disabled, unverified and missing users are rejected", () => {
  for (const user of [
    {disabled: true, emailVerified: true},
    {disabled: false, emailVerified: false},
    null
  ]) {
    assert.throws(() => assertProvisionableUser(user, "member"), error =>
      error.code === "failed-precondition");
  }
});
