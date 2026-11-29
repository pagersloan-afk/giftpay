'use strict';

/**
 * GiftPay customer crypto ledger (Phase 1).
 * Amounts are stored as decimal strings in asset units and integer strings in
 * base units to avoid floating point arithmetic. Provider balances are never used
 * as customer balances. This service only changes GiftPay's internal books.
 */
const admin = require('firebase-admin');
const db = admin.firestore();

const PRECISION = Object.freeze({ BTC: 8, ETH: 8, USDT: 6, USDC: 6, SOL: 8, BNB: 8, XRP: 6, ADA: 8, DOGE: 8, LTC: 8, TRX: 6 });
const DEFAULT_PRECISION = 8;
const assetCode = (asset) => String(asset || '').trim().toUpperCase();
const validAsset = (asset) => /^[A-Z0-9]{2,12}$/.test(assetCode(asset));
const precisionFor = (asset) => PRECISION[assetCode(asset)] ?? DEFAULT_PRECISION;


function toBaseUnits(value, precision) {
  const raw = String(value ?? '').trim();
  if (!/^(?:0|[1-9]\d*)(?:\.\d+)?$/.test(raw)) throw new Error('INVALID_AMOUNT');
  const [whole, fraction = ''] = raw.split('.');
  if (fraction.length > precision) throw new Error('AMOUNT_PRECISION_EXCEEDED');
  return (BigInt(whole) * (10n ** BigInt(precision)) + BigInt((fraction + '0'.repeat(precision)).slice(0, precision) || '0')).toString();
}
function fromBaseUnits(units, precision) {
  const value = BigInt(String(units || '0'));
  const scale = 10n ** BigInt(precision);
  const whole = value / scale;
  const fraction = (value % scale).toString().padStart(precision, '0').replace(/0+$/, '');
  return fraction ? `${whole}.${fraction}` : whole.toString();
}
function positiveUnits(amount, precision) {
  const units = BigInt(toBaseUnits(amount, precision));
  if (units <= 0n) throw new Error('INVALID_AMOUNT');
  return units;
}
function assertDuplicateMatches(snap, expectedKind, expectedUnits) {
  const prior = snap.data();
  if (prior.kind !== expectedKind || String(prior.amountBaseUnits) !== String(expectedUnits)) throw new Error('IDEMPOTENCY_CONFLICT');
}
function refs(uid, asset, operationId) {
  const code = assetCode(asset);
  const walletRef = db.collection('crypto_wallets').doc(uid).collection('assets').doc(code);
  const ledgerRef = db.collection('crypto_ledger').doc(`${uid}_${operationId}`);
  return { walletRef, ledgerRef, code };
}
function validateIdentity(uid, asset, operationId) {
  if (!uid) throw new Error('AUTH_REQUIRED');
  if (!validAsset(asset)) throw new Error('INVALID_ASSET');
  if (!/^[A-Za-z0-9_-]{8,100}$/.test(String(operationId || ''))) throw new Error('INVALID_OPERATION_ID');
}
function walletDefaults(code, precision) {
  return { userId: null, asset: code, precision, available: '0', reserved: '0', total: '0', updatedAt: admin.firestore.FieldValue.serverTimestamp() };
}
function readUnits(data, key) { return BigInt(toBaseUnits(data?.[key] || '0', Number(data?.precision ?? DEFAULT_PRECISION))); }
function balancePatch(available, reserved, precision) {
  return { available: fromBaseUnits(available, precision), reserved: fromBaseUnits(reserved, precision), total: fromBaseUnits(available + reserved, precision), updatedAt: admin.firestore.FieldValue.serverTimestamp() };
}
function entry(uid, asset, operationId, kind, amount, precision, before, after, metadata = {}) {
  return {
    userId: uid, asset, operationId, kind,
    amount: fromBaseUnits(amount, precision), amountBaseUnits: amount.toString(), precision,
    availableBefore: fromBaseUnits(before.available, precision), reservedBefore: fromBaseUnits(before.reserved, precision), totalBefore: fromBaseUnits(before.available + before.reserved, precision),
    availableAfter: fromBaseUnits(after.available, precision), reservedAfter: fromBaseUnits(after.reserved, precision), totalAfter: fromBaseUnits(after.available + after.reserved, precision),
    metadata: metadata && typeof metadata === 'object' ? metadata : {},
    createdAt: admin.firestore.FieldValue.serverTimestamp(),
  };
}


/** External/settled credit. Idempotent by operationId. */
async function credit(uid, asset, amount, operationId, metadata = {}) {
  validateIdentity(uid, asset, operationId);
  const precision = precisionFor(asset), units = positiveUnits(amount, precision);
  const { walletRef, ledgerRef, code } = refs(uid, asset, operationId);
  return db.runTransaction(async tx => {
    const [walletSnap, ledgerSnap] = await Promise.all([tx.get(walletRef), tx.get(ledgerRef)]);
    if (ledgerSnap.exists) { assertDuplicateMatches(ledgerSnap, 'credit', units); return { duplicate: true, wallet: walletSnap.data() }; }
    const old = walletSnap.exists ? walletSnap.data() : walletDefaults(code, precision);
    const available = readUnits(old, 'available'), reserved = readUnits(old, 'reserved');
    const nextAvailable = available + units;
    const patch = balancePatch(nextAvailable, reserved, precision);
    tx.set(walletRef, { ...old, userId: uid, asset: code, precision, ...patch }, { merge: true });
    tx.create(ledgerRef, entry(uid, code, operationId, 'credit', units, precision, { available, reserved }, { available: nextAvailable, reserved }, metadata));
    return { duplicate: false, wallet: { ...old, userId: uid, asset: code, precision, ...patch } };
  });
}

/** Reserve available customer crypto for a pending sell/trade. */
async function reserve(uid, asset, amount, operationId, metadata = {}) {
  validateIdentity(uid, asset, operationId);
  const precision = precisionFor(asset), units = positiveUnits(amount, precision);
  const { walletRef, ledgerRef, code } = refs(uid, asset, operationId);
  return db.runTransaction(async tx => {
    const [walletSnap, ledgerSnap] = await Promise.all([tx.get(walletRef), tx.get(ledgerRef)]);
    if (ledgerSnap.exists) { assertDuplicateMatches(ledgerSnap, 'reserve', units); return { duplicate: true, wallet: walletSnap.data() }; }
    if (!walletSnap.exists) throw new Error('CRYPTO_WALLET_NOT_FOUND');
    const old = walletSnap.data(), available = readUnits(old, 'available'), reserved = readUnits(old, 'reserved');
    if (available < units) throw new Error('INSUFFICIENT_CRYPTO_BALANCE');
    const nextAvailable = available - units, nextReserved = reserved + units;
    const patch = balancePatch(nextAvailable, nextReserved, precision);
    tx.update(walletRef, patch);
    tx.create(ledgerRef, entry(uid, code, operationId, 'reserve', units, precision, { available, reserved }, { available: nextAvailable, reserved: nextReserved }, metadata));
    return { duplicate: false, wallet: { ...old, ...patch } };
  });
}

/** Release a previously reserved amount after a provider failure/decline. */
async function release(uid, asset, amount, operationId, metadata = {}) {
  validateIdentity(uid, asset, operationId);
  const precision = precisionFor(asset), units = positiveUnits(amount, precision);
  const { walletRef, ledgerRef, code } = refs(uid, asset, operationId);
  return db.runTransaction(async tx => {
    const [walletSnap, ledgerSnap] = await Promise.all([tx.get(walletRef), tx.get(ledgerRef)]);
    if (ledgerSnap.exists) { assertDuplicateMatches(ledgerSnap, 'release', units); return { duplicate: true, wallet: walletSnap.data() }; }
    if (!walletSnap.exists) throw new Error('CRYPTO_WALLET_NOT_FOUND');
    const old = walletSnap.data(), available = readUnits(old, 'available'), reserved = readUnits(old, 'reserved');
    if (reserved < units) throw new Error('RESERVE_AMOUNT_MISMATCH');
    const nextAvailable = available + units, nextReserved = reserved - units;
    const patch = balancePatch(nextAvailable, nextReserved, precision);
    tx.update(walletRef, patch);
    tx.create(ledgerRef, entry(uid, code, operationId, 'release', units, precision, { available, reserved }, { available: nextAvailable, reserved: nextReserved }, metadata));
    return { duplicate: false, wallet: { ...old, ...patch } };
  });
}

/** Consume a reserved crypto amount after confirmed provider settlement. */
async function consumeReserved(uid, asset, amount, operationId, metadata = {}) {
  validateIdentity(uid, asset, operationId);
  const precision = precisionFor(asset), units = positiveUnits(amount, precision);
  const { walletRef, ledgerRef, code } = refs(uid, asset, operationId);
  return db.runTransaction(async tx => {
    const [walletSnap, ledgerSnap] = await Promise.all([tx.get(walletRef), tx.get(ledgerRef)]);
    if (ledgerSnap.exists) { assertDuplicateMatches(ledgerSnap, 'consume_reserved', units); return { duplicate: true, wallet: walletSnap.data() }; }
    if (!walletSnap.exists) throw new Error('CRYPTO_WALLET_NOT_FOUND');
    const old = walletSnap.data(), available = readUnits(old, 'available'), reserved = readUnits(old, 'reserved');
    if (reserved < units) throw new Error('RESERVE_AMOUNT_MISMATCH');
    const nextReserved = reserved - units;
    const patch = balancePatch(available, nextReserved, precision);
    tx.update(walletRef, patch);
    tx.create(ledgerRef, entry(uid, code, operationId, 'consume_reserved', units, precision, { available, reserved }, { available, reserved: nextReserved }, metadata));
    return { duplicate: false, wallet: { ...old, ...patch } };
  });
}

/** Direct debit from available funds (withdrawal-like operation). */
async function debitAvailable(uid, asset, amount, operationId, metadata = {}) {
  validateIdentity(uid, asset, operationId);
  const precision = precisionFor(asset), units = positiveUnits(amount, precision);
  const { walletRef, ledgerRef, code } = refs(uid, asset, operationId);
  return db.runTransaction(async tx => {
    const [walletSnap, ledgerSnap] = await Promise.all([tx.get(walletRef), tx.get(ledgerRef)]);
    if (ledgerSnap.exists) { assertDuplicateMatches(ledgerSnap, 'debit', units); return { duplicate: true, wallet: walletSnap.data() }; }
    if (!walletSnap.exists) throw new Error('CRYPTO_WALLET_NOT_FOUND');
    const old = walletSnap.data(), available = readUnits(old, 'available'), reserved = readUnits(old, 'reserved');
    if (available < units) throw new Error('INSUFFICIENT_CRYPTO_BALANCE');
    const nextAvailable = available - units;
    const patch = balancePatch(nextAvailable, reserved, precision);
    tx.update(walletRef, patch);
    tx.create(ledgerRef, entry(uid, code, operationId, 'debit', units, precision, { available, reserved }, { available: nextAvailable, reserved }, metadata));
    return { duplicate: false, wallet: { ...old, ...patch } };
  });
}

/** Reversal credit for an already-consumed debit. Uses a distinct idempotency key. */
async function reverseDebit(uid, asset, amount, originalOperationId, reversalOperationId, metadata = {}) {
  if (!originalOperationId) throw new Error('ORIGINAL_OPERATION_REQUIRED');
  return credit(uid, asset, amount, reversalOperationId, { ...metadata, reversalOf: originalOperationId, ledgerKind: 'reversal' });
}

async function getWallet(uid, asset) {
  if (!uid) throw new Error('AUTH_REQUIRED');
  const code = assetCode(asset);
  if (!validAsset(code)) throw new Error('INVALID_ASSET');
  const precision = precisionFor(code);
  const snap = await db.collection('crypto_wallets').doc(uid).collection('assets').doc(code).get();
  if (!snap.exists) return { userId: uid, asset: code, precision, available: '0', reserved: '0', total: '0' };
  return snap.data();
}
async function getWallets(uid) {
  if (!uid) throw new Error('AUTH_REQUIRED');
  const snap = await db.collection('crypto_wallets').doc(uid).collection('assets').get();
  return snap.docs.map(d => d.data()).sort((a,b) => String(a.asset).localeCompare(String(b.asset)));
}
async function getHistory(uid, limit = 30) {
  if (!uid) throw new Error('AUTH_REQUIRED');
  const safeLimit = Math.max(1, Math.min(Number(limit) || 30, 100));
  const snap = await db.collection('crypto_ledger').where('userId', '==', uid).orderBy('createdAt', 'desc').limit(safeLimit).get();
  return snap.docs.map(d => ({ id: d.id, ...d.data() }));
}

module.exports = { PRECISION, precisionFor, toBaseUnits, fromBaseUnits, credit, reserve, release, consumeReserved, debitAvailable, reverseDebit, getWallet, getWallets, getHistory };
