'use strict';

const admin = require('firebase-admin');

const db = admin.firestore();
const FV = admin.firestore.FieldValue;
const PRODUCTS = 'marketplaceProducts';
const FOOD_MENU = 'foodMenu';
const STOREFRONTS = 'merchantStorefronts';
const LEGACY_SELLERS = 'foodMerchants';
const STORES = 'marketplaceStores';
const ORDERS = 'marketplaceSellerOrders';
const APPLICATIONS = 'merchantCategoryApplications';
const AUDIT = 'marketplaceAdminAuditLogs';

const clean = (value, max = 500) => String(value ?? '').trim().slice(0, max);
const fail = (res, status, message) => res.status(status).json({ status: false, message });

function toMillis(value) {
  if (!value) return 0;
  if (typeof value.toMillis === 'function') return value.toMillis();
  if (value instanceof Date) return value.getTime();
  if (typeof value === 'number') return value;
  if (typeof value === 'string') {
    const parsed = Date.parse(value);
    return Number.isFinite(parsed) ? parsed : 0;
  }
  if (typeof value === 'object' && Number.isFinite(value._seconds)) {
    return value._seconds * 1000 + Math.floor((value._nanoseconds || 0) / 1e6);
  }
  return 0;
}

function toIso(value) {
  const millis = toMillis(value);
  return millis ? new Date(millis).toISOString() : null;
}

function limitFrom(value, fallback = 100, maximum = 200) {
  const parsed = Number(value);
  if (!Number.isFinite(parsed)) return fallback;
  return Math.min(Math.max(Math.floor(parsed), 1), maximum);
}

async function requireMarketplaceAdmin(req, res) {
  const uid = clean(req.user?.uid, 180);
  if (!uid) {
    fail(res, 401, 'Authentication required.');
    return false;
  }
  try {
    const userSnap = await db.collection('users').doc(uid).get();
    const user = userSnap.exists ? userSnap.data() || {} : {};
    if (user.isAdmin === true || user.role === 'admin') return true;
    fail(res, 403, 'Administrator access required.');
    return false;
  } catch (error) {
    console.error('[Marketplace admin] Role lookup failed:', error.message || error);
    fail(res, 503, 'Unable to verify administrator access.');
    return false;
  }
}

async function countQuery(query) {
  try {
    const snapshot = await query.count().get();
    return Number(snapshot.data()?.count || 0);
  } catch (error) {
    console.warn('[Marketplace admin] Count query unavailable:', error.message || error);
    return null;
  }
}

function isActiveStore(data) {
  return data?.status === 'approved' && data?.isActive !== false;
}

function productSummary(id, data, source) {
  const row = data || {};
  return {
    id,
    source,
    name: clean(row.name || row.productName || 'Unnamed product', 140),
    category: clean(row.category || (source === 'food' ? 'food' : ''), 60),
    categoryName: clean(row.categoryName || row.category || 'Marketplace', 100),
    subcategory: clean(row.subcategory || '', 100),
    storeName: clean(row.storeName || row.restaurantName || 'GiftPay Seller', 120),
    merchantUid: clean(row.merchantUid || row.sellerUid || row.createdBy || '', 180),
    storefrontId: clean(row.storefrontId || row.storeId || '', 180),
    price: Number(row.price || 0),
    currency: clean(row.currency || 'NGN', 3).toUpperCase(),
    imageUrl: clean(row.imageUrl || row.image || (Array.isArray(row.images) ? row.images[0] : '') || '', 1200),
    active: row.active === true,
    status: clean(row.status || (row.active === true ? 'published' : 'inactive'), 40),
    moderationStatus: clean(row.moderationStatus || '', 40),
    moderationReason: clean(row.moderationReason || '', 500),
    inStock: row.inStock !== false,
    stockQuantity: row.stockQuantity === undefined ? null : row.stockQuantity,
    createdAt: toIso(row.createdAt),
    updatedAt: toIso(row.updatedAt),
  };
}

function storeSummary(id, data, profile, recordType) {
  const row = data || {};
  const storeProfile = profile || {};
  const uid = clean(row.merchantUid || row.ownerUid || id, 180);
  return {
    id,
    recordType,
    merchantUid: uid,
    storefrontId: clean(row.storefrontId || id, 180),
    storeName: clean(storeProfile.storeName || row.storeName || row.businessName || row.restaurantName || 'Unnamed store', 120),
    category: clean(row.category || row.businessCategory || storeProfile.category || 'food', 60),
    status: clean(row.status || 'unknown', 30),
    isActive: row.isActive !== false,
    moderationStatus: clean(row.moderationStatus || '', 40),
    moderationReason: clean(row.moderationReason || '', 500),
    description: clean(storeProfile.description || row.description || '', 500),
    logoUrl: clean(storeProfile.logoUrl || row.logoUrl || '', 1200),
    coverUrl: clean(storeProfile.coverUrl || row.coverUrl || '', 1200),
    phone: clean(storeProfile.phone || row.phone || '', 40),
    updatedAt: toIso(row.updatedAt || storeProfile.updatedAt),
  };
}

async function overview(_req, res) {
  try {
    const [products, activeProducts, foodProducts, stores, activeStores,
      pendingApplications, orders, openOrders, pendingSettlements] = await Promise.all([
      countQuery(db.collection(PRODUCTS)),
      countQuery(db.collection(PRODUCTS).where('active', '==', true).where('status', '==', 'published')),
      countQuery(db.collection(FOOD_MENU).where('active', '==', true)),
      countQuery(db.collection(STOREFRONTS)),
      countQuery(db.collection(STOREFRONTS).where('status', '==', 'approved').where('isActive', '==', true)),
      countQuery(db.collection(APPLICATIONS).where('status', '==', 'pending')),
      countQuery(db.collection(ORDERS)),
      countQuery(db.collection(ORDERS).where('status', 'in', ['pending', 'processing', 'ready_for_pickup', 'shipped', 'delivered_pending_confirmation'])),
      countQuery(db.collection(ORDERS).where('settlementStatus', '==', 'pending')),
    ]);
    return res.json({
      status: true,
      counts: {
        marketplaceProducts: products,
        activeMarketplaceProducts: activeProducts,
        activeFoodMenuItems: foodProducts,
        storefronts: stores,
        activeStorefronts: activeStores,
        pendingSellerApplications: pendingApplications,
        sellerOrders: orders,
        openSellerOrders: openOrders,
        pendingSettlements,
      },
      generatedAt: new Date().toISOString(),
    });
  } catch (error) {
    console.error('[Marketplace admin] Overview failed:', error.message || error);
    return fail(res, 500, 'Unable to load marketplace overview.');
  }
}

async function listProducts(req, res) {
  try {
    const limit = limitFrom(req.query.limit, 100, 200);
    const status = clean(req.query.status || 'all', 30).toLowerCase();
    if (!['all', 'active', 'suspended', 'archived', 'inactive'].includes(status)) {
      return fail(res, 400, 'Invalid product status filter.');
    }
    const [marketSnap, foodSnap] = await Promise.all([
      db.collection(PRODUCTS).limit(limit).get(),
      db.collection(FOOD_MENU).limit(limit).get(),
    ]);
    let rows = [
      ...marketSnap.docs.map((doc) => productSummary(doc.id, doc.data(), 'marketplace')),
      ...foodSnap.docs.map((doc) => productSummary(doc.id, doc.data(), 'food')),
    ];
    rows = rows.filter((row) => {
      const suspended = row.moderationStatus === 'suspended';
      if (status === 'active') return row.active && row.status === 'published' && !suspended;
      if (status === 'suspended') return suspended;
      if (status === 'archived') return row.status === 'archived';
      if (status === 'inactive') return !row.active && !suspended && row.status !== 'archived';
      return true;
    });
    rows.sort((a, b) => (Date.parse(b.updatedAt || b.createdAt || '') || 0) - (Date.parse(a.updatedAt || a.createdAt || '') || 0));
    return res.json({ status: true, products: rows.slice(0, limit) });
  } catch (error) {
    console.error('[Marketplace admin] Product list failed:', error.message || error);
    return fail(res, 500, 'Unable to load marketplace products.');
  }
}

async function listStores(req, res) {
  try {
    const limit = limitFrom(req.query.limit, 100, 200);
    const status = clean(req.query.status || 'all', 30).toLowerCase();
    if (!['all', 'active', 'suspended', 'pending', 'rejected'].includes(status)) {
      return fail(res, 400, 'Invalid storefront status filter.');
    }
    const [storefrontSnap, legacySnap, profileSnap] = await Promise.all([
      db.collection(STOREFRONTS).limit(limit).get(),
      db.collection(LEGACY_SELLERS).limit(limit).get(),
      db.collection(STORES).limit(limit * 2).get(),
    ]);
    const profiles = new Map(profileSnap.docs.map((doc) => [doc.id, doc.data() || {}]));
    const representedFoodUids = new Set();
    let rows = storefrontSnap.docs.map((doc) => {
      const row = doc.data() || {};
      const uid = clean(row.merchantUid || '', 180);
      if (uid && (row.category === 'food' || row.businessCategory === 'food')) representedFoodUids.add(uid);
      return storeSummary(doc.id, row, profiles.get(doc.id) || profiles.get(uid), 'storefront');
    });
    for (const doc of legacySnap.docs) {
      const row = doc.data() || {};
      if (representedFoodUids.has(doc.id)) continue;
      rows.push(storeSummary(doc.id, row, profiles.get(row.storefrontId) || profiles.get(doc.id), 'legacyFood'));
    }
    rows = rows.filter((row) => {
      const suspended = row.moderationStatus === 'suspended' || row.isActive === false;
      if (status === 'active') return isActiveStore(row);
      if (status === 'suspended') return suspended;
      if (status === 'pending') return row.status === 'pending';
      if (status === 'rejected') return row.status === 'rejected';
      return true;
    });
    rows.sort((a, b) => (Date.parse(b.updatedAt || '') || 0) - (Date.parse(a.updatedAt || '') || 0));
    return res.json({ status: true, stores: rows.slice(0, limit) });
  } catch (error) {
    console.error('[Marketplace admin] Store list failed:', error.message || error);
    return fail(res, 500, 'Unable to load marketplace storefronts.');
  }
}

async function listOrders(req, res) {
  try {
    const limit = limitFrom(req.query.limit, 100, 200);
    const status = clean(req.query.status || 'all', 40).toLowerCase();
    const snap = await db.collection(ORDERS).orderBy('createdAt', 'desc').limit(limit).get();
    let rows = snap.docs.map((doc) => {
      const row = doc.data() || {};
      const items = Array.isArray(row.items) ? row.items : [];
      return {
        id: doc.id,
        checkoutId: clean(row.checkoutId || '', 180),
        customerUid: clean(row.customerUid || row.userId || '', 180),
        sellerUid: clean(row.sellerUid || row.merchantUid || '', 180),
        storefrontId: clean(row.storefrontId || '', 180),
        storeName: clean(row.storeName || 'GiftPay Seller', 120),
        items: items.slice(0, 10).map((item) => ({
          name: clean(item?.name || 'Item', 120),
          quantity: Number(item?.quantity || 0),
          lineTotal: Number(item?.lineTotal || 0),
        })),
        itemCount: items.length,
        subtotal: Number(row.subtotal || 0),
        deliveryFee: Number(row.deliveryFee || 0),
        total: Number(row.total || row.subtotal || 0),
        currency: clean(row.currency || 'NGN', 3).toUpperCase(),
        status: clean(row.status || 'unknown', 40),
        paymentStatus: clean(row.paymentStatus || 'unknown', 40),
        deliveryStatus: clean(row.deliveryStatus || 'unknown', 40),
        settlementStatus: clean(row.settlementStatus || 'not_released', 40),
        settlementAmount: Number(row.settlementAmount || row.merchantSettlementAmount || 0),
        payoutStatus: clean(row.payoutStatus || '', 40),
        createdAt: toIso(row.createdAt),
        updatedAt: toIso(row.updatedAt),
      };
    });
    if (status !== 'all') rows = rows.filter((row) => row.status === status || row.paymentStatus === status || row.settlementStatus === status);
    rows.sort((a, b) => (Date.parse(b.createdAt || '') || 0) - (Date.parse(a.createdAt || '') || 0));
    return res.json({ status: true, orders: rows });
  } catch (error) {
    console.error('[Marketplace admin] Order list failed:', error.message || error);
    return fail(res, 500, 'Unable to load marketplace orders.');
  }
}

async function writeAudit(tx, { adminUid, action, targetType, targetId, reason, before, after }) {
  const ref = db.collection(AUDIT).doc();
  tx.create(ref, {
    adminUid,
    action,
    targetType,
    targetId,
    reason: clean(reason, 500),
    before: before || {},
    after: after || {},
    createdAt: FV.serverTimestamp(),
  });
}

async function moderateProduct(req, res) {
  const adminUid = clean(req.user?.uid, 180);
  const productId = clean(req.params.productId, 180);
  const source = clean(req.body?.source || 'marketplace', 30);
  const action = clean(req.body?.action || '', 30).toLowerCase();
  const reason = clean(req.body?.reason || '', 500);
  if (!productId) return fail(res, 400, 'Product ID is required.');
  if (!['marketplace', 'food'].includes(source)) return fail(res, 400, 'Invalid product source.');
  if (!['suspend', 'restore'].includes(action)) return fail(res, 400, 'Action must be suspend or restore.');
  if (action === 'suspend' && reason.length < 5) return fail(res, 400, 'Provide a moderation reason of at least 5 characters.');
  const ref = db.collection(source === 'food' ? FOOD_MENU : PRODUCTS).doc(productId);
  try {
    const result = await db.runTransaction(async (tx) => {
      const productSnap = await tx.get(ref);
      if (!productSnap.exists) throw Object.assign(new Error('PRODUCT_NOT_FOUND'), { code: 'PRODUCT_NOT_FOUND' });
      const product = productSnap.data() || {};
      const sellerUid = clean(product.merchantUid || product.sellerUid || product.createdBy || '', 180);
      const storefrontId = clean(product.storefrontId || product.storeId || '', 180);
      let storeSnap = null;
      let sellerSnap = null;
      if (storefrontId && !storefrontId.startsWith('legacy_')) {
        storeSnap = await tx.get(db.collection(STOREFRONTS).doc(storefrontId));
      } else if (sellerUid) {
        sellerSnap = await tx.get(db.collection(LEGACY_SELLERS).doc(sellerUid));
      }
      if (action === 'restore') {
        const sellerActive = storeSnap?.exists
          ? isActiveStore(storeSnap.data() || {})
          : (sellerSnap?.exists && (sellerSnap.data() || {}).status === 'approved' && (sellerSnap.data() || {}).isActive !== false);
        if (!sellerActive) throw Object.assign(new Error('SELLER_NOT_ACTIVE'), { code: 'SELLER_NOT_ACTIVE' });
        if (product.moderationStatus !== 'suspended') throw Object.assign(new Error('PRODUCT_NOT_SUSPENDED'), { code: 'PRODUCT_NOT_SUSPENDED' });
      }
      if (action === 'suspend' && product.moderationStatus === 'suspended') {
        return { duplicate: true, status: product.status || 'suspended' };
      }
      const now = FV.serverTimestamp();
      let patch;
      if (action === 'suspend') {
        patch = {
          active: false,
          status: source === 'food' ? (product.status || 'suspended') : 'suspended',
          moderationStatus: 'suspended',
          moderationReason: reason,
          moderationPreviousActive: product.active === true,
          moderationPreviousStatus: clean(product.status || (product.active === true ? 'published' : 'inactive'), 40),
          moderatedBy: adminUid,
          moderatedAt: now,
          updatedAt: now,
        };
      } else {
        patch = {
          active: product.moderationPreviousActive === true,
          status: source === 'food'
            ? (product.moderationPreviousStatus || product.status || 'published')
            : (product.moderationPreviousStatus || 'published'),
          moderationStatus: FV.delete(),
          moderationReason: FV.delete(),
          moderationPreviousActive: FV.delete(),
          moderationPreviousStatus: FV.delete(),
          moderatedBy: adminUid,
          moderatedAt: now,
          updatedAt: now,
        };
      }
      tx.update(ref, patch);
      await writeAudit(tx, {
        adminUid,
        action: `product_${action}`,
        targetType: source === 'food' ? FOOD_MENU : PRODUCTS,
        targetId: productId,
        reason,
        before: { active: product.active === true, status: clean(product.status || '', 40), moderationStatus: clean(product.moderationStatus || '', 40) },
        after: { active: patch.active, status: typeof patch.status === 'string' ? patch.status : clean(product.status || '', 40), moderationStatus: action === 'suspend' ? 'suspended' : 'restored' },
      });
      return { duplicate: false, status: patch.status };
    });
    return res.json({ status: true, message: result.duplicate ? 'Product is already suspended.' : `Product ${action === 'suspend' ? 'suspended' : 'restored'}.`, ...result });
  } catch (error) {
    if (error.code === 'PRODUCT_NOT_FOUND') return fail(res, 404, 'Product not found.');
    if (error.code === 'SELLER_NOT_ACTIVE') return fail(res, 409, 'The seller storefront must be approved and active before this product can be restored.');
    if (error.code === 'PRODUCT_NOT_SUSPENDED') return fail(res, 409, 'This product is not currently suspended by marketplace moderation.');
    console.error('[Marketplace admin] Product moderation failed:', error.message || error);
    return fail(res, 500, 'Unable to update product moderation status.');
  }
}

async function moderateStore(req, res) {
  const adminUid = clean(req.user?.uid, 180);
  const storeId = clean(req.params.storeId, 180);
  const recordType = clean(req.body?.recordType || 'storefront', 30);
  const action = clean(req.body?.action || '', 30).toLowerCase();
  const reason = clean(req.body?.reason || '', 500);
  if (!storeId) return fail(res, 400, 'Store identifier is required.');
  if (!['storefront', 'legacyFood'].includes(recordType)) return fail(res, 400, 'Invalid store record type.');
  if (!['suspend', 'restore'].includes(action)) return fail(res, 400, 'Action must be suspend or restore.');
  if (action === 'suspend' && reason.length < 5) return fail(res, 400, 'Provide a moderation reason of at least 5 characters.');
  const collection = recordType === 'legacyFood' ? LEGACY_SELLERS : STOREFRONTS;
  const ref = db.collection(collection).doc(storeId);
  try {
    const result = await db.runTransaction(async (tx) => {
      const snap = await tx.get(ref);
      if (!snap.exists) throw Object.assign(new Error('STORE_NOT_FOUND'), { code: 'STORE_NOT_FOUND' });
      const store = snap.data() || {};
      if (action === 'restore') {
        if (store.status !== 'approved') throw Object.assign(new Error('STORE_NOT_APPROVED'), { code: 'STORE_NOT_APPROVED' });
        if (store.moderationStatus !== 'suspended') throw Object.assign(new Error('STORE_NOT_SUSPENDED'), { code: 'STORE_NOT_SUSPENDED' });
      }
      if (action === 'suspend' && store.moderationStatus === 'suspended') {
        return { duplicate: true, isActive: false };
      }
      if (action === 'suspend' && store.status !== 'approved') {
        throw Object.assign(new Error('STORE_NOT_APPROVED'), { code: 'STORE_NOT_APPROVED' });
      }
      const now = FV.serverTimestamp();
      const patch = action === 'suspend' ? {
        isActive: false,
        moderationStatus: 'suspended',
        moderationReason: reason,
        moderationPreviousIsActive: store.isActive !== false,
        moderatedBy: adminUid,
        moderatedAt: now,
        updatedAt: now,
      } : {
        isActive: store.moderationPreviousIsActive !== false,
        moderationStatus: FV.delete(),
        moderationReason: FV.delete(),
        moderationPreviousIsActive: FV.delete(),
        moderatedBy: adminUid,
        moderatedAt: now,
        updatedAt: now,
      };
      tx.update(ref, patch);
      await writeAudit(tx, {
        adminUid,
        action: `store_${action}`,
        targetType: collection,
        targetId: storeId,
        reason,
        before: { status: clean(store.status || '', 30), isActive: store.isActive !== false },
        after: { status: clean(store.status || '', 30), isActive: patch.isActive, moderationStatus: action === 'suspend' ? 'suspended' : 'restored' },
      });
      return { duplicate: false, isActive: patch.isActive };
    });
    return res.json({ status: true, message: result.duplicate ? 'Storefront is already suspended.' : `Storefront ${action === 'suspend' ? 'suspended' : 'restored'}.`, ...result });
  } catch (error) {
    if (error.code === 'STORE_NOT_FOUND') return fail(res, 404, 'Storefront not found.');
    if (error.code === 'STORE_NOT_APPROVED') return fail(res, 409, 'Only approved storefronts can be suspended or restored.');
    if (error.code === 'STORE_NOT_SUSPENDED') return fail(res, 409, 'This storefront is not suspended by marketplace moderation.');
    console.error('[Marketplace admin] Store moderation failed:', error.message || error);
    return fail(res, 500, 'Unable to update storefront moderation status.');
  }
}

module.exports = {
  overview,
  listProducts,
  listStores,
  listOrders,
  moderateProduct,
  moderateStore,
  requireMarketplaceAdmin,
};
