"use strict";

function validationError(message) {
  const error = new Error(message);
  error.code = "invalid-argument";
  return error;
}

function preconditionError(message) {
  const error = new Error(message);
  error.code = "failed-precondition";
  return error;
}

function requiredText(value, field, max = 80) {
  if (typeof value !== "string" || !value.trim() || value.trim().length > max) {
    throw validationError(field + " is required and must be " + max + " characters or fewer.");
  }
  return value.trim();
}

function validateBranchIds(branchIds) {
  if (!Array.isArray(branchIds) || branchIds.length < 1 || branchIds.length > 100 ||
      branchIds.some(id => typeof id !== "string" || !id.trim() ||
        id !== id.trim() || id.length > 128) ||
      new Set(branchIds).size !== branchIds.length) {
    throw validationError("branchIds must contain 1 to 100 unique valid branch IDs.");
  }
  return branchIds;
}

function assertProvisionableUser(user, subject) {
  if (!user || user.disabled) {
    throw preconditionError("A disabled Firebase Authentication user cannot be " + subject + ".");
  }
  if (user.emailVerified !== true) {
    throw preconditionError("The selected " + subject + " must have a verified email address.");
  }
  return true;
}

module.exports = {requiredText, validateBranchIds, assertProvisionableUser};
