// Food merchant payout service.
// Merchants choose internal GiftPay wallet credit or Flutterwave bank payout.
// Wallet credits are atomic and idempotent; bank transfers are reconciled by webhook.
const crypto = require("crypto");
const admin = require("firebase-admin");
const { getJwtToken, getReservedAccountDetails } = require("./monnify.service");
const { monnifyJwtClient } = require("../clients/monnify.client");
const { request: flutterwaveRequest } = require("./flutterwave.transfer.client");

const db = admin.firestore();
const PAYABLES = "foodMerchantPayables";
const ORDERS = "foodOrders";
const TRANSFERS = "monnify_transfers";
const SOURCE_ACCOUNT = String(process.env.MONNIFY_WALLET_ACCOUNT_NUMBER || "").trim();

function referenceForOrder(orderId, provider = "monnify") {
  const digest = crypto.createHash("sha256").update(String(orderId)).digest("hex").slice(0, 20).toUpperCase();
  const code = provider === "flutterwave" ? "FLW" : provider === "giftpay_wallet" ? "WALLET" : "MON";
  return `GPFOOD_${code}_${digest}`;
}
function cleanStatus(value) {
  return String(value || "")
    .trim()
    .toUpperCase()
    .replace(/^TRANSFER[._\s-]+/, "")
    .replace(/[.\s-]+/g, "_");
}
function accountNumberFrom(account) { return String(account?.accountNumber || account?.accountNo || "").trim(); }
function bankCodeFrom(account) { return String(account?.bankCode || account?.destinationBankCode || account?.bank?.code || account?.bank?.bankCode || "").trim(); }
function accountNameFrom(account) { return String(account?.accountName || account?.accountHolderName || account?.name || "").trim(); }

async function getDestination(merchantUid) {
  const userRef = db.collection("users").doc(merchantUid);
  const userSnap = await userRef.get();
  if (!userSnap.exists) throw new Error("Merchant user record was not found");
  const virtualAccount = userSnap.data()?.virtualAccount || {};
  const accountReference = String(virtualAccount.reference || `USER_${merchantUid}`).trim();
  if (accountReference !== `USER_${merchantUid}`) {
    throw new Error("Merchant Reserved Account reference does not match merchant UID");
  }

  // Use the current provider record rather than trusting stale client data.
  const details = await getReservedAccountDetails(accountReference);
  const accounts = Array.isArray(details?.accounts) ? details.accounts : [];
  const savedNumber = String(virtualAccount.accountNumber || "").trim();
  const destination = accounts.find((a) => accountNumberFrom(a) === savedNumber) || accounts[0];
  if (!destination) throw new Error("Monnify returned no destination account for the merchant Reserved Account");

  const accountNumber = accountNumberFrom(destination) || savedNumber;
  const bankCode = bankCodeFrom(destination);
  const accountName = accountNameFrom(destination) || String(virtualAccount.accountName || "").trim();
  if (!/^\d{10}$/.test(accountNumber)) throw new Error("Merchant Reserved Account did not return a valid 10-digit account number");
  if (!bankCode) throw new Error("Monnify Reserved Account response did not include a bank code; payout was not submitted");
  if (!accountName) throw new Error("Merchant Reserved Account did not return an account name");
  return { accountReference, accountNumber, bankCode, accountName, bankName: destination.bankName || virtualAccount.bankName || null };
}

async function creditMerchantWalletOnce({ orderId, merchantUid, reference }) {
  const payableRef = db.collection(PAYABLES).doc(orderId);
  const orderRef = db.collection(ORDERS).doc(orderId);
  const transferRef = db.collection(TRANSFERS).doc(reference);
  const walletRef = db.collection("wallets").doc(merchantUid);
  const ledgerRef = db.collection("wallet_ledger").doc(`${reference}_credit`);

  return db.runTransaction(async (tx) => {
    const [payableSnap, orderSnap, transferSnap, walletSnap, ledgerSnap] = await Promise.all([
      tx.get(payableRef), tx.get(orderRef), tx.get(transferRef), tx.get(walletRef), tx.get(ledgerRef),
    ]);
    if (!payableSnap.exists) throw new Error("Food payable record is missing");
    const payable = payableSnap.data() || {};
    if (String(payable.merchantUid || "") !== merchantUid) throw new Error("Merchant UID does not match food payable");
    if (["settled", "successful", "success"].includes(String(payable.status || "").toLowerCase())) {
      return { status: "SUCCESS", reference, duplicate: true };
    }
    const previousReference = String(payable.payoutReference || "").trim();
    if (previousReference && previousReference !== reference) {
      const previousSnap = await tx.get(db.collection(TRANSFERS).doc(previousReference));
      if (previousSnap.exists) {
        const previous = previousSnap.data() || {};
        const previousStatus = String(previous.status || "").toLowerCase();
        if (["submitting", "pending", "processing", "success", "successful"].includes(previousStatus)) {
          return { status: previousStatus, reference: previousReference, duplicate: true };
        }
      }
    }
    if (transferSnap.exists || ledgerSnap.exists) {
      const existing = transferSnap.exists ? transferSnap.data() || {} : {};
      return { status: existing.status || "SUCCESS", reference, duplicate: true };
    }
    if (!walletSnap.exists) throw new Error("Merchant GiftPay wallet was not found; internal settlement was not credited");

    const amount = Number(payable.amount);
    const balance = Number(walletSnap.data()?.balance || 0);
    if (!Number.isFinite(amount) || amount <= 0) throw new Error("Food payout amount is invalid");
    if (!Number.isFinite(balance) || balance < 0) throw new Error("Merchant GiftPay wallet balance is invalid");

    const now = admin.firestore.FieldValue.serverTimestamp();
    const walletTransaction = {
      id: reference,
      type: "credit",
      category: "food_merchant_settlement",
      title: "Food merchant settlement",
      description: `GiftPay food order settlement ${orderId}`,
      amount,
      currency: "NGN",
      reference,
      orderId,
      status: "success",
      provider: "giftpay_wallet",
      timestamp: Date.now(),
    };

    tx.update(walletRef, {
      balance: Math.round((balance + amount + Number.EPSILON) * 100) / 100,
      transactions: admin.firestore.FieldValue.arrayUnion(walletTransaction),
      updatedAt: now,
    });
    tx.create(ledgerRef, {
      userId: merchantUid,
      merchantUid,
      reference,
      orderId,
      type: "food_merchant_settlement_credit",
      amount,
      currency: "NGN",
      status: "completed",
      createdAt: now,
    });
    tx.create(transferRef, {
      type: "food_merchant_payout",
      userId: merchantUid,
      merchantUid,
      orderId,
      reference,
      amount,
      currency: "NGN",
      provider: "giftpay_wallet",
      status: "success",
      settlementPreference: "giftpay_wallet",
      destination: "GiftPay wallet",
      createdAt: now,
      updatedAt: now,
      completedAt: now,
    });
    tx.set(payableRef, {
      status: "settled",
      payoutStatus: "successful",
      payoutReference: reference,
      payoutProvider: "giftpay_wallet",
      settlementPreference: "giftpay_wallet",
      settledAt: now,
      updatedAt: now,
    }, { merge: true });
    if (orderSnap.exists) tx.set(orderRef, {
      settlementStatus: "settled",
      payoutReference: reference,
      payoutProvider: "giftpay_wallet",
      settledAt: now,
      updatedAt: now,
    }, { merge: true });

    return { status: "SUCCESS", reference, duplicate: false, amount };
  });
}

async function submitFoodMerchantPayout({ orderId, merchantUid }) {
  // Food and marketplace order earnings are always credited to the merchant's
  // GiftPay wallet. Bank withdrawals remain in the existing transfer flows.
  const payableRef = db.collection(PAYABLES).doc(orderId);
  const payableSnap = await payableRef.get();
  if (!payableSnap.exists) throw new Error('Food payable record is missing');
  const payable = payableSnap.data() || {};
  if (String(payable.merchantUid || '') !== String(merchantUid || '')) throw new Error('Merchant UID does not match food payable');
  const reference = referenceForOrder(orderId, 'giftpay_wallet');
  return creditMerchantWalletOnce({ orderId, merchantUid, reference });
}

async function reconcileFoodMerchantPayoutStatus({ reference, status, providerData = {}, provider = "monnify" }) {
  const normalized = cleanStatus(status || providerData.status || providerData.transactionStatus);
  const finalSuccess = ["SUCCESS", "SUCCESSFUL", "COMPLETED"].includes(normalized);
  const finalFailure = ["FAILED", "REVERSED", "EXPIRED"].includes(normalized);
  const finalPending = ["NEW", "QUEUED", "PENDING", "AWAITING_PROCESSING", "IN_PROGRESS", "PENDING_AUTHORIZATION", "OTP_EMAIL_DISPATCH_FAILED"].includes(normalized);
  if (!reference || (!finalSuccess && !finalFailure && !finalPending)) return { handled: false, reason: "UNKNOWN_STATUS" };

  const transferRef = db.collection(TRANSFERS).doc(String(reference));
  const transferSnap = await transferRef.get();
  if (!transferSnap.exists || transferSnap.data()?.type !== "food_merchant_payout") return { handled: false, reason: "NOT_FOOD_PAYOUT" };
  const transfer = transferSnap.data() || {};
  const orderId = String(transfer.orderId || "");
  if (!orderId || !transfer.merchantUid) return { handled: false, reason: "PAYOUT_RECORD_INCOMPLETE" };
  const payableRef = db.collection(PAYABLES).doc(orderId);
  const orderRef = db.collection(ORDERS).doc(orderId);
  const now = admin.firestore.FieldValue.serverTimestamp();

  await db.runTransaction(async (tx) => {
    const [currentTransfer, payableSnap, orderSnap] = await Promise.all([
      tx.get(transferRef), tx.get(payableRef), tx.get(orderRef),
    ]);
    if (!currentTransfer.exists) return;
    const current = currentTransfer.data() || {};
    // Provider-specific reconciliation must only touch records belonging to
    // that provider; this protects Monnify payouts from Flutterwave callbacks.
    if (current.provider && String(current.provider).toLowerCase() !== String(provider).toLowerCase()) return;

    const oldStatus = cleanStatus(current[provider === "flutterwave" ? "flutterwaveStatus" : "monnifyStatus"] || current.status);
    const oldSuccess = ["SUCCESS", "SUCCESSFUL", "COMPLETED"].includes(oldStatus);
    const oldFailure = ["FAILED", "REVERSED", "EXPIRED"].includes(oldStatus);

    // Final payout states are immutable. Contradictory later callbacks need
    // provider-side/manual reconciliation rather than automatic state flips.
    if (oldSuccess && !finalSuccess) return;
    if (oldFailure && !finalFailure) return;

    const payableStatus = finalSuccess ? "settled" : finalFailure ? "failed" : "pending";
    const payoutStatus = finalSuccess ? "successful" : finalFailure ? "failed" : "processing";
    tx.set(transferRef, {
      status: finalSuccess ? "success" : finalFailure ? "failed" : "pending",
      [provider === "flutterwave" ? "flutterwaveStatus" : "monnifyStatus"]: normalized,
      providerFinalData: providerData,
      ...(finalFailure ? { failureReason: providerData?.message || providerData?.responseMessage || `${provider} transfer ${normalized.toLowerCase()}` } : {}),
      updatedAt: now,
    }, { merge: true });
    if (payableSnap.exists) tx.set(payableRef, {
      status: payableStatus,
      payoutStatus,
      [provider === "flutterwave" ? "flutterwaveStatus" : "monnifyStatus"]: normalized,
      ...(finalSuccess ? { settledAt: now, payoutError: admin.firestore.FieldValue.delete() } : {}),
      ...(finalFailure ? { failedAt: now, payoutError: providerData?.message || providerData?.responseMessage || `${provider} transfer ${normalized.toLowerCase()}` } : {}),
      updatedAt: now,
    }, { merge: true });
    if (orderSnap.exists) tx.set(orderRef, {
      settlementStatus: finalSuccess ? "settled" : finalFailure ? "failed" : "pending",
      [provider === "flutterwave" ? "flutterwaveStatus" : "monnifyStatus"]: normalized,
      ...(finalSuccess ? { settledAt: now, payoutError: admin.firestore.FieldValue.delete() } : {}),
      ...(finalFailure ? { payoutError: providerData?.message || providerData?.responseMessage || `${provider} transfer ${normalized.toLowerCase()}` } : {}),
      updatedAt: now,
    }, { merge: true });
  });
  return { handled: true, reference, orderId, status: normalized };
}

module.exports = { referenceForOrder, submitFoodMerchantPayout, reconcileFoodMerchantPayoutStatus };
