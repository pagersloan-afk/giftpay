'use strict';

const admin = require('firebase-admin');
const crypto = require('crypto');
const { verifyTransactionPin } = require('../services/transactionPin.service');
const { sendMarketplaceOrderNotifications, sendMarketplaceOrderStatusNotification, sendMarketplaceSellerCancellationNotification } = require('../services/marketplaceOrderNotification.service');
const FeeEngine = require('../../core/fees/fee_engine');
const foodMerchantPayout = require('../services/foodMerchantPayout.service');
const db = admin.firestore();
const FV = admin.firestore.FieldValue;
const PRODUCTS = 'marketplaceProducts';
const CHECKOUTS = 'marketplaceCheckouts';
const ORDERS = 'marketplaceSellerOrders';
const SELLERS = 'foodMerchants';
const STOREFRONTS = 'merchantStorefronts';

const clean = (v, n = 500) => String(v ?? '').trim().slice(0, n);
const moneyKobo = (v) => {
  const n = Number(v);
  if (!Number.isFinite(n) || n < 0 || n > 100000000000) return null;
  return Math.round((n + Number.EPSILON) * 100);
};
const naira = (k) => Math.round(k) / 100;
const uidOf = (req) => String(req.user?.uid || '');
const maskedMerchantUid = (uid) => {
  const value = String(uid || '');
  return value.length > 8 ? `${value.slice(0, 3)}…${value.slice(-3)}` : 'masked';
};
const fail = (res, status, message, code) => res.status(status).json({ status: false, ...(code ? { code } : {}), message });
const hash = (v) => crypto.createHash('sha256').update(String(v)).digest('hex');
const deliveryCodeSecret = () => String(process.env.FOOD_DELIVERY_CODE_SECRET || process.env.MARKETPLACE_DELIVERY_CODE_SECRET || '');
const deriveDeliveryCode = (orderId) => {
  const secret = deliveryCodeSecret();
  if (secret.length < 32) throw Object.assign(new Error('DELIVERY_CODE_NOT_CONFIGURED'), { code: 'DELIVERY_CODE_NOT_CONFIGURED' });
  const digest = crypto.createHmac('sha256', secret).update(String(orderId)).digest();
  const code = String(100000 + (digest.readUInt32BE(0) % 900000));
  return { code, codeHash: hash(code) };
};

function checkoutAggregate(sellerOrders) {
  const rows = Array.isArray(sellerOrders) ? sellerOrders : [];
  const statuses = rows.map((row) => String(row?.status || 'pending').toLowerCase());
  const terminal = statuses.length > 0 && statuses.every((status) => ['delivered', 'cancelled'].includes(status));
  const delivered = statuses.filter((status) => status === 'delivered').length;
  const cancelled = statuses.filter((status) => status === 'cancelled').length;
  let status = 'placed';
  if (terminal) status = delivered === 0 ? 'cancelled' : cancelled > 0 ? 'partially_cancelled' : 'completed';
  else if (cancelled > 0) status = 'partially_cancelled';
  else if (statuses.some((value) => ['shipped', 'delivered_pending_confirmation'].includes(value))) status = 'in_fulfilment';
  else if (statuses.some((value) => ['processing', 'ready_for_pickup'].includes(value))) status = 'processing';
  const paymentStatus = terminal
    ? (delivered === 0 ? 'refunded' : cancelled > 0 ? 'partially_refunded' : 'captured')
    : (cancelled > 0 ? 'partially_refunded' : 'reserved');
  return { status, paymentStatus, sellerOrderCount: rows.length, deliveredSellerCount: delivered, cancelledSellerCount: cancelled, activeSellerCount: statuses.length - delivered - cancelled };
}

function projectedSellerOrders(snap, changedOrderId, patch) {
  return snap.docs.map((doc) => ({ id: doc.id, ...(doc.data() || {}), ...(doc.id === changedOrderId ? patch : {}) }));
}

// Orders created before stockReservations was introduced are supported by
// falling back to their immutable checkout item lines. Only products that
// still have a finite stockQuantity are restored.
function stockReservationsForOrder(order) {
  const sourceRows = Array.isArray(order?.stockReservations)
    ? order.stockReservations
    : (Array.isArray(order?.items) ? order.items : []);
  const combined = new Map();
  for (const row of sourceRows) {
    const productId = clean(row?.productId, 180);
    const source = clean(row?.source || 'marketplace', 30).toLowerCase() === 'food' ? 'food' : 'marketplace';
    const quantity = Number(row?.quantity);
    if (!productId || !Number.isInteger(quantity) || quantity < 1 || quantity > 1500) continue;
    const key = `${source}:${productId}`;
    const previous = combined.get(key);
    combined.set(key, { productId, source, quantity: (previous?.quantity || 0) + quantity });
  }
  return [...combined.values()];
}

async function cancelOrderInTransaction(tx, { orderRef, order, actorUid, actorRole, reason }) {
  if (order.paymentStatus !== 'reserved') {
    throw Object.assign(new Error('PAYMENT_NOT_RESERVED'), { code: 'PAYMENT_NOT_RESERVED' });
  }
  const customerUid = clean(order.customerUid || order.userId, 180);
  const checkoutId = clean(order.checkoutId, 180);
  if (!customerUid || !checkoutId) {
    throw Object.assign(new Error('ORDER_LINK_MISSING'), { code: 'ORDER_LINK_MISSING' });
  }

  const customerWalletRef = db.collection('wallets').doc(customerUid);
  const checkoutRef = db.collection(CHECKOUTS).doc(checkoutId);
  const siblingQuery = db.collection(ORDERS).where('checkoutId', '==', checkoutId);
  const reservations = order.stockRestoredAt ? [] : stockReservationsForOrder(order);
  const stockRefs = reservations.map((entry) => db.collection(entry.source === 'food' ? 'foodMenu' : PRODUCTS).doc(entry.productId));
  const [customerWalletSnap, siblingSnap, checkoutSnap, ...stockSnaps] = await Promise.all([
    tx.get(customerWalletRef),
    tx.get(siblingQuery),
    tx.get(checkoutRef),
    ...stockRefs.map((ref) => tx.get(ref)),
  ]);
  if (!customerWalletSnap.exists) {
    throw Object.assign(new Error('CUSTOMER_WALLET_NOT_FOUND'), { code: 'CUSTOMER_WALLET_NOT_FOUND' });
  }

  const customerWallet = customerWalletSnap.data() || {};
  const balanceKobo = moneyKobo(customerWallet.balance ?? 0);
  const refundKobo = moneyKobo(order.total ?? order.subtotal);
  if (balanceKobo === null || refundKobo === null || refundKobo <= 0) {
    throw Object.assign(new Error('REFUND_AMOUNT_INVALID'), { code: 'REFUND_AMOUNT_INVALID' });
  }
  const transactions = Array.isArray(customerWallet.transactions) ? customerWallet.transactions : [];
  const debitId = `${checkoutId}_debit`;
  const debitEntry = transactions.find((entry) => entry && String(entry.id || '') === debitId);
  if (!debitEntry) {
    throw Object.assign(new Error('CUSTOMER_DEBIT_NOT_FOUND'), { code: 'CUSTOMER_DEBIT_NOT_FOUND' });
  }
  const debitAmountKobo = moneyKobo(debitEntry.amount ?? 0);
  if (debitAmountKobo === null || debitAmountKobo < refundKobo) {
    throw Object.assign(new Error('REFUND_AMOUNT_INVALID'), { code: 'REFUND_AMOUNT_INVALID' });
  }

  const now = FV.serverTimestamp();
  const refundId = `${orderRef.id}_refund`;
  const hasRefund = transactions.some((entry) => entry && String(entry.id || '') === refundId);
  const cancellationProjection = { status: 'cancelled', paymentStatus: 'refunded' };
  const postCancelAggregate = checkoutAggregate(projectedSellerOrders(siblingSnap, orderRef.id, cancellationProjection));
  const walletPatch = { updatedAt: now };
  if (!hasRefund) {
    walletPatch.balance = naira(balanceKobo + refundKobo);
    walletPatch.transactions = [
      ...transactions.map((entry) => {
        if (!entry || String(entry.id || '') !== debitId) return entry;
        const originalKobo = moneyKobo(entry.amount ?? 0);
        return {
          ...entry,
          amount: naira(Math.max(0, (originalKobo || 0) - refundKobo)),
          status: postCancelAggregate.activeSellerCount === 0 ? 'completed' : 'reserved',
          paymentStatus: postCancelAggregate.paymentStatus,
          updatedAt: new Date().toISOString(),
        };
      }),
      {
        id: refundId,
        type: 'credit',
        category: 'marketplace_order_refund',
        amount: naira(refundKobo),
        description: `Refund for cancelled marketplace order ${orderRef.id}`,
        reference: orderRef.id,
        checkoutId,
        status: 'completed',
        createdAt: new Date().toISOString(),
      },
    ];
  }
  tx.update(customerWalletRef, walletPatch);

  let restoredProducts = 0;
  let restoredUnits = 0;
  let skippedProducts = 0;
  if (!order.stockRestoredAt) {
    for (let i = 0; i < reservations.length; i++) {
      const reservation = reservations[i];
      const productSnap = stockSnaps[i];
      if (!productSnap?.exists) {
        skippedProducts++;
        continue;
      }
      const product = productSnap.data() || {};
      if (product.stockQuantity === null || product.stockQuantity === undefined) {
        // A product without a finite stockQuantity is treated as unlimited.
        skippedProducts++;
        continue;
      }
      const currentStock = Number(product.stockQuantity);
      if (!Number.isSafeInteger(currentStock) || currentStock < 0) {
        throw Object.assign(new Error('STOCK_RESTORATION_INVALID'), { code: 'STOCK_RESTORATION_INVALID' });
      }
      const nextStock = currentStock + reservation.quantity;
      if (!Number.isSafeInteger(nextStock)) {
        throw Object.assign(new Error('STOCK_RESTORATION_INVALID'), { code: 'STOCK_RESTORATION_INVALID' });
      }
      tx.update(stockRefs[i], { stockQuantity: nextStock, inStock: nextStock > 0, updatedAt: now });
      restoredProducts++;
      restoredUnits += reservation.quantity;
    }
  }

  const cancellationPatch = {
    status: 'cancelled',
    deliveryStatus: 'cancelled',
    paymentStatus: 'refunded',
    refundedAt: now,
    refundAmount: naira(refundKobo),
    updatedAt: now,
    stockRestoredAt: order.stockRestoredAt || now,
    stockRestoredProducts: order.stockRestoredAt ? Number(order.stockRestoredProducts || 0) : restoredProducts,
    stockRestoredUnits: order.stockRestoredAt ? Number(order.stockRestoredUnits || 0) : restoredUnits,
    stockRestoreSkippedProducts: order.stockRestoredAt ? Number(order.stockRestoreSkippedProducts || 0) : skippedProducts,
    statusHistory: FV.arrayUnion({
      status: 'cancelled',
      actorUid,
      actorRole,
      at: new Date().toISOString(),
      note: reason || null,
    }),
  };
  tx.update(orderRef, cancellationPatch);

  if (checkoutSnap.exists) {
    const aggregate = checkoutAggregate(projectedSellerOrders(siblingSnap, orderRef.id, cancellationPatch));
    const previousCheckout = checkoutSnap.data() || {};
    if (aggregate.status !== previousCheckout.status || aggregate.paymentStatus !== previousCheckout.paymentStatus) {
      tx.update(checkoutRef, {
        ...aggregate,
        updatedAt: now,
        statusHistory: FV.arrayUnion({
          status: aggregate.status,
          paymentStatus: aggregate.paymentStatus,
          actorUid,
          at: new Date().toISOString(),
          sourceOrderId: orderRef.id,
        }),
      });
    }
  }

  return {
    unchanged: false,
    orderId: orderRef.id,
    orderStatus: 'cancelled',
    paymentStatus: 'refunded',
    refundAmount: naira(refundKobo),
    stockRestoredProducts: restoredProducts,
    stockRestoredUnits: restoredUnits,
    stockRestoreSkippedProducts: skippedProducts,
    settlementReleased: false,
    checkoutStatus: checkoutSnap.exists ? postCancelAggregate.status : null,
  };
}

async function createCheckout(req, res) {
  const uid = uidOf(req);
  if (!uid) return fail(res, 401, 'Authentication required');
  const rawItems = Array.isArray(req.body?.items) ? req.body.items : [];
  if (!rawItems.length || rawItems.length > 30) return fail(res, 400, 'Add between 1 and 30 different products');
  const quantities = new Map();
  for (const row of rawItems) {
    const productId = clean(row?.productId, 180);
    const source = clean(row?.source || 'marketplace', 30).toLowerCase() === 'food' ? 'food' : 'marketplace';
    const quantity = Number(row?.quantity);
    if (!productId || !Number.isInteger(quantity) || quantity < 1 || quantity > 50) return fail(res, 400, 'Each item needs a valid product ID and quantity from 1 to 50');
    const key = `${source}:${productId}`;
    quantities.set(key, { productId, source, quantity: (quantities.get(key)?.quantity || 0) + quantity });
  }
  if ([...quantities.values()].some((q) => q.quantity > 50)) return fail(res, 400, 'Maximum quantity per product is 50');
  const address = clean(req.body?.deliveryAddress, 500);
  const phone = clean(req.body?.phone, 25);
  const notes = clean(req.body?.notes, 500);
  if (address.length < 5) return fail(res, 400, 'A valid delivery address is required');
  if (!/^[+0-9()\-\s]{7,25}$/.test(phone)) return fail(res, 400, 'A valid contact phone number is required');
  const key = clean(req.body?.idempotencyKey, 120);
  if (!/^[A-Za-z0-9_-]{12,120}$/.test(key)) return fail(res, 400, 'A valid checkout request key is required');

  // PIN verification is enforced server-side on the payment endpoint itself.
  // A client cannot bypass authorization by calling /checkout directly.
  const transactionPin = clean(req.body?.transactionPin, 4);
  if (!/^\d{4}$/.test(transactionPin)) {
    return fail(res, 400, 'Enter your 4-digit transaction PIN to authorize this payment', 'PIN_REQUIRED');
  }
  let pinResult;
  try {
    pinResult = await verifyTransactionPin(uid, transactionPin);
  } catch (pinError) {
    console.error('[Marketplace checkout] Transaction PIN verifier threw:', pinError.stack || pinError.message || pinError);
    return fail(res, 500, 'Unable to verify your transaction PIN right now', 'PIN_VERIFY_FAILED');
  }
  console.info('[Marketplace checkout] PIN verification completed', {
    uid,
    ok: Boolean(pinResult?.ok),
    code: pinResult?.code || (pinResult?.ok ? 'PIN_OK' : 'PIN_VERIFY_FAILED'),
  });
  if (!pinResult.ok) {
    const pinErrors = {
      PIN_LOCKED: [423, 'PIN verification is temporarily locked. Try again later.'],
      PIN_NOT_SET: [409, 'You have not set a transaction PIN. Set one before paying.'],
      PIN_INVALID: [401, 'Incorrect transaction PIN.'],
      PIN_REQUIRED: [400, 'Enter your 4-digit transaction PIN.'],
      AUTH_REQUIRED: [401, 'Please sign in again.'],
    };
    const mappedPin = pinErrors[pinResult.code] || [401, 'PIN verification failed.'];
    return res.status(mappedPin[0]).json({ status: false, code: pinResult.code || 'PIN_VERIFY_FAILED', message: mappedPin[1], attemptsRemaining: pinResult.attemptsRemaining, lockedUntil: pinResult.lockedUntil });
  }

  const checkoutId = hash(`${uid}:${key}`);
  const checkoutRef = db.collection(CHECKOUTS).doc(checkoutId);
  const walletRef = db.collection('wallets').doc(uid);
  const productEntries = [...quantities.values()];
  const productRefs = productEntries.map((entry) => db.collection(entry.source === 'food' ? 'foodMenu' : PRODUCTS).doc(entry.productId));
  try {
    const result = await db.runTransaction(async (tx) => {
      const previous = await tx.get(checkoutRef);
      if (previous.exists) return { duplicate: true, checkout: { id: checkoutId, ...previous.data() } };
      const [walletSnap, ...productSnaps] = await Promise.all([tx.get(walletRef), ...productRefs.map((ref) => tx.get(ref))]);
      if (!walletSnap.exists) throw Object.assign(new Error('WALLET_NOT_FOUND'), { code: 'WALLET_NOT_FOUND' });
      const wallet = walletSnap.data() || {};
      const balanceKobo = moneyKobo(wallet.balance ?? 0);
      if (balanceKobo === null) throw Object.assign(new Error('WALLET_BALANCE_INVALID'), { code: 'WALLET_BALANCE_INVALID' });

      // Resolve storefront ownership inside the same Firestore transaction.
      // Older marketplace listings can have a valid storefrontId but no
      // merchantUid. The approved storefront is the authoritative owner in
      // that case; never accept an owner supplied by the customer request.
      const productStoreRefs = productSnaps.map((snap, index) => {
        const data = snap.exists ? (snap.data() || {}) : {};
        const storeId = clean(data.storefrontId || data.storeId, 180);
        return storeId && !storeId.startsWith('legacy_')
          ? db.collection(STOREFRONTS).doc(storeId)
          : null;
      });
      const productStoreSnaps = await Promise.all(productStoreRefs.map((ref) => ref ? tx.get(ref) : Promise.resolve(null)));

      const sellerGroups = new Map();
      let subtotalKobo = 0;
      const allLines = [];
      for (let i = 0; i < productSnaps.length; i++) {
        const snap = productSnaps[i];
        const entry = productEntries[i];
        const quantity = entry.quantity;
        const p = snap.exists ? snap.data() || {} : null;
        const isFoodMenuItem = entry.source === 'food';
        if (!p || p.active !== true || (!isFoodMenuItem && p.status !== 'published') || p.inStock === false) throw Object.assign(new Error('PRODUCT_UNAVAILABLE'), { code: 'PRODUCT_UNAVAILABLE' });
        if (!['NGN'].includes(String(p.currency || 'NGN').toUpperCase())) throw Object.assign(new Error('CURRENCY_UNSUPPORTED'), { code: 'CURRENCY_UNSUPPORTED' });
        const unitKobo = moneyKobo(p.price);
        if (unitKobo === null || unitKobo <= 0) throw Object.assign(new Error('PRODUCT_PRICE_INVALID'), { code: 'PRODUCT_PRICE_INVALID' });
        const stock = p.stockQuantity === null || p.stockQuantity === undefined ? null : Number(p.stockQuantity);
        if (stock !== null && (!Number.isInteger(stock) || stock < quantity)) throw Object.assign(new Error('INSUFFICIENT_STOCK'), { code: 'INSUFFICIENT_STOCK' });
        const productStore = productStoreSnaps[i]?.exists ? (productStoreSnaps[i].data() || {}) : {};
        const sellerUid = clean(
          p.merchantUid || p.sellerUid || p.merchantId || p.ownerUid || p.ownerId || p.createdBy ||
          productStore.merchantUid || productStore.ownerUid ||
          (isFoodMenuItem ? process.env.FOOD_MERCHANT_UID : ''), 180
        );
        if (!sellerUid || sellerUid === uid) throw Object.assign(new Error('INVALID_SELLER'), { code: 'INVALID_SELLER' });
        const category = isFoodMenuItem ? 'food' : clean(p.category || productStore.category || '', 60);
        const storefrontId = clean(p.storefrontId || p.storeId || productStore.storefrontId || (isFoodMenuItem ? `legacy_food_${sellerUid}` : `legacy_${category || 'food'}_${sellerUid}`), 180);
        const lineTotalKobo = unitKobo * quantity;
        subtotalKobo += lineTotalKobo;
        const line = { productId: snap.id, source: entry.source, name: clean(p.name, 140), imageUrl: clean(p.imageUrl || p.image || p.images?.[0], 1000), category, categoryName: clean(p.categoryName || category, 100), quantity, unitPrice: naira(unitKobo), lineTotal: naira(lineTotalKobo), sellerUid, storefrontId, storeName: clean(p.storeName || p.restaurantName || 'GiftPay Seller', 120) };
        allLines.push(line);
        const groupKey = `${sellerUid}:${storefrontId}`;
        if (!sellerGroups.has(groupKey)) sellerGroups.set(groupKey, { sellerUid, storefrontId, category, lines: [], stockReservations: [] });
        const sellerGroup = sellerGroups.get(groupKey);
        sellerGroup.lines.push(line);
        if (stock !== null) sellerGroup.stockReservations.push({ productId: snap.id, source: entry.source, quantity });
      }
      if (sellerGroups.size > 20) throw Object.assign(new Error('TOO_MANY_SELLERS'), { code: 'TOO_MANY_SELLERS' });
      const sellerGroupsList = [...sellerGroups.values()];
      const sellerSnapshots = await Promise.all(sellerGroupsList.map(async (group) => {
        const storeSnap = group.storefrontId && !group.storefrontId.startsWith('legacy_')
          ? await tx.get(db.collection(STOREFRONTS).doc(group.storefrontId))
          : null;
        const legacySnap = await tx.get(db.collection(SELLERS).doc(group.sellerUid));
        const merchantStoresSnap = !storeSnap && group.category === 'food'
          ? await tx.get(db.collection(STOREFRONTS).where('merchantUid', '==', group.sellerUid))
          : null;
        return { group, storeSnap, legacySnap, merchantStoresSnap };
      }));
      const sellerValid = sellerSnapshots.every(({ group, storeSnap, legacySnap, merchantStoresSnap }) => {
        if (storeSnap?.exists) {
          const store = storeSnap.data() || {};
          if (store.merchantUid === group.sellerUid && store.status === 'approved' && store.isActive !== false) return true;
        }
        if (merchantStoresSnap?.docs?.some((doc) => {
          const store = doc.data() || {};
          return store.merchantUid === group.sellerUid && store.category === 'food' && store.status === 'approved' && store.isActive !== false;
        })) return true;
        if (legacySnap?.exists && group.category === 'food') {
          const legacy = legacySnap.data() || {};
          return legacy.status === 'approved' && legacy.isActive !== false && (!legacy.businessCategory || legacy.businessCategory === 'food');
        }
        const configuredLegacyFoodMerchant = clean(process.env.FOOD_MERCHANT_UID, 180);
        if (group.category === 'food' && configuredLegacyFoodMerchant && configuredLegacyFoodMerchant === group.sellerUid) return true;
        return false;
      });
      if (!sellerValid) throw Object.assign(new Error('SELLER_UNAVAILABLE'), { code: 'SELLER_UNAVAILABLE' });
      const foodGroupFlags = sellerGroupsList.map((group) => group.category === 'food' || group.lines.some((line) => line.source === 'food'));
      const configuredFoodDeliveryFeeKobo = foodGroupFlags.some(Boolean)
        ? moneyKobo(process.env.FOOD_DELIVERY_FEE_NGN || '0')
        : 0;
      if (configuredFoodDeliveryFeeKobo === null) throw Object.assign(new Error('DELIVERY_FEE_INVALID'), { code: 'DELIVERY_FEE_INVALID' });
      const sellerDeliveryFees = foodGroupFlags.map((isFoodGroup) => isFoodGroup ? configuredFoodDeliveryFeeKobo : 0);
      const deliveryFeeKobo = sellerDeliveryFees.reduce((sum, fee) => sum + fee, 0);
      const totalKobo = subtotalKobo + deliveryFeeKobo;
      if (balanceKobo < totalKobo) throw Object.assign(new Error('INSUFFICIENT_FUNDS'), { code: 'INSUFFICIENT_FUNDS' });

      const now = FV.serverTimestamp();
      // Delivery codes are deterministic per order and HMAC-protected. Only the
      // verifier is stored; the plaintext is recovered for the customer on demand.
      if (deliveryCodeSecret().length < 32) throw Object.assign(new Error('DELIVERY_CODE_NOT_CONFIGURED'), { code: 'DELIVERY_CODE_NOT_CONFIGURED' });
      const sellerOrderRefs = sellerGroupsList.map((group, index) => {
        const ref = db.collection(ORDERS).doc(hash(`${checkoutId}:${group.sellerUid}:${group.storefrontId}`));
        const delivery = deriveDeliveryCode(ref.id);
        return { ...group, deliveryFeeKobo: sellerDeliveryFees[index], ref, deliveryCodeHash: delivery.codeHash };
      });
      const checkout = { id: checkoutId, customerUid: uid, userId: uid, items: allLines, subtotal: naira(subtotalKobo), deliveryFee: naira(deliveryFeeKobo), total: naira(totalKobo), currency: 'NGN', deliveryAddress: address, phone, notes: notes || null, sellerCount: sellerGroups.size, sellerOrderIds: sellerOrderRefs.map((x) => x.ref.id), status: 'placed', paymentStatus: 'reserved', statusHistory: [{ status: 'placed', actorUid: uid, at: new Date().toISOString() }], createdAt: new Date().toISOString(), updatedAt: now };
      // All reads are complete before writes, as required by Firestore transactions.
      // Mirror the proven food-order wallet lifecycle: remove the amount from
      // available balance now, but keep it RESERVED until delivery is confirmed.
      tx.update(walletRef, {
        balance: naira(balanceKobo - totalKobo),
        transactions: FV.arrayUnion({
          id: `${checkoutId}_debit`, type: 'debit', category: 'marketplace_order',
          title: 'GiftPay Marketplace Order',
          amount: naira(totalKobo), description: `Marketplace checkout ${checkoutId.slice(0, 12)}`,
          reference: checkoutId, status: 'reserved', paymentStatus: 'reserved',
          createdAt: new Date().toISOString(),
        }),
        updatedAt: now,
      });
      tx.create(checkoutRef, checkout);
      for (const entry of sellerOrderRefs) {
        const lines = entry.lines;
        const sellerSubtotal = lines.reduce((sum, line) => sum + moneyKobo(line.lineTotal), 0);
        const sellerTotal = sellerSubtotal + entry.deliveryFeeKobo;
        tx.create(entry.ref, {
          id: entry.ref.id, checkoutId, customerUid: uid, userId: uid,
          sellerUid: entry.sellerUid, merchantUid: entry.sellerUid,
          storefrontId: entry.storefrontId,
          category: lines[0]?.category || null,
          categoryName: lines[0]?.categoryName || lines[0]?.category || null,
          storeName: lines[0]?.storeName || 'GiftPay Seller', items: lines,
          // Records exactly which finite stock quantities this checkout reserved.
          stockReservations: Array.isArray(entry.stockReservations) ? entry.stockReservations : [],
          stockRestoredAt: null,
          subtotal: naira(sellerSubtotal), deliveryFee: naira(entry.deliveryFeeKobo), total: naira(sellerTotal),
          currency: 'NGN', deliveryAddress: address, phone, notes: notes || null,
          status: 'pending', paymentStatus: 'reserved', deliveryStatus: 'awaiting_seller',
          deliveryCodeHash: entry.deliveryCodeHash, deliveryConfirmationRequired: true,
          statusHistory: [{ status: 'pending', actorUid: uid, at: new Date().toISOString() }],
          createdAt: now, updatedAt: now,
        });
      }
      for (let i = 0; i < productSnaps.length; i++) {
        const p = productSnaps[i].data() || {};
        if (p.stockQuantity !== null && p.stockQuantity !== undefined) {
          const remaining = Number(p.stockQuantity) - productEntries[i].quantity;
          tx.update(productRefs[i], { stockQuantity: remaining, inStock: remaining > 0, updatedAt: now });
        }
      }
      return { duplicate: false, checkout: { ...checkout, id: checkoutId }, sellerOrders: sellerOrderRefs.map((x) => x.ref.id) };
    });
    console.info('[Marketplace checkout] Checkout transaction committed', {
      checkoutId,
      duplicate: Boolean(result.duplicate),
      sellerOrderCount: Array.isArray(result.sellerOrders) ? result.sellerOrders.length : undefined,
    });
    if (!result.duplicate) {
      // Do not make a committed checkout wait on SMTP or push-provider latency.
      // Notification failures are isolated from the payment response.
      sendMarketplaceOrderNotifications({ checkout: result.checkout, sellerOrderIds: result.sellerOrders || [] })
        .catch((notificationError) => console.error('[Marketplace checkout] Post-commit notification failed:', notificationError.message || notificationError));
    }
    return res.status(result.duplicate ? 200 : 201).json({ status: true, duplicate: result.duplicate, message: result.duplicate ? 'This checkout was already processed' : 'Marketplace order placed successfully', ...result });
  } catch (error) {
    const code = error.code || error.message;
    const mapped = { DELIVERY_CODE_NOT_CONFIGURED: [503, 'Marketplace delivery-code security is not configured. Set FOOD_DELIVERY_CODE_SECRET to a random secret of at least 32 characters.'], WALLET_NOT_FOUND: [409, 'Wallet not found'], WALLET_BALANCE_INVALID: [409, 'Wallet balance could not be validated'], PRODUCT_UNAVAILABLE: [409, 'One or more products are no longer available'], PRODUCT_PRICE_INVALID: [409, 'A product price could not be validated'], INSUFFICIENT_STOCK: [409, 'One or more products do not have enough stock'], CURRENCY_UNSUPPORTED: [409, 'Marketplace checkout currently supports NGN products only'], INVALID_SELLER: [409, 'This product listing is missing a valid merchant owner. Ask the seller to update and republish the listing.'], TOO_MANY_SELLERS: [400, 'A checkout can contain products from at most 20 sellers'], DELIVERY_FEE_INVALID: [500, 'Food delivery fee configuration is invalid'], SELLER_UNAVAILABLE: [409, 'A seller is currently unavailable'], INSUFFICIENT_FUNDS: [402, 'Insufficient available wallet balance'] };
    if (mapped[code]) return fail(res, mapped[code][0], mapped[code][1], code);
    console.error('Marketplace checkout error:', error.message || error);
    return fail(res, 500, 'Unable to complete marketplace checkout');
  }
}

async function listCustomerOrders(req, res) {
  const uid = uidOf(req); if (!uid) return fail(res, 401, 'Authentication required');
  try {
    const [snap, checkoutSnap] = await Promise.all([
      db.collection(ORDERS).where('customerUid', '==', uid).limit(200).get(),
      db.collection(CHECKOUTS).where('customerUid', '==', uid).limit(100).get(),
    ]);
    const orders = snap.docs.map((d) => { const row = { id: d.id, ...d.data() }; delete row.deliveryCodeHash; delete row.stockReservations; delete row.deliveryCodeAttempts; delete row.deliveryCodeLockedUntil; return row; }).sort((a,b) => {
      const time = (v) => v?.toMillis ? v.toMillis() : (v?._seconds ? v._seconds * 1000 : (Date.parse(v) || 0));
      return time(b.createdAt) - time(a.createdAt);
    });
    const checkouts = checkoutSnap.docs.map((d) => ({ id: d.id, ...d.data() })).sort((a,b) => {
      const time = (v) => v?.toMillis ? v.toMillis() : (v?._seconds ? v._seconds * 1000 : (Date.parse(v) || 0));
      return time(b.createdAt) - time(a.createdAt);
    });
    return res.json({ status: true, orders, checkouts });
  } catch (e) { console.error('Marketplace customer orders:', e.message || e); return fail(res, 500, 'Unable to load marketplace orders'); }
}

async function getCustomerCheckoutReceipt(req, res) {
  const uid = uidOf(req);
  if (!uid) return fail(res, 401, 'Authentication required');
  const checkoutId = clean(req.params.checkoutId, 180);
  if (!checkoutId) return fail(res, 400, 'Checkout reference is required');

  try {
    const checkoutRef = db.collection(CHECKOUTS).doc(checkoutId);
    const checkoutSnap = await checkoutRef.get();
    if (!checkoutSnap.exists) return fail(res, 404, 'Marketplace receipt not found');

    const checkout = checkoutSnap.data() || {};
    if (clean(checkout.customerUid || checkout.userId, 180) !== uid) {
      return fail(res, 404, 'Marketplace receipt not found');
    }

    const sellerOrderIds = Array.isArray(checkout.sellerOrderIds)
      ? checkout.sellerOrderIds.map((id) => clean(id, 180)).filter(Boolean)
      : [];
    const orderSnaps = await Promise.all(
      sellerOrderIds.map((id) => db.collection(ORDERS).doc(id).get())
    );
    const orders = orderSnaps.filter((snap) => snap.exists).map((snap) => {
      const row = { id: snap.id, ...(snap.data() || {}) };
      delete row.deliveryCodeHash;
      delete row.stockReservations;
      delete row.deliveryCodeAttempts;
      delete row.deliveryCodeLockedUntil;
      return row;
    });

    return res.json({
      status: true,
      checkout: { id: checkoutSnap.id, ...checkout },
      orders,
    });
  } catch (error) {
    console.error('Marketplace checkout receipt:', error.message || error);
    return fail(res, 500, 'Unable to load this marketplace receipt');
  }
}

async function listSellerOrders(req, res) {
  const uid = uidOf(req); if (!uid) return fail(res, 401, 'Authentication required');
  const storefrontId = clean(req.query?.storefrontId, 180);
  try {
    let approved = false;
    let storefrontCategory = '';
    let approvalReason = 'not_checked';
    if (storefrontId && !storefrontId.startsWith('legacy_')) {
      const store = await db.collection(STOREFRONTS).doc(storefrontId).get();
      const data = store.exists ? store.data() || {} : {};
      storefrontCategory = clean(data.category, 60);
      approved = store.exists && data.merchantUid === uid && data.status === 'approved' && data.isActive !== false;
      approvalReason = !store.exists ? 'storefront_not_found'
        : data.merchantUid !== uid ? 'merchant_uid_mismatch'
        : data.status !== 'approved' ? `status_${clean(data.status, 30) || 'missing'}`
        : data.isActive === false ? 'inactive' : 'approved';
    } else {
      const seller = await db.collection(SELLERS).doc(uid).get();
      const data = seller.exists ? seller.data() || {} : {};
      storefrontCategory = clean(data.businessCategory || 'food', 60);
      approved = seller.exists && data.status === 'approved' && data.isActive !== false;
      approvalReason = !seller.exists ? 'legacy_seller_record_not_found'
        : data.status !== 'approved' ? `legacy_status_${clean(data.status, 30) || 'missing'}`
        : data.isActive === false ? 'legacy_inactive' : 'approved';
    }
    if (!approved) {
      console.warn('[Marketplace seller orders] Access denied', {
        uid: maskedMerchantUid(uid),
        storefrontIdType: storefrontId.startsWith('legacy_') ? 'legacy' : storefrontId ? 'storefront' : 'missing',
        approvalReason,
        category: storefrontCategory || 'unknown',
      });
      return fail(res, 403, 'Approved storefront access required');
    }

    // Read both the canonical sellerUid and the merchantUid alias. This also
    // keeps orders created by earlier marketplace versions visible.
    const [bySeller, byMerchant] = await Promise.all([
      db.collection(ORDERS).where('sellerUid', '==', uid).limit(300).get(),
      db.collection(ORDERS).where('merchantUid', '==', uid).limit(300).get(),
    ]);
    const unique = new Map();
    for (const doc of [...bySeller.docs, ...byMerchant.docs]) unique.set(doc.id, { id: doc.id, ...doc.data() });
    let rows = [...unique.values()].map((row) => { const safe = { ...row }; delete safe.deliveryCodeHash; delete safe.stockReservations; delete safe.deliveryCodeAttempts; delete safe.deliveryCodeLockedUntil; return safe; });
    if (storefrontId) {
      const exact = rows.filter((row) => clean(row.storefrontId, 180) === storefrontId);
      // Older/imported listings sometimes have a generated legacy storefront
      // ID. If no exact match exists, show orders for this merchant category
      // rather than presenting an empty dashboard.
      rows = exact.length ? exact : rows.filter((row) =>
        clean(row.category, 60) === storefrontCategory ||
        clean(row.storefrontId, 180) === `legacy_${storefrontCategory}_${uid}`
      );
    }
    rows.sort((a,b) => {
      const time = (v) => v?.toMillis ? v.toMillis() : (v?._seconds ? v._seconds * 1000 : (Date.parse(v) || 0));
      return time(b.createdAt) - time(a.createdAt);
    });
    console.info('[Marketplace seller orders] Orders loaded', {
      uid: maskedMerchantUid(uid),
      storefrontIdType: storefrontId.startsWith('legacy_') ? 'legacy' : storefrontId ? 'storefront' : 'missing',
      category: storefrontCategory || null,
      count: rows.length,
    });
    return res.json({ status: true, orders: rows });
  } catch (e) { console.error('Marketplace seller orders:', e.message || e); return fail(res, 500, 'Unable to load seller orders'); }
}

async function updateSellerOrder(req, res) {
  const uid = uidOf(req); if (!uid) return fail(res, 401, 'Authentication required');
  const status = clean(req.body?.status, 30);
  const allowed = new Set(['processing', 'ready_for_pickup', 'shipped', 'delivered_pending_confirmation', 'cancelled']);
  if (!allowed.has(status)) return fail(res, 400, 'Choose a supported order status');
  const trackingNumber = clean(req.body?.trackingNumber, 100);
  const courierName = clean(req.body?.courierName, 100);
  const deliveryNote = clean(req.body?.deliveryNote, 500);
  if (status === 'shipped' && !deliveryNote && !courierName) {
    return fail(res, 400, 'Add a courier or delivery note before dispatch');
  }
  try {
    const requestedStorefrontId = clean(req.body?.storefrontId, 180);
    let requestedCategory = '';
    if (requestedStorefrontId && !requestedStorefrontId.startsWith('legacy_')) {
      const storeSnap = await db.collection(STOREFRONTS).doc(requestedStorefrontId).get();
      if (!storeSnap.exists || storeSnap.data()?.merchantUid !== uid || storeSnap.data()?.status !== 'approved' || storeSnap.data()?.isActive === false) {
        return fail(res, 403, 'Approved storefront access required');
      }
      requestedCategory = clean(storeSnap.data()?.category, 60);
    } else if (requestedStorefrontId) {
      const sellerSnap = await db.collection(SELLERS).doc(uid).get();
      requestedCategory = clean(sellerSnap.data()?.businessCategory || 'food', 60);
    }
    const ref = db.collection(ORDERS).doc(clean(req.params.orderId, 180));
    const result = await db.runTransaction(async (tx) => {
      const snap = await tx.get(ref);
      const orderData = snap.exists ? (snap.data() || {}) : {};
      const belongsToMerchant = orderData.sellerUid === uid || orderData.merchantUid === uid;
      const belongsToStorefront = !requestedStorefrontId || orderData.storefrontId === requestedStorefrontId || (requestedCategory && orderData.category === requestedCategory);
      if (!snap.exists || !belongsToMerchant || !belongsToStorefront) throw Object.assign(new Error('ORDER_NOT_FOUND'), { code: 'ORDER_NOT_FOUND' });
      const order = snap.data() || {};
      const current = order.status;
      if (current === status) return { unchanged: true, orderId: ref.id, orderStatus: current, paymentStatus: order.paymentStatus };
      const transitions = { pending: ['processing', 'cancelled'], placed: ['processing', 'cancelled'], processing: ['ready_for_pickup', 'shipped', 'cancelled'], ready_for_pickup: ['shipped', 'cancelled'], shipped: ['delivered_pending_confirmation'], delivered_pending_confirmation: [], delivered: [], cancelled: [] };
      if (!(transitions[current] || []).includes(status)) throw Object.assign(new Error('INVALID_TRANSITION'), { code: 'INVALID_TRANSITION', current });
      if (status === 'cancelled') {
        return cancelOrderInTransaction(tx, {
          orderRef: ref,
          order,
          actorUid: uid,
          actorRole: 'seller',
          reason: deliveryNote || 'Seller cancelled the order',
        });
      }

      const now = FV.serverTimestamp();
      const effectiveTrackingNumber = status === 'shipped'
        ? (clean(order.trackingNumber, 100) || trackingNumber || `GP-${Date.now().toString(36).toUpperCase()}-${crypto.randomBytes(5).toString('hex').toUpperCase()}`)
        : (clean(order.trackingNumber, 100) || trackingNumber);
      const checkoutRef = db.collection(CHECKOUTS).doc(clean(order.checkoutId, 180));
      const siblingQuery = db.collection(ORDERS).where('checkoutId', '==', clean(order.checkoutId, 180));
      const [siblingSnap, checkoutSnap] = await Promise.all([tx.get(siblingQuery), tx.get(checkoutRef)]);
      const patch = {
        status, deliveryStatus: status, updatedAt: now,
        statusHistory: FV.arrayUnion({
          status,
          actorUid: uid,
          actorRole: 'seller',
          at: new Date().toISOString(),
          note: deliveryNote || (status === 'shipped' ? `GiftPay tracking reference ${effectiveTrackingNumber} generated` : null),
        }),
        ...(status === 'shipped' && effectiveTrackingNumber ? { trackingNumber: effectiveTrackingNumber } : {}),
        ...(courierName ? { courierName } : {}),
        ...(deliveryNote ? { deliveryNote } : {}),
        ...(status === 'delivered_pending_confirmation' ? { deliveryConfirmationRequired: true } : {}),
      };
      tx.update(ref, patch);
      if (checkoutSnap.exists) {
        const aggregate = checkoutAggregate(projectedSellerOrders(siblingSnap, ref.id, patch));
        const previousCheckout = checkoutSnap.data() || {};
        if (aggregate.status !== previousCheckout.status || aggregate.paymentStatus !== previousCheckout.paymentStatus) {
          tx.update(checkoutRef, {
            ...aggregate,
            updatedAt: now,
            statusHistory: FV.arrayUnion({ status: aggregate.status, paymentStatus: aggregate.paymentStatus, actorUid: uid, at: new Date().toISOString(), sourceOrderId: ref.id }),
          });
        }
      }
      return { unchanged: false, orderId: ref.id, orderStatus: status, paymentStatus: order.paymentStatus, refundAmount: null, settlementReleased: false, checkoutStatus: checkoutSnap.exists ? checkoutAggregate(projectedSellerOrders(siblingSnap, ref.id, patch)).status : null };
    });
    if (!result.unchanged) {
      db.collection(ORDERS).doc(result.orderId).get().then((orderSnap) => {
        const order = orderSnap.exists ? orderSnap.data() || {} : {};
        return sendMarketplaceOrderStatusNotification({ userId: clean(order.customerUid || order.userId, 180), order, status, checkoutStatus: result.checkoutStatus });
      }).catch((notificationError) => console.error('[Marketplace order status] Notification failed:', notificationError.message || notificationError));
    }
    return res.json({ status: true, message: result.unchanged ? 'Order status is already set' : status === 'cancelled' ? (result.stockRestoreSkippedProducts > 0 ? 'Order cancelled and customer refunded; some stock entries need manual review' : 'Order cancelled, customer refunded and reserved stock restored') : 'Seller order updated', ...result });
  } catch (e) {
    if (e.code === 'ORDER_NOT_FOUND') return fail(res, 404, 'Order not found');
    if (e.code === 'INVALID_TRANSITION') return fail(res, 409, `Cannot change order from ${e.current} to ${status}`);
    if (e.code === 'PAYMENT_NOT_RESERVED') return fail(res, 409, 'Order payment is not in a refundable reserved state');
    if (e.code === 'CUSTOMER_WALLET_NOT_FOUND') return fail(res, 409, 'Customer wallet was not found; refund was not completed');
    if (e.code === 'CUSTOMER_DEBIT_NOT_FOUND') return fail(res, 409, 'The original checkout debit was not found; refund was not completed');
    if (e.code === 'REFUND_AMOUNT_INVALID') return fail(res, 409, 'Order refund amount or customer wallet balance is invalid');
    if (e.code === 'ORDER_LINK_MISSING') return fail(res, 409, 'Order customer or checkout reference is missing');
    if (e.code === 'STOCK_RESTORATION_INVALID') return fail(res, 409, 'Product stock could not be restored safely; support review is required');
    console.error('Marketplace seller order update:', e.message || e);
    return fail(res, 500, 'Unable to update this order');
  }
}

async function cancelCustomerOrder(req, res) {
  const uid = uidOf(req);
  if (!uid) return fail(res, 401, 'Authentication required');
  const orderId = clean(req.params.orderId, 180);
  if (!orderId) return fail(res, 400, 'Order ID is required');
  try {
    const orderRef = db.collection(ORDERS).doc(orderId);
    const result = await db.runTransaction(async (tx) => {
      const orderSnap = await tx.get(orderRef);
      if (!orderSnap.exists) throw Object.assign(new Error('ORDER_NOT_FOUND'), { code: 'ORDER_NOT_FOUND' });
      const order = orderSnap.data() || {};
      if (clean(order.customerUid || order.userId, 180) !== uid) {
        throw Object.assign(new Error('ORDER_NOT_FOUND'), { code: 'ORDER_NOT_FOUND' });
      }
      if (order.status === 'cancelled' && order.paymentStatus === 'refunded') {
        return {
          unchanged: true,
          orderId: orderRef.id,
          orderStatus: 'cancelled',
          paymentStatus: 'refunded',
          refundAmount: Number(order.refundAmount || 0),
          stockRestoredProducts: Number(order.stockRestoredProducts || 0),
          stockRestoredUnits: Number(order.stockRestoredUnits || 0),
          checkoutStatus: null,
        };
      }
      if (!['pending', 'placed'].includes(String(order.status || '').toLowerCase())) {
        throw Object.assign(new Error('CUSTOMER_CANCELLATION_NOT_ALLOWED'), { code: 'CUSTOMER_CANCELLATION_NOT_ALLOWED' });
      }
      return cancelOrderInTransaction(tx, {
        orderRef,
        order,
        actorUid: uid,
        actorRole: 'customer',
        reason: clean(req.body?.reason || 'Customer requested cancellation', 300),
      });
    });

    if (!result.unchanged) {
      const orderSnap = await orderRef.get();
      const order = orderSnap.exists ? orderSnap.data() || {} : {};
      const sellerUid = clean(order.sellerUid || order.merchantUid, 180);
      if (sellerUid) {
        // Seller notifications are best-effort and never affect the refund transaction.
        sendMarketplaceSellerCancellationNotification({ sellerUid, order: { ...order, id: result.orderId } })
          .catch((notificationError) => console.error('[Marketplace customer cancellation] Seller notification failed:', notificationError.message || notificationError));
      }
    }
    return res.json({ status: true, message: result.unchanged ? 'This order was already cancelled and refunded' : (result.stockRestoreSkippedProducts > 0 ? 'Order cancelled and wallet refunded; some stock entries need seller review' : 'Order cancelled, your wallet has been refunded and reserved stock restored'), ...result });
  } catch (e) {
    if (e.code === 'ORDER_NOT_FOUND') return fail(res, 404, 'Order not found');
    if (e.code === 'CUSTOMER_CANCELLATION_NOT_ALLOWED') return fail(res, 409, 'You can only cancel an order before the seller accepts it');
    if (e.code === 'PAYMENT_NOT_RESERVED') return fail(res, 409, 'Order payment is not in a refundable reserved state');
    if (e.code === 'CUSTOMER_WALLET_NOT_FOUND') return fail(res, 409, 'Customer wallet was not found; refund was not completed');
    if (e.code === 'CUSTOMER_DEBIT_NOT_FOUND') return fail(res, 409, 'The original checkout debit was not found; refund was not completed');
    if (e.code === 'REFUND_AMOUNT_INVALID') return fail(res, 409, 'Order refund amount or customer wallet balance is invalid');
    if (e.code === 'ORDER_LINK_MISSING') return fail(res, 409, 'Order customer or checkout reference is missing');
    if (e.code === 'STOCK_RESTORATION_INVALID') return fail(res, 409, 'Product stock could not be restored safely; support review is required');
    console.error('Marketplace customer cancellation:', e.message || e);
    return fail(res, 500, 'Unable to cancel this marketplace order');
  }
}

async function getCustomerDeliveryCode(req, res) {
  const uid = uidOf(req);
  if (!uid) return fail(res, 401, 'Authentication required');
  const orderId = clean(req.params.orderId, 180);
  if (!orderId) return fail(res, 400, 'Order ID is required');
  try {
    const ref = db.collection(ORDERS).doc(orderId);
    const snap = await ref.get();
    if (!snap.exists) return fail(res, 404, 'Order not found');
    const order = snap.data() || {};
    if (clean(order.customerUid || order.userId, 180) !== uid) return fail(res, 403, 'Access denied');
    if (String(order.status || '') !== 'delivered_pending_confirmation' || order.paymentStatus !== 'reserved') {
      return fail(res, 409, 'The delivery code becomes available after the seller marks the order as delivered, pending your confirmation');
    }
    const { code, codeHash } = deriveDeliveryCode(orderId);
    const stored = String(order.deliveryCodeHash || '');
    const a = Buffer.from(codeHash, 'hex');
    const b = Buffer.from(stored, 'hex');
    if (!/^[a-f0-9]{64}$/i.test(stored) || a.length !== b.length || !crypto.timingSafeEqual(a, b)) {
      return fail(res, 409, 'This order delivery code cannot be recovered. Please contact support.');
    }
    return res.json({ status: true, deliveryCode: code, maskedCode: '••••••' });
  } catch (e) {
    if (e.code === 'DELIVERY_CODE_NOT_CONFIGURED') return fail(res, 503, 'Delivery code recovery is not configured');
    console.error('Marketplace delivery code recovery:', e.message || e);
    return fail(res, 500, 'Unable to retrieve the delivery code');
  }
}

async function confirmSellerDelivery(req, res) {
  const uid = uidOf(req);
  const suppliedCode = clean(req.body?.deliveryCode, 6);
  if (!/^\d{6}$/.test(suppliedCode)) return fail(res, 400, 'Enter the six-digit delivery code', 'DELIVERY_CODE_REQUIRED');
  if (!uid) return fail(res, 401, 'Authentication required');
  const orderId = clean(req.params.orderId, 180);
  const requestedStorefrontId = clean(req.body?.storefrontId, 180);
  if (!orderId) return fail(res, 400, 'Order ID is required');
  if (!requestedStorefrontId) return fail(res, 400, 'Storefront ID is required');
  try {
    let requestedCategory = '';
    if (!requestedStorefrontId.startsWith('legacy_')) {
      const storeSnap = await db.collection(STOREFRONTS).doc(requestedStorefrontId).get();
      const store = storeSnap.exists ? storeSnap.data() || {} : {};
      if (!storeSnap.exists || store.merchantUid !== uid || store.status !== 'approved' || store.isActive === false) {
        return fail(res, 403, 'Approved storefront access required');
      }
      requestedCategory = clean(store.category, 60);
    } else {
      const sellerSnap = await db.collection(SELLERS).doc(uid).get();
      const seller = sellerSnap.exists ? sellerSnap.data() || {} : {};
      if (!sellerSnap.exists || seller.status !== 'approved' || seller.isActive === false) {
        return fail(res, 403, 'Approved storefront access required');
      }
      requestedCategory = clean(seller.businessCategory || 'food', 60);
    }

    const orderRef = db.collection(ORDERS).doc(orderId);
    const result = await db.runTransaction(async (tx) => {
      const orderSnap = await tx.get(orderRef);
      if (!orderSnap.exists) {
        throw Object.assign(new Error('ORDER_NOT_FOUND'), { code: 'ORDER_NOT_FOUND' });
      }
      const order = orderSnap.data() || {};
      const orderSellerUid = clean(order.sellerUid || order.merchantUid, 180);
      const orderStorefrontId = clean(order.storefrontId, 180);
      const belongsToStorefront = orderStorefrontId === requestedStorefrontId ||
        (orderStorefrontId.startsWith('legacy_') && requestedCategory && clean(order.category, 60) === requestedCategory);
      if (orderSellerUid !== uid || !belongsToStorefront) {
        throw Object.assign(new Error('ORDER_NOT_FOUND'), { code: 'ORDER_NOT_FOUND' });
      }
      if (order.status === 'delivered' && order.paymentStatus === 'captured') {
        const alreadySettled = ['credited_to_wallet', 'settled'].includes(String(order.settlementStatus || ''));
        const foodOrder = String(order.category || '').toLowerCase() === 'food' || (Array.isArray(order.items) && order.items.some((item) => item?.source === 'food'));
        if (alreadySettled && !foodOrder) {
          return { duplicate: true, orderId: orderRef.id, settlementStatus: order.settlementStatus, amount: Number(order.settlementAmount || 0), foodPayout: false };
        }
        if (alreadySettled && foodOrder) {
          return { duplicate: true, orderId: orderRef.id, settlementStatus: order.settlementStatus, amount: Number(order.settlementAmount || order.merchantSettlementAmount || 0), foodPayout: false };
        }
        if (foodOrder && order.payoutReference) {
          return { duplicate: true, orderId: orderRef.id, settlementStatus: order.settlementStatus || 'pending', amount: Number(order.settlementAmount || order.merchantSettlementAmount || 0), foodPayout: true, merchantUid: clean(order.sellerUid || order.merchantUid, 180), payoutReference: order.payoutReference, checkoutId: order.checkoutId };
        }
      }
      if (order.status !== 'delivered_pending_confirmation' || order.paymentStatus !== 'reserved') {
        throw Object.assign(new Error('DELIVERY_NOT_AWAITING_CONFIRMATION'), { code: 'DELIVERY_NOT_AWAITING_CONFIRMATION' });
      }
      const nowMs = Date.now();
      const lockedUntilMs = order.deliveryCodeLockedUntil?.toMillis
        ? order.deliveryCodeLockedUntil.toMillis()
        : (Date.parse(order.deliveryCodeLockedUntil || '') || 0);
      if (lockedUntilMs > nowMs) {
        return { deliveryCodeLocked: true, retryAfterSeconds: Math.max(1, Math.ceil((lockedUntilMs - nowMs) / 1000)) };
      }

      const suppliedHash = hash(suppliedCode);
      const expectedHash = String(order.deliveryCodeHash || '');
      const suppliedBuffer = Buffer.from(suppliedHash, 'hex');
      const expectedBuffer = Buffer.from(expectedHash, 'hex');
      const codeMatches = /^[a-f0-9]{64}$/i.test(expectedHash) &&
        suppliedBuffer.length === expectedBuffer.length &&
        crypto.timingSafeEqual(suppliedBuffer, expectedBuffer);
      if (!codeMatches) {
        const previousAttempts = lockedUntilMs > 0 ? 0 : Math.max(0, Number(order.deliveryCodeAttempts || 0));
        const attempts = previousAttempts + 1;
        const shouldLock = attempts >= 5;
        const lockUntil = shouldLock ? admin.firestore.Timestamp.fromMillis(nowMs + 15 * 60 * 1000) : null;
        tx.update(orderRef, {
          deliveryCodeAttempts: attempts,
          deliveryCodeLockedUntil: lockUntil || FV.delete(),
          updatedAt: FV.serverTimestamp(),
        });
        return {
          invalidDeliveryCode: true,
          deliveryCodeLocked: shouldLock,
          attemptsRemaining: Math.max(0, 5 - attempts),
          retryAfterSeconds: shouldLock ? 15 * 60 : 0,
        };
      }
      const sellerUid = clean(order.sellerUid || order.merchantUid, 180);
      if (!sellerUid) throw Object.assign(new Error('SELLER_UID_MISSING'), { code: 'SELLER_UID_MISSING' });
      const customerUid = clean(order.customerUid || order.userId, 180);
      const checkoutId = clean(order.checkoutId, 180);
      if (!customerUid || !checkoutId) throw Object.assign(new Error('ORDER_LINK_MISSING'), { code: 'ORDER_LINK_MISSING' });
      const isFood = String(order.category || '').toLowerCase() === 'food' || (Array.isArray(order.items) && order.items.some((item) => item?.source === 'food'));
      const subtotalKobo = moneyKobo(order.subtotal);
      const deliveryFeeKobo = moneyKobo(order.deliveryFee ?? 0);
      const totalKobo = moneyKobo(order.total ?? order.subtotal);
      if (subtotalKobo === null || subtotalKobo <= 0 || deliveryFeeKobo === null || totalKobo === null || subtotalKobo + deliveryFeeKobo !== totalKobo) {
        throw Object.assign(new Error('INVALID_SETTLEMENT_AMOUNT'), { code: 'INVALID_SETTLEMENT_AMOUNT' });
      }
      const customerWalletRef = db.collection('wallets').doc(customerUid);
      const siblingQuery = db.collection(ORDERS).where('checkoutId', '==', checkoutId);
      const checkoutRef = db.collection(CHECKOUTS).doc(checkoutId);
      const payableRef = db.collection('foodMerchantPayables').doc(orderRef.id);
      const sellerWalletRef = db.collection('wallets').doc(sellerUid);
      const ledgerReference = `GPMKT_WALLET_${hash(orderRef.id).slice(0, 24).toUpperCase()}`;
      const ledgerRef = db.collection('wallet_ledger').doc(`${ledgerReference}_credit`);
      const [customerWalletSnap, siblingSnap, checkoutSnap, sellerWalletSnap, ledgerSnap, payableSnap] = await Promise.all([
        tx.get(customerWalletRef), tx.get(siblingQuery), tx.get(checkoutRef),
        isFood ? Promise.resolve(null) : tx.get(sellerWalletRef),
        isFood ? Promise.resolve(null) : tx.get(ledgerRef),
        isFood ? tx.get(payableRef) : Promise.resolve(null),
      ]);
      if (!customerWalletSnap.exists) throw Object.assign(new Error('CUSTOMER_WALLET_NOT_FOUND'), { code: 'CUSTOMER_WALLET_NOT_FOUND' });
      const customerWallet = customerWalletSnap.data() || {};
      const customerTransactions = Array.isArray(customerWallet.transactions) ? customerWallet.transactions : [];
      const projected = projectedSellerOrders(siblingSnap, orderRef.id, { status: 'delivered', paymentStatus: 'captured' });
      const aggregate = checkoutAggregate(projected);
      const siblingOrdersFinal = aggregate.activeSellerCount === 0;
      const hasRefundedSibling = projected.some((row) => row.id !== orderRef.id && row.paymentStatus === 'refunded');
      const settledCustomerTransactions = siblingOrdersFinal ? customerTransactions.map((entry) => {
        if (!entry || String(entry.id || '') !== `${checkoutId}_debit`) return entry;
        return { ...entry, status: 'completed', paymentStatus: hasRefundedSibling ? 'partially_refunded' : 'captured', updatedAt: new Date().toISOString() };
      }) : customerTransactions;
      const now = FV.serverTimestamp();
      const nowIso = new Date().toISOString();
      const historyEntry = { status: 'delivered', actorUid: uid, actorRole: 'seller', at: nowIso, note: 'Seller confirmed handover with the customer delivery code' };
      let settlementPatch;
      let settlementAmount;
      let payoutReference = null;
      if (isFood) {
        const subtotal = naira(subtotalKobo);
        const deliveryFee = naira(deliveryFeeKobo);
        const total = naira(totalKobo);
        const fee = FeeEngine.foodOrder(subtotal);
        const commissionAmount = Number(fee.commissionAmount);
        const merchantFoodEarnings = Math.round((subtotal - commissionAmount + Number.EPSILON) * 100) / 100;
        settlementAmount = Math.round((merchantFoodEarnings + deliveryFee + Number.EPSILON) * 100) / 100;
        if (!Number.isFinite(commissionAmount) || commissionAmount < 0 || !Number.isFinite(settlementAmount) || settlementAmount <= 0) {
          throw Object.assign(new Error('INVALID_SETTLEMENT_AMOUNT'), { code: 'INVALID_SETTLEMENT_AMOUNT' });
        }
        payoutReference = foodMerchantPayout.referenceForOrder(orderRef.id, 'giftpay_wallet');
        const existingPayable = payableSnap?.exists ? payableSnap.data() || {} : {};
        if (['settled', 'successful', 'success'].includes(String(existingPayable.status || '').toLowerCase())) {
          throw Object.assign(new Error('ALREADY_SETTLED'), { code: 'ALREADY_SETTLED' });
        }
        tx.set(payableRef, {
          orderId: orderRef.id, merchantUid: sellerUid, customerUid,
          foodSubtotal: subtotal, deliveryFee, orderTotal: total,
          commissionRate: fee.commissionRate, commissionAmount,
          merchantFoodEarnings, merchantDeliveryEarnings: deliveryFee,
          amount: settlementAmount, currency: 'NGN', status: 'pending', payoutStatus: 'pending',
          settlementPreference: 'giftpay_wallet', payoutProvider: 'giftpay_wallet',
          payoutReference, updatedAt: now, createdAt: existingPayable.createdAt || now,
        }, { merge: true });
        settlementPatch = {
          settlementStatus: 'pending', settlementPreference: 'giftpay_wallet', payoutProvider: 'giftpay_wallet', payoutReference,
          commissionRate: fee.commissionRate, commissionAmount, merchantFoodEarnings,
          merchantDeliveryEarnings: deliveryFee, merchantSettlementAmount: settlementAmount,
          settlementAmount, settlementDestination: 'giftpay_wallet',
        };
      } else {
        if (!sellerWalletSnap?.exists) throw Object.assign(new Error('SELLER_WALLET_NOT_FOUND'), { code: 'SELLER_WALLET_NOT_FOUND' });
        const sellerWallet = sellerWalletSnap.data() || {};
        const balanceKobo = moneyKobo(sellerWallet.balance ?? 0);
        if (balanceKobo === null) throw Object.assign(new Error('SELLER_WALLET_BALANCE_INVALID'), { code: 'SELLER_WALLET_BALANCE_INVALID' });
        settlementAmount = naira(subtotalKobo);
        if (!ledgerSnap?.exists) {
          const walletTransaction = {
            id: ledgerReference, type: 'credit', category: 'marketplace_merchant_settlement',
            title: 'Marketplace merchant settlement', description: `GiftPay marketplace order settlement ${orderRef.id}`,
            amount: settlementAmount, currency: 'NGN', reference: ledgerReference, orderId: orderRef.id,
            checkoutId, status: 'success', provider: 'giftpay_wallet', timestamp: Date.now(),
          };
          tx.update(sellerWalletRef, { balance: naira(balanceKobo + subtotalKobo), transactions: FV.arrayUnion(walletTransaction), updatedAt: now });
          tx.create(ledgerRef, { userId: sellerUid, merchantUid: sellerUid, reference: ledgerReference, orderId: orderRef.id, checkoutId, type: 'marketplace_merchant_settlement_credit', amount: settlementAmount, currency: 'NGN', status: 'completed', destination: 'giftpay_wallet', createdAt: now });
        }
        settlementPatch = { settlementStatus: 'credited_to_wallet', settlementDestination: 'giftpay_wallet', settlementReference: ledgerReference, settlementAmount };
      }
      if (siblingOrdersFinal) tx.update(customerWalletRef, { transactions: settledCustomerTransactions, updatedAt: now });
      tx.update(orderRef, {
        status: 'delivered', deliveryStatus: 'delivered', paymentStatus: 'captured', deliveredAt: now,
        deliveryCodeHash: FV.delete(), deliveryCodeAttempts: FV.delete(), deliveryCodeLockedUntil: FV.delete(), updatedAt: now, ...settlementPatch,
        ...(isFood ? {} : { settlementReleasedAt: now }),
        statusHistory: FV.arrayUnion(historyEntry),
      });
      if (checkoutSnap.exists) {
        const previousCheckout = checkoutSnap.data() || {};
        if (aggregate.status !== previousCheckout.status || aggregate.paymentStatus !== previousCheckout.paymentStatus) {
          tx.update(checkoutRef, { ...aggregate, updatedAt: now, statusHistory: FV.arrayUnion({ status: aggregate.status, paymentStatus: aggregate.paymentStatus, actorUid: uid, at: nowIso, sourceOrderId: orderRef.id }) });
        }
      }
      return {
        duplicate: false, orderId: orderRef.id, checkoutId,
        settlementStatus: isFood ? 'pending' : 'credited_to_wallet', amount: settlementAmount,
        foodPayout: isFood, merchantUid: sellerUid, payoutReference,
        checkoutStatus: aggregate.status,
      };
    });

    if (result.deliveryCodeLocked) {
      return res.status(429).json({ status: false, code: 'DELIVERY_CODE_LOCKED', message: 'Too many incorrect delivery codes. Try again after the temporary lock expires.', retryAfterSeconds: result.retryAfterSeconds || 900 });
    }
    if (result.invalidDeliveryCode) {
      return res.status(400).json({ status: false, code: 'INVALID_DELIVERY_CODE', message: 'The delivery code is incorrect. Check the code and try again.', attemptsRemaining: result.attemptsRemaining });
    }

    let payout = null;
    if (result.foodPayout) {
      try {
        payout = await foodMerchantPayout.submitFoodMerchantPayout({ orderId: result.orderId, merchantUid: result.merchantUid });
        const payableSnap = await db.collection('foodMerchantPayables').doc(result.orderId).get();
        const payable = payableSnap.exists ? payableSnap.data() || {} : {};
        const foodPayoutSettled = ['settled', 'successful', 'success'].includes(String(payable.status || '').toLowerCase());
        result.settlementStatus = foodPayoutSettled ? 'settled' : 'pending';
        await db.collection(ORDERS).doc(result.orderId).set({
          settlementStatus: result.settlementStatus,
          settlementReleasedAt: foodPayoutSettled ? FV.serverTimestamp() : null,
          payoutReference: payable.payoutReference || result.payoutReference,
          payoutStatus: payable.payoutStatus || payable.status || 'pending',
          updatedAt: FV.serverTimestamp(),
        }, { merge: true });
      } catch (payoutError) {
        console.error('[Marketplace food settlement] Payout reconciliation required:', payoutError.message || payoutError);
        payout = { status: 'pending', message: 'Delivery confirmed; merchant payout is being reconciled.' };
      }
    }
    if (!result.duplicate) {
      db.collection(ORDERS).doc(result.orderId).get().then((orderSnap) => {
        const deliveredOrder = orderSnap.exists ? orderSnap.data() || {} : {};
        const customerUid = clean(deliveredOrder.customerUid || deliveredOrder.userId, 180);
        return sendMarketplaceOrderStatusNotification({ userId: customerUid, order: deliveredOrder, status: 'delivered', checkoutStatus: result.checkoutStatus });
      }).catch((notificationError) => console.error('[Marketplace delivery] Customer notification failed:', notificationError.message || notificationError));
    }
    return res.json({
      status: true,
      message: result.foodPayout
        ? (payout?.status === 'SUCCESS' ? 'Delivery verified and food merchant earnings credited to the GiftPay wallet' : 'Delivery verified; food merchant payout is pending reconciliation')
        : 'Delivery verified and seller earnings credited to the GiftPay wallet',
      ...result,
      ...(payout ? { payout } : {}),
    });
  } catch (e) {
    if (e.code === 'ORDER_NOT_FOUND') return fail(res, 404, 'Order not found');
    if (e.code === 'DELIVERY_NOT_AWAITING_CONFIRMATION') return fail(res, 409, 'This order is not awaiting delivery confirmation');
    if (e.code === 'INVALID_DELIVERY_CODE') return fail(res, 400, 'The delivery code is incorrect. Check the code and try again.', 'INVALID_DELIVERY_CODE');
    if (e.code === 'SELLER_WALLET_NOT_FOUND') return fail(res, 409, 'Seller GiftPay wallet was not found; settlement was not released');
    if (e.code === 'CUSTOMER_WALLET_NOT_FOUND') return fail(res, 409, 'Customer GiftPay wallet was not found; payment could not be captured');
    if (e.code === 'INVALID_SETTLEMENT_AMOUNT' || e.code === 'SELLER_WALLET_BALANCE_INVALID') return fail(res, 409, 'Order or settlement amounts are invalid; no payout was initiated');
    if (e.code === 'ALREADY_SETTLED') return fail(res, 409, 'This order settlement has already been completed');
    console.error('Seller delivery confirmation:', e.message || e);
    return fail(res, 500, 'Unable to verify delivery and settle this order');
  }
}

async function getSellerSettlement(req, res) {
  const uid = uidOf(req);
  if (!uid) return fail(res, 401, 'Authentication required');
  try {
    const storefrontId = clean(req.query?.storefrontId, 180);
    let approved = false;
    if (storefrontId && !storefrontId.startsWith('legacy_')) {
      const storeSnap = await db.collection(STOREFRONTS).doc(storefrontId).get();
      approved = storeSnap.exists && storeSnap.data()?.merchantUid === uid && storeSnap.data()?.status === 'approved' && storeSnap.data()?.isActive !== false;
    } else {
      const sellerSnap = await db.collection(SELLERS).doc(uid).get();
      approved = sellerSnap.exists && sellerSnap.data()?.status === 'approved' && sellerSnap.data()?.isActive !== false;
    }
    if (!approved) return fail(res, 403, 'Approved storefront access required');
    const walletSnap = await db.collection('wallets').doc(uid).get();
    const wallet = walletSnap.exists ? walletSnap.data() || {} : {};
    const transactions = Array.isArray(wallet.transactions) ? wallet.transactions : [];
    const entries = transactions.filter((t) => t && t.category === 'marketplace_merchant_settlement').slice(-50).reverse();
    return res.json({
      status: true,
      settlement: { availableBalance: Number(wallet.balance || 0), currency: 'NGN', destination: 'giftpay_wallet', entries },
      withdrawalMethod: 'Use GiftPay single transfer or bulk transfer from your GiftPay wallet to your preferred bank account.',
    });
  } catch (e) {
    console.error('Seller wallet settlement read:', e.message || e);
    return fail(res, 500, 'Unable to load seller GiftPay wallet');
  }
}

async function requestSellerPayout(_req, res) {
  return fail(res, 410, 'Separate marketplace payout requests are no longer supported. Marketplace earnings are credited to your GiftPay wallet. Use GiftPay single transfer or bulk transfer to withdraw to your preferred bank account.');
}

module.exports = { createCheckout, listCustomerOrders, getCustomerCheckoutReceipt, listSellerOrders, updateSellerOrder, cancelCustomerOrder, getCustomerDeliveryCode, confirmSellerDelivery, getSellerSettlement, requestSellerPayout };
