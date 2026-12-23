const {onCall, HttpsError} = require("firebase-functions/v2/https");
const {setGlobalOptions} = require("firebase-functions/v2");
const {initializeApp} = require("firebase-admin/app");
const {getFirestore, FieldValue} = require("firebase-admin/firestore");
const {getAuth} = require("firebase-admin/auth");

initializeApp();
setGlobalOptions({region: "asia-south1", maxInstances: 5});

const db = getFirestore();
const PLATFORM_ADMIN_EMAIL = "customer_3343738405@fns.com";

function requirePlatformAdmin(request) {
  const user = request.auth;
  if (!user || !user.token || String(user.token.email || "").toLowerCase() !== PLATFORM_ADMIN_EMAIL || user.token.email_verified !== true) {
    throw new HttpsError("permission-denied", "Only the verified FNS platform administrator can provision ERP access.");
  }
  return user.uid;
}

function requiredText(value, field, max = 80) {
  if (typeof value !== "string" || !value.trim() || value.trim().length > max) {
    throw new HttpsError("invalid-argument", field + " is required and must be " + max + " characters or fewer.");
  }
  return value.trim();
}

exports.provisionErpBusiness = onCall(async (request) => {
  const uid = requirePlatformAdmin(request);
  const name = requiredText(request.data && request.data.name, "Business name", 80);
  const businessType = requiredText(request.data && request.data.businessType, "Business type", 60);
  const branchName = requiredText(request.data && request.data.branchName, "Initial branch name", 80);
  const city = requiredText(request.data && request.data.city, "City", 60);
  const ownerUid = request.data && request.data.ownerUid ? requiredText(request.data.ownerUid, "Owner UID", 128) : uid;
  let ownerUser;
  try { ownerUser = await getAuth().getUser(ownerUid); } catch (_) { throw new HttpsError("not-found", "The selected owner account was not found in Firebase Authentication."); }
  if (ownerUser.disabled) throw new HttpsError("failed-precondition", "A disabled Firebase Authentication user cannot own an ERP business.");
  if (ownerUser.emailVerified !== true) throw new HttpsError("failed-precondition", "The selected owner must have a verified email address.");

  const businessRef = db.collection("businesses").doc();
  const branchRef = businessRef.collection("branches").doc();
  const memberRef = businessRef.collection("members").doc(ownerUid);
  const now = FieldValue.serverTimestamp();

  await db.runTransaction(async (tx) => {
    tx.create(businessRef, {
      name, businessType, status: "active",
      createdAt: now, createdBy: uid
    });
    tx.create(branchRef, {
      name: branchName, city, status: "active",
      createdAt: now, createdBy: uid
    });
    tx.create(memberRef, {
      uid: ownerUid, role: "owner", branchIds: [branchRef.id],
      permissions: {}, status: "active",
      createdAt: now, createdBy: uid
    });
    tx.create(businessRef.collection("auditLogs").doc(), {
      action: "business.provisioned", actorUid: uid,
      branchId: branchRef.id, createdAt: now
    });
  });

  return {businessId: businessRef.id, branchId: branchRef.id, ownerUid};
});

exports.provisionErpMember = onCall(async (request) => {
  const actorUid = requirePlatformAdmin(request);
  const businessId = requiredText(request.data && request.data.businessId, "Business ID", 128);
  const memberUid = requiredText(request.data && request.data.uid, "User UID", 128);
  const role = requiredText(request.data && request.data.role, "Role", 20);
  const branchIds = request.data && request.data.branchIds;

  if (memberUid === actorUid) {
    throw new HttpsError("invalid-argument", "The platform administrator already has platform access.");
  }
  if (!["admin", "manager", "staff"].includes(role)) {
    throw new HttpsError("invalid-argument", "Role must be admin, manager or staff. Owner access is provisioned separately.");
  }
  if (!Array.isArray(branchIds) || branchIds.length < 1 || branchIds.length > 100 || branchIds.some(x => typeof x !== "string" || !x.trim() || x !== x.trim() || x.length > 128) || new Set(branchIds).size !== branchIds.length) {
    throw new HttpsError("invalid-argument", "branchIds must contain 1 to 100 unique valid branch IDs.");
  }

  // Resolve the target identity before granting any business membership.
  let targetUser;
  try {
    targetUser = await getAuth().getUser(memberUid);
  } catch (_) {
    throw new HttpsError("not-found", "The selected user account was not found in Firebase Authentication.");
  }
  if (targetUser.disabled) {
    throw new HttpsError("failed-precondition", "A disabled Firebase Authentication user cannot be added to ERP.");
  }
  if (targetUser.emailVerified !== true) {
    throw new HttpsError("failed-precondition", "The selected member must have a verified email address.");
  }

  const businessRef = db.collection("businesses").doc(businessId);
  const memberRef = businessRef.collection("members").doc(memberUid);
  await db.runTransaction(async (tx) => {
    const businessSnap = await tx.get(businessRef);
    if (!businessSnap.exists) throw new HttpsError("not-found", "Business not found.");
    if (businessSnap.get("status") !== "active") throw new HttpsError("failed-precondition", "This business is not active.");
    const existing = await tx.get(memberRef);
    if (existing.exists) throw new HttpsError("already-exists", "This user is already a member of the business.");
    const branchRefs = branchIds.map(id => businessRef.collection("branches").doc(id));
    const branchSnaps = await Promise.all(branchRefs.map(ref => tx.get(ref)));
    if (branchSnaps.some(snap => !snap.exists || snap.get("status") !== "active")) {
      throw new HttpsError("invalid-argument", "Every assigned branch must exist, be active and belong to this business.");
    }
    const now = FieldValue.serverTimestamp();
    tx.create(memberRef, {
      uid: memberUid, role, branchIds, permissions: {},
      status: "active", createdAt: now, createdBy: actorUid
    });
    tx.create(businessRef.collection("auditLogs").doc(), {
      action: "member.provisioned", actorUid, memberUid, role,
      branchIds, createdAt: now
    });
  });

  return {businessId, uid: memberUid, role, branchIds};
});
