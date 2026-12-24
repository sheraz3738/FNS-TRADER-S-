"use strict";

class ErpAuthorizationError extends Error {
  constructor(code, message) {
    super(message);
    this.name = "ErpAuthorizationError";
    this.code = code;
  }
}

function requiredId(value, field) {
  if (typeof value !== "string" || !value.trim() || value.length > 128 || value.includes("/")) {
    throw new ErpAuthorizationError("invalid-argument", field + " is required and must be a valid document ID.");
  }
  return value.trim();
}

/**
 * Resolve a caller's active ERP membership and branch access.
 * This is a read-only guard for trusted callable handlers; it performs no writes.
 */
async function authorizeErpBranch({db, uid, businessId, branchId}) {
  uid = requiredId(uid, "Authenticated UID");
  businessId = requiredId(businessId, "Business ID");
  branchId = requiredId(branchId, "Branch ID");
  if (!db || typeof db.doc !== "function") {
    throw new ErpAuthorizationError("internal", "A Firestore database is required.");
  }

  const businessRef = db.doc("businesses/" + businessId);
  const memberRef = db.doc("businesses/" + businessId + "/members/" + uid);
  const branchRef = db.doc("businesses/" + businessId + "/branches/" + branchId);
  const [businessSnap, memberSnap, branchSnap] = await Promise.all([
    businessRef.get(), memberRef.get(), branchRef.get()
  ]);

  if (!businessSnap.exists || businessSnap.data().status !== "active") {
    throw new ErpAuthorizationError("permission-denied", "The ERP business is missing or inactive.");
  }
  if (!memberSnap.exists) {
    throw new ErpAuthorizationError("permission-denied", "Active ERP membership is required.");
  }
  const member = memberSnap.data();
  if (member.uid !== uid || member.status !== "active") {
    throw new ErpAuthorizationError("permission-denied", "The ERP membership is inactive or invalid.");
  }
  if (!["owner", "admin", "manager", "staff"].includes(member.role)) {
    throw new ErpAuthorizationError("permission-denied", "This ERP role cannot access branch operations.");
  }
  if (!branchSnap.exists || branchSnap.data().status !== "active") {
    throw new ErpAuthorizationError("permission-denied", "The requested branch is missing or inactive.");
  }
  if (member.role !== "owner" && member.role !== "admin") {
    if (!Array.isArray(member.branchIds) || !member.branchIds.includes(branchId)) {
      throw new ErpAuthorizationError("permission-denied", "This member is not assigned to the requested branch.");
    }
  }

  return Object.freeze({
    uid, businessId, branchId, role: member.role,
    permissions: member.permissions && typeof member.permissions === "object" ? member.permissions : {}
  });
}

module.exports = {ErpAuthorizationError, authorizeErpBranch};
