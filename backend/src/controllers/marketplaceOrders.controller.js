'use strict';

const admin = require('firebase-admin');
const crypto = require('crypto');
const db = admin.firestore();
const FV = admin.firestore.FieldValue;
const PRODUCTS = 'marketplaceProducts';
const CHECKOUTS = 'marketplaceCheckouts';
const ORDERS = 'marketplaceSellerOrders';
const SELLERS = 'foodMerchants';

const clean = (v, n = 500) => String(v ?? '').trim().slice(0, n);
const moneyKobo = (v) => {
  const n = Number(v);
  if (!Number.isFinite(n) || n < 0 || n > 100000000000) return null;
  return Math.round((n + Number.EPSILON) * 100);
};
const naira = (k) => Math.round(k) / 100;
const uidOf = (req) => String(req.user?.uid || '');
const fail = (res, status, message, code) => res.status(status).json({ status: false, ...(code ? { code } : {}), message });
const hash = (v) => crypto.createHash('sha256').update(String(v)).digest('hex');

async function createCheckout(req, res) {
  const uid = uidOf(req);
  if (!uid) return fail(res, 401, 'Authentication required');
  const rawItems = Array.isArray(req.body?.items) ? req.body.items : [];
  if (!rawItems.length || rawItems.length > 30) return fail(res, 400, 'Add between 1 and 30 different products');
  const quantities = new Map();
  for (const row of rawItems) {
    const productId = clean(row?.productId, 180);
    const quantity = Number(row?.quantity);
    if (!productId || !Number.isInteger(quantity) || quantity < 1 || quantity > 50) return fail(res, 400, 'Each item needs a valid product ID and quantity from 1 to 50');
    quantities.set(productId, (quantities.get(productId) || 0) + quantity);
  }
  if ([...quantities.values()].some((q) => q > 50)) return fail(res, 400, 'Maximum quantity per product is 50');
  const address = clean(req.body?.deliveryAddress, 500);
  const phone = clean(req.body?.phone, 25);
  const notes = clean(req.body?.notes, 500);
  if (address.length < 5) return fail(res, 400, 'A valid delivery address is required');
  if (!/^[+0-9()\-\s]{7,25}$/.test(phone)) return fail(res, 400, 'A valid contact phone number is required');
  const key = clean(req.body?.idempotencyKey, 120);
  if (!/^[A-Za-z0-9_-]{12,120}$/.test(key)) return fail(res, 400, 'A valid checkout request key is required');

  const checkoutId = hash(`${uid}:${key}`);
  const checkoutRef = db.collection(CHECKOUTS).doc(checkoutId);
  const walletRef = db.collection('wallets').doc(uid);
  const productRefs = [...quantities.keys()].map((id) => db.collection(PRODUCTS).doc(id));
  try {
    const result = await db.runTransaction(async (tx) => {
      const previous = await tx.get(checkoutRef);
      if (previous.exists) return { duplicate: true, checkout: { id: checkoutId, ...previous.data() } };
      const [walletSnap, ...productSnaps] = await Promise.all([tx.get(walletRef), ...productRefs.map((ref) => tx.get(ref))]);
      if (!walletSnap.exists) throw Object.assign(new Error('WALLET_NOT_FOUND'), { code: 'WALLET_NOT_FOUND' });
      const wallet = walletSnap.data() || {};
      const balanceKobo = moneyKobo(wallet.balance ?? 0);
      if (balanceKobo === null) throw Object.assign(new Error('WALLET_BALANCE_INVALID'), { code: 'WALLET_BALANCE_INVALID' });

      const sellerGroups = new Map();
      let subtotalKobo = 0;
      const allLines = [];
      for (let i = 0; i < productSnaps.length; i++) {
        const snap = productSnaps[i];
        const quantity = quantities.get(snap.id);
        const p = snap.exists ? snap.data() || {} : null;
        if (!p || p.active !== true || p.status !== 'published' || p.inStock === false) throw Object.assign(new Error('PRODUCT_UNAVAILABLE'), { code: 'PRODUCT_UNAVAILABLE' });
        if (!['NGN'].includes(String(p.currency || 'NGN').toUpperCase())) throw Object.assign(new Error('CURRENCY_UNSUPPORTED'), { code: 'CURRENCY_UNSUPPORTED' });
        const unitKobo = moneyKobo(p.price);
        if (unitKobo === null || unitKobo <= 0) throw Object.assign(new Error('PRODUCT_PRICE_INVALID'), { code: 'PRODUCT_PRICE_INVALID' });
        const stock = p.stockQuantity === null || p.stockQuantity === undefined ? null : Number(p.stockQuantity);
        if (stock !== null && (!Number.isInteger(stock) || stock < quantity)) throw Object.assign(new Error('INSUFFICIENT_STOCK'), { code: 'INSUFFICIENT_STOCK' });
        const sellerUid = clean(p.merchantUid, 180);
        if (!sellerUid || sellerUid === uid) throw Object.assign(new Error('INVALID_SELLER'), { code: 'INVALID_SELLER' });
        const lineTotalKobo = unitKobo * quantity;
        subtotalKobo += lineTotalKobo;
        const line = { productId: snap.id, name: clean(p.name, 140), imageUrl: clean(p.imageUrl || p.images?.[0], 1000), category: clean(p.category, 60), quantity, unitPrice: naira(unitKobo), lineTotal: naira(lineTotalKobo), sellerUid, storeName: clean(p.storeName || 'GiftPay Seller', 120) };
        allLines.push(line);
        if (!sellerGroups.has(sellerUid)) sellerGroups.set(sellerUid, []);
        sellerGroups.get(sellerUid).push(line);
      }
      if (sellerGroups.size > 20) throw Object.assign(new Error('TOO_MANY_SELLERS'), { code: 'TOO_MANY_SELLERS' });
      const sellerUids = [...sellerGroups.keys()];
      const sellerSnaps = await Promise.all(sellerUids.map((sellerUid) => tx.get(db.collection(SELLERS).doc(sellerUid))));
      if (sellerSnaps.some((snap) => !snap.exists || snap.data()?.status !== 'approved' || snap.data()?.isActive === false)) throw Object.assign(new Error('SELLER_UNAVAILABLE'), { code: 'SELLER_UNAVAILABLE' });
      const deliveryFeeKobo = 0; // Delivery is arranged and priced by each seller in this initial release.
      const totalKobo = subtotalKobo + deliveryFeeKobo;
      if (balanceKobo < totalKobo) throw Object.assign(new Error('INSUFFICIENT_FUNDS'), { code: 'INSUFFICIENT_FUNDS' });

      const now = FV.serverTimestamp();
      const sellerOrderRefs = [...sellerGroups.keys()].map((sellerUid) => ({ sellerUid, ref: db.collection(ORDERS).doc(hash(`${checkoutId}:${sellerUid}`)) }));
      const checkout = { id: checkoutId, customerUid: uid, items: allLines, subtotal: naira(subtotalKobo), deliveryFee: 0, total: naira(totalKobo), currency: 'NGN', deliveryAddress: address, phone, notes: notes || null, sellerCount: sellerGroups.size, status: 'placed', paymentStatus: 'paid', createdAt: new Date().toISOString(), updatedAt: now };
      // All reads are complete before writes, as required by Firestore transactions.
      tx.update(walletRef, { balance: naira(balanceKobo - totalKobo), transactions: FV.arrayUnion({ id: `${checkoutId}_debit`, type: 'debit', category: 'marketplace_order', amount: naira(totalKobo), description: `Marketplace checkout ${checkoutId.slice(0, 12)}`, reference: checkoutId, status: 'completed', createdAt: new Date().toISOString() }), updatedAt: now });
      tx.create(checkoutRef, checkout);
      for (const entry of sellerOrderRefs) {
        const lines = sellerGroups.get(entry.sellerUid);
        const sellerSubtotal = lines.reduce((sum, line) => sum + moneyKobo(line.lineTotal), 0);
        tx.create(entry.ref, { id: entry.ref.id, checkoutId, customerUid: uid, sellerUid: entry.sellerUid, storeName: lines[0]?.storeName || 'GiftPay Seller', items: lines, subtotal: naira(sellerSubtotal), currency: 'NGN', deliveryAddress: address, phone, notes: notes || null, status: 'placed', paymentStatus: 'paid', deliveryStatus: 'awaiting_seller', statusHistory: [{ status: 'placed', actorUid: uid, at: new Date().toISOString() }], createdAt: now, updatedAt: now });
      }
      for (let i = 0; i < productSnaps.length; i++) {
        const p = productSnaps[i].data() || {};
        if (p.stockQuantity !== null && p.stockQuantity !== undefined) {
          const remaining = Number(p.stockQuantity) - quantities.get(productSnaps[i].id);
          tx.update(productRefs[i], { stockQuantity: remaining, inStock: remaining > 0, updatedAt: now });
        }
      }
      return { duplicate: false, checkout: { ...checkout, id: checkoutId }, sellerOrders: sellerOrderRefs.map((x) => x.ref.id) };
    });
    return res.status(result.duplicate ? 200 : 201).json({ status: true, duplicate: result.duplicate, message: result.duplicate ? 'This checkout was already processed' : 'Marketplace order placed successfully', ...result });
  } catch (error) {
    const code = error.code || error.message;
    const mapped = { WALLET_NOT_FOUND: [409, 'Wallet not found'], WALLET_BALANCE_INVALID: [409, 'Wallet balance could not be validated'], PRODUCT_UNAVAILABLE: [409, 'One or more products are no longer available'], PRODUCT_PRICE_INVALID: [409, 'A product price could not be validated'], INSUFFICIENT_STOCK: [409, 'One or more products do not have enough stock'], CURRENCY_UNSUPPORTED: [409, 'Marketplace checkout currently supports NGN products only'], INVALID_SELLER: [409, 'A product seller could not be validated'], TOO_MANY_SELLERS: [400, 'A checkout can contain products from at most 20 sellers'], SELLER_UNAVAILABLE: [409, 'A seller is currently unavailable'], INSUFFICIENT_FUNDS: [402, 'Insufficient available wallet balance'] };
    if (mapped[code]) return fail(res, mapped[code][0], mapped[code][1], code);
    console.error('Marketplace checkout error:', error.message || error);
    return fail(res, 500, 'Unable to complete marketplace checkout');
  }
}

async function listCustomerOrders(req, res) {
  const uid = uidOf(req); if (!uid) return fail(res, 401, 'Authentication required');
  try {
    const snap = await db.collection(ORDERS).where('customerUid', '==', uid).limit(200).get();
    const orders = snap.docs.map((d) => ({ id: d.id, ...d.data() })).sort((a,b) => {
      const time = (v) => v?.toMillis ? v.toMillis() : (v?._seconds || 0) * 1000;
      return time(b.createdAt) - time(a.createdAt);
    });
    return res.json({ status: true, orders });
  } catch (e) { console.error('Marketplace customer orders:', e.message || e); return fail(res, 500, 'Unable to load marketplace orders'); }
}

async function listSellerOrders(req, res) {
  const uid = uidOf(req); if (!uid) return fail(res, 401, 'Authentication required');
  try {
    const seller = await db.collection(SELLERS).doc(uid).get();
    if (!seller.exists || seller.data()?.status !== 'approved' || seller.data()?.isActive === false) return fail(res, 403, 'Approved seller access required');
    const snap = await db.collection(ORDERS).where('sellerUid', '==', uid).limit(200).get();
    const rows = snap.docs.map((d) => ({ id: d.id, ...d.data() })).sort((a,b) => {
      const time = (v) => v?.toMillis ? v.toMillis() : (v?._seconds || 0) * 1000;
      return time(b.createdAt) - time(a.createdAt);
    });
    return res.json({ status: true, orders: rows });
  } catch (e) { console.error('Marketplace seller orders:', e.message || e); return fail(res, 500, 'Unable to load seller orders'); }
}

async function updateSellerOrder(req, res) {
  const uid = uidOf(req); if (!uid) return fail(res, 401, 'Authentication required');
  const status = clean(req.body?.status, 30);
  const allowed = new Set(['processing', 'ready_for_pickup', 'shipped', 'delivered_pending_confirmation']);
  if (!allowed.has(status)) return fail(res, 400, 'Choose a supported order status');
  const trackingNumber = clean(req.body?.trackingNumber, 100);
  const courierName = clean(req.body?.courierName, 100);
  const deliveryNote = clean(req.body?.deliveryNote, 500);
  if (status === 'shipped' && !deliveryNote && !trackingNumber && !courierName) {
    return fail(res, 400, 'Add a courier, tracking number or delivery note before dispatch');
  }
  try {
    const ref = db.collection(ORDERS).doc(clean(req.params.orderId, 180));
    const result = await db.runTransaction(async (tx) => {
      const snap = await tx.get(ref);
      if (!snap.exists || snap.data()?.sellerUid !== uid) throw Object.assign(new Error('ORDER_NOT_FOUND'), { code: 'ORDER_NOT_FOUND' });
      const order = snap.data() || {};
      const current = order.status;
      const transitions = { placed: ['processing'], processing: ['ready_for_pickup', 'shipped'], ready_for_pickup: ['shipped'], shipped: ['delivered_pending_confirmation'], delivered_pending_confirmation: [], delivered: [] };
      if (!(transitions[current] || []).includes(status)) throw Object.assign(new Error('INVALID_TRANSITION'), { code: 'INVALID_TRANSITION', current });
      const now = FV.serverTimestamp();
      const patch = {
        status, deliveryStatus: status, updatedAt: now,
        statusHistory: FV.arrayUnion({ status, actorUid: uid, at: new Date().toISOString(), note: deliveryNote || null }),
        ...(trackingNumber ? { trackingNumber } : {}),
        ...(courierName ? { courierName } : {}),
        ...(deliveryNote ? { deliveryNote } : {}),
        ...(status === 'delivered' ? { deliveredAt: now } : {}),
      };
      // Seller cannot release their own earnings: customer confirmation is required.
      if (status === 'delivered_pending_confirmation') patch.deliveryConfirmationRequired = true;
      tx.update(ref, patch);
      return { orderId: ref.id, orderStatus: status, settlementReleased: false };
    });
    return res.json({ status: true, message: 'Seller order updated', ...result });
  } catch (e) {
    if (e.code === 'ORDER_NOT_FOUND') return fail(res, 404, 'Order not found');
    if (e.code === 'INVALID_TRANSITION') return fail(res, 409, `Cannot change order from ${e.current} to ${status}`);
    if (e.code === 'INVALID_SETTLEMENT_AMOUNT' || e.code === 'SETTLEMENT_BALANCE_INVALID') return fail(res, 409, 'Seller settlement could not be updated; contact support');
    console.error('Marketplace seller order update:', e.message || e);
    return fail(res, 500, 'Unable to update this order');
  }
}

async function confirmCustomerDelivery(req, res) {
  const uid = uidOf(req);
  if (!uid) return fail(res, 401, 'Authentication required');
  try {
    const orderRef = db.collection(ORDERS).doc(clean(req.params.orderId, 180));
    const result = await db.runTransaction(async (tx) => {
      const orderSnap = await tx.get(orderRef);
      if (!orderSnap.exists || orderSnap.data()?.customerUid !== uid) {
        throw Object.assign(new Error('ORDER_NOT_FOUND'), { code: 'ORDER_NOT_FOUND' });
      }
      const order = orderSnap.data() || {};
      if (order.settlementStatus === 'credited_to_wallet' && order.settlementReference) {
        return { duplicate: true, orderId: orderRef.id, settlementStatus: 'credited_to_wallet', amount: Number(order.settlementAmount || 0) };
      }
      if (order.status !== 'delivered_pending_confirmation') {
        throw Object.assign(new Error('DELIVERY_NOT_AWAITING_CONFIRMATION'), { code: 'DELIVERY_NOT_AWAITING_CONFIRMATION' });
      }
      const sellerUid = clean(order.sellerUid, 180);
      if (!sellerUid) throw Object.assign(new Error('SELLER_UID_MISSING'), { code: 'SELLER_UID_MISSING' });
      const amountKobo = moneyKobo(order.subtotal);
      if (amountKobo === null || amountKobo <= 0) throw Object.assign(new Error('INVALID_SETTLEMENT_AMOUNT'), { code: 'INVALID_SETTLEMENT_AMOUNT' });

      const reference = `GPMKT_WALLET_${hash(orderRef.id).slice(0, 24).toUpperCase()}`;
      const walletRef = db.collection('wallets').doc(sellerUid);
      const ledgerRef = db.collection('wallet_ledger').doc(`${reference}_credit`);
      const [walletSnap, ledgerSnap] = await Promise.all([tx.get(walletRef), tx.get(ledgerRef)]);
      if (!walletSnap.exists) throw Object.assign(new Error('SELLER_WALLET_NOT_FOUND'), { code: 'SELLER_WALLET_NOT_FOUND' });
      const wallet = walletSnap.data() || {};
      const balanceKobo = moneyKobo(wallet.balance ?? 0);
      if (balanceKobo === null) throw Object.assign(new Error('SELLER_WALLET_BALANCE_INVALID'), { code: 'SELLER_WALLET_BALANCE_INVALID' });
      const amount = naira(amountKobo);
      const now = FV.serverTimestamp();
      if (!ledgerSnap.exists) {
        const walletTransaction = {
          id: reference, type: 'credit', category: 'marketplace_merchant_settlement',
          title: 'Marketplace merchant settlement',
          description: `GiftPay marketplace order settlement ${orderRef.id}`,
          amount, currency: 'NGN', reference, orderId: orderRef.id,
          checkoutId: order.checkoutId || null, status: 'success', provider: 'giftpay_wallet', timestamp: Date.now(),
        };
        tx.update(walletRef, {
          balance: naira(balanceKobo + amountKobo),
          transactions: FV.arrayUnion(walletTransaction), updatedAt: now,
        });
        tx.create(ledgerRef, {
          userId: sellerUid, merchantUid: sellerUid, reference, orderId: orderRef.id,
          checkoutId: order.checkoutId || null, type: 'marketplace_merchant_settlement_credit',
          amount, currency: 'NGN', status: 'completed', destination: 'giftpay_wallet', createdAt: now,
        });
      }
      tx.update(orderRef, {
        status: 'delivered', deliveryStatus: 'delivered', deliveredAt: now,
        settlementReleasedAt: now, settlementStatus: 'credited_to_wallet',
        settlementDestination: 'giftpay_wallet', settlementReference: reference,
        settlementAmount: amount, updatedAt: now,
        statusHistory: FV.arrayUnion({ status: 'delivered', actorUid: uid, at: new Date().toISOString(), note: 'Customer confirmed delivery' }),
      });
      return { duplicate: ledgerSnap.exists, orderId: orderRef.id, settlementStatus: 'credited_to_wallet', amount };
    });
    return res.json({ status: true, message: result.duplicate ? 'Delivery was already confirmed and settlement is in the GiftPay wallet' : 'Delivery confirmed and seller earnings credited to the GiftPay wallet', ...result });
  } catch (e) {
    if (e.code === 'ORDER_NOT_FOUND') return fail(res, 404, 'Order not found');
    if (e.code === 'DELIVERY_NOT_AWAITING_CONFIRMATION') return fail(res, 409, 'This order is not awaiting delivery confirmation');
    if (e.code === 'SELLER_WALLET_NOT_FOUND') return fail(res, 409, 'Seller GiftPay wallet was not found; settlement was not released');
    if (e.code === 'INVALID_SETTLEMENT_AMOUNT' || e.code === 'SELLER_WALLET_BALANCE_INVALID') return fail(res, 409, 'Seller settlement amount or wallet balance is invalid');
    console.error('Customer delivery confirmation:', e.message || e);
    return fail(res, 500, 'Unable to confirm delivery and settle this order');
  }
}

async function getSellerSettlement(req, res) {
  const uid = uidOf(req);
  if (!uid) return fail(res, 401, 'Authentication required');
  try {
    const sellerSnap = await db.collection(SELLERS).doc(uid).get();
    if (!sellerSnap.exists || sellerSnap.data()?.status !== 'approved' || sellerSnap.data()?.isActive === false) return fail(res, 403, 'Approved seller access required');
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

module.exports = { createCheckout, listCustomerOrders, listSellerOrders, updateSellerOrder, confirmCustomerDelivery, getSellerSettlement, requestSellerPayout };
