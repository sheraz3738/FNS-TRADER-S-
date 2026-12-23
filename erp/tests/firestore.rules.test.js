const { test, before, beforeEach, after } = require('node:test');
const fs = require('node:fs');
const path = require('node:path');
const {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} = require('@firebase/rules-unit-testing');
const { doc, getDoc, setDoc, updateDoc, serverTimestamp } = require('firebase/firestore');

const projectId = 'demo-fns-erp';
let testEnv;

const rules = fs.readFileSync(
  path.resolve(__dirname, '../../erp/FIRESTORE_RULES_PROPOSAL.rules'),
  'utf8',
);

async function seed() {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await setDoc(doc(db, 'businesses/biz-a'), { name: 'FNS Test', status: 'active' });
    await setDoc(doc(db, 'businesses/biz-b'), { name: 'Other Test', status: 'active' });
    await setDoc(doc(db, 'businesses/biz-c'), { name: 'Inactive Test', status: 'inactive' });
    await setDoc(doc(db, 'businesses/biz-c/members/owner-c'), {
      uid: 'owner-c', role: 'owner', branchIds: [], status: 'active',
    });
    await setDoc(doc(db, 'businesses/biz-a/branches/branch-1'), { name: 'Main', city: 'Karachi', status: 'active' });
    await setDoc(doc(db, 'businesses/biz-a/branches/branch-2'), { name: 'Other', city: 'Karachi', status: 'active' });
    await setDoc(doc(db, 'businesses/biz-a/branches/branch-1/sales/sale-1'), {
      businessId: 'biz-a', branchId: 'branch-1', total: 100,
    });
    await setDoc(doc(db, 'businesses/biz-a/products/product-1'), {
      businessId: 'biz-a', schemaVersion: 1, createdAt: new Date(), createdBy: 'manager-1',
      updatedAt: new Date(), updatedBy: 'manager-1', name: 'Test item',
    });
    await setDoc(doc(db, 'businesses/biz-a/members/owner-1'), {
      uid: 'owner-1', role: 'owner', branchIds: ['branch-1'], status: 'active',
    });
    await setDoc(doc(db, 'businesses/biz-a/members/manager-1'), {
      uid: 'manager-1', role: 'manager', branchIds: ['branch-1'], status: 'active',
    });
    await setDoc(doc(db, 'businesses/biz-a/members/staff-1'), {
      uid: 'staff-1', role: 'staff', branchIds: ['branch-1'], status: 'active',
    });
    await setDoc(doc(db, 'businesses/biz-a/members/inactive-1'), {
      uid: 'inactive-1', role: 'manager', branchIds: ['branch-1'], status: 'inactive',
    });
  });
}

before(async () => {
  testEnv = await initializeTestEnvironment({
    projectId,
    firestore: { rules },
  });
  await seed();
});

after(async () => {
  await testEnv.cleanup();
});

beforeEach(async () => {
  await testEnv.clearFirestore();
  await seed();
});

test('unauthenticated users cannot read tenant data', async () => {
  const db = testEnv.unauthenticatedContext().firestore();
  await assertFails(getDoc(doc(db, 'businesses/biz-a')));
});

test('authenticated non-members and inactive members cannot read tenant data', async () => {
  const nonMemberDb = testEnv.authenticatedContext('outsider-1').firestore();
  await assertFails(getDoc(doc(nonMemberDb, 'businesses/biz-a')));
  await assertFails(getDoc(doc(nonMemberDb, 'businesses/biz-a/products/product-1')));
  const inactiveDb = testEnv.authenticatedContext('inactive-1').firestore();
  await assertFails(getDoc(doc(inactiveDb, 'businesses/biz-a')));
  await assertFails(getDoc(doc(inactiveDb, 'businesses/biz-a/branches/branch-1')));
});

test('inactive business blocks even an otherwise active owner', async () => {
  const db = testEnv.authenticatedContext('owner-c').firestore();
  await assertFails(getDoc(doc(db, 'businesses/biz-c')));
  await assertFails(getDoc(doc(db, 'businesses/biz-c/members/owner-c')));
});

test('deactivated branch is no longer readable by assigned manager', async () => {
  const ownerDb = testEnv.authenticatedContext('owner-1').firestore();
  await assertSucceeds(updateDoc(doc(ownerDb, 'businesses/biz-a/branches/branch-1'), {
    status: 'inactive', updatedAt: serverTimestamp(), updatedBy: 'owner-1',
  }));
  const managerDb = testEnv.authenticatedContext('manager-1').firestore();
  await assertFails(getDoc(doc(managerDb, 'businesses/biz-a/branches/branch-1')));
  await assertFails(getDoc(doc(managerDb, 'businesses/biz-a/branches/branch-1/sales/sale-1')));
});

test('active owner can read their business and branch data', async () => {
  const db = testEnv.authenticatedContext('owner-1').firestore();
  await assertSucceeds(getDoc(doc(db, 'businesses/biz-a')));
  await assertSucceeds(getDoc(doc(db, 'businesses/biz-a/branches/branch-2')));
  await assertSucceeds(getDoc(doc(db, 'businesses/biz-a/branches/branch-1/sales/sale-1')));
});

test('manager is limited to assigned branches', async () => {
  const db = testEnv.authenticatedContext('manager-1').firestore();
  await assertSucceeds(getDoc(doc(db, 'businesses/biz-a/branches/branch-1/sales/sale-1')));
  await assertFails(getDoc(doc(db, 'businesses/biz-a/branches/branch-2')));
  await assertFails(getDoc(doc(db, 'businesses/biz-b')));
});

test('staff cannot post financial records directly', async () => {
  const db = testEnv.authenticatedContext('staff-1').firestore();
  await assertSucceeds(getDoc(doc(db, 'businesses/biz-a/branches/branch-1/sales/sale-1')));
  await assertFails(setDoc(doc(db, 'businesses/biz-a/branches/branch-1/sales/sale-2'), {
    businessId: 'biz-a', branchId: 'branch-1', createdBy: 'staff-1', total: 200,
  }));
});

test('members cannot create or escalate membership', async () => {
  const db = testEnv.authenticatedContext('owner-1').firestore();
  await assertFails(setDoc(doc(db, 'businesses/biz-a/members/attacker'), {
    uid: 'attacker', role: 'owner', branchIds: ['branch-1'], status: 'active',
  }));
  await assertFails(updateDoc(doc(db, 'businesses/biz-a/members/owner-1'), {
    role: 'platformAdmin',
  }));
});

test('manager can create a correctly scoped master product', async () => {
  const db = testEnv.authenticatedContext('manager-1').firestore();
  await assertSucceeds(setDoc(doc(db, 'businesses/biz-a/products/product-2'), {
    businessId: 'biz-a', schemaVersion: 1, createdAt: serverTimestamp(), createdBy: 'manager-1',
    updatedAt: serverTimestamp(), updatedBy: 'manager-1', name: 'New item',
  }));
  await assertFails(setDoc(doc(db, 'businesses/biz-a/products/forged'), {
    businessId: 'biz-b', schemaVersion: 1, createdAt: serverTimestamp(), createdBy: 'manager-1',
    updatedAt: serverTimestamp(), updatedBy: 'manager-1', name: 'Forged',
  }));
});

test('client cannot create, alter or delete audit logs', async () => {
  const db = testEnv.authenticatedContext('owner-1').firestore();
  await assertFails(setDoc(doc(db, 'businesses/biz-a/auditLogs/forged'), {
    action: 'fake', actorUid: 'owner-1',
  }));
});


test('only owner/admin can create a strictly validated branch', async () => {
  const ownerDb = testEnv.authenticatedContext('owner-1').firestore();
  await assertSucceeds(setDoc(doc(ownerDb, 'businesses/biz-a/branches/branch-3'), {
    name: 'New Branch', city: 'Karachi', status: 'active',
    createdAt: serverTimestamp(), createdBy: 'owner-1',
  }));

  await assertFails(setDoc(doc(ownerDb, 'businesses/biz-a/branches/branch-forged'), {
    name: 'Forged Branch', city: 'Karachi', status: 'active',
    createdAt: serverTimestamp(), createdBy: 'someone-else',
  }));
  await assertFails(setDoc(doc(ownerDb, 'businesses/biz-a/branches/branch-extra'), {
    name: 'Extra Field', city: 'Karachi', status: 'active',
    createdAt: serverTimestamp(), createdBy: 'owner-1', ownerUid: 'attacker',
  }));

  const managerDb = testEnv.authenticatedContext('manager-1').firestore();
  await assertFails(setDoc(doc(managerDb, 'businesses/biz-a/branches/branch-manager'), {
    name: 'Manager Branch', city: 'Karachi', status: 'active',
    createdAt: serverTimestamp(), createdBy: 'manager-1',
  }));
});

test('branch updates validate fields, status and server-authored audit identity', async () => {
  const ownerDb = testEnv.authenticatedContext('owner-1').firestore();
  await assertSucceeds(updateDoc(doc(ownerDb, 'businesses/biz-a/branches/branch-1'), {
    name: 'Main Updated', city: 'Karachi', status: 'inactive',
    updatedAt: serverTimestamp(), updatedBy: 'owner-1',
  }));
  await assertFails(updateDoc(doc(ownerDb, 'businesses/biz-a/branches/branch-1'), {
    updatedAt: serverTimestamp(), updatedBy: 'attacker',
  }));
  await assertFails(updateDoc(doc(ownerDb, 'businesses/biz-a/branches/branch-1'), {
    status: 'deleted', updatedAt: serverTimestamp(), updatedBy: 'owner-1',
  }));
  await assertFails(updateDoc(doc(ownerDb, 'businesses/biz-a/branches/branch-1'), {
    ownerUid: 'attacker', updatedAt: serverTimestamp(), updatedBy: 'owner-1',
  }));
  const managerDb = testEnv.authenticatedContext('manager-1').firestore();
  await assertFails(updateDoc(doc(managerDb, 'businesses/biz-a/branches/branch-1'), {
    name: 'Manager Edit', updatedAt: serverTimestamp(), updatedBy: 'manager-1',
  }));
});

test('business provisioning is backend-only, including for verified platform admin', async () => {
  const unverified = testEnv.authenticatedContext('platform-1', {
    email: 'customer_3343738405@fns.com', email_verified: false,
  }).firestore();
  await assertFails(setDoc(doc(unverified, 'businesses/biz-unverified'), {
    name: 'Forbidden', status: 'active',
  }));
  const verified = testEnv.authenticatedContext('platform-1', {
    email: 'customer_3343738405@fns.com', email_verified: true,
  }).firestore();
  await assertFails(setDoc(doc(verified, 'businesses/biz-client-create'), {
    name: 'Client side forbidden', status: 'active',
  }));
  await assertSucceeds(getDoc(doc(verified, 'businesses/biz-a')));
});

test('master records require server timestamps and cannot carry membership privilege fields', async () => {
  const db = testEnv.authenticatedContext('manager-1').firestore();
  await assertFails(setDoc(doc(db, 'businesses/biz-a/products/no-envelope'), {
    businessId: 'biz-a', schemaVersion: 1, createdBy: 'manager-1', name: 'Missing envelope',
  }));
  await assertFails(setDoc(doc(db, 'businesses/biz-a/products/forged-role'), {
    businessId: 'biz-a', schemaVersion: 1, createdAt: serverTimestamp(), createdBy: 'manager-1',
    updatedAt: serverTimestamp(), updatedBy: 'manager-1',
    role: 'owner', permissions: {all: true}, branchIds: ['branch-2'], name: 'Forged privilege data',
  }));
});

test('master record updates cannot rewrite immutable tenant or creator metadata', async () => {
  const db = testEnv.authenticatedContext('manager-1').firestore();
  const ref = doc(db, 'businesses/biz-a/products/product-1');
  await assertSucceeds(updateDoc(ref, {
    name: 'Renamed item', updatedAt: serverTimestamp(), updatedBy: 'manager-1',
  }));
  await assertFails(updateDoc(ref, {
    createdBy: 'attacker', updatedAt: serverTimestamp(), updatedBy: 'manager-1',
  }));
  await assertFails(updateDoc(ref, {
    businessId: 'biz-b', updatedAt: serverTimestamp(), updatedBy: 'manager-1',
  }));
  await assertFails(updateDoc(ref, {
    role: 'owner', updatedAt: serverTimestamp(), updatedBy: 'manager-1',
  }));
  await assertFails(updateDoc(ref, {
    updatedAt: serverTimestamp(), updatedBy: 'attacker',
  }));
});

