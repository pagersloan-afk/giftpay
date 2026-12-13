// Reconcile ClubKonnect airtime and electricity using the SAME status
// classifier and idempotent wallet finalizer as the interactive endpoints.
const admin = require("firebase-admin");
const cron = require("node-cron");
const bills = require("../controllers/clubkonnectBills.controller");

async function requeryPendingTransactions() {
  const db = admin.firestore();
  const snap = await db.collectionGroup("transactions")
    .where("status", "==", "pending")
    .get();

  if (snap.empty) {
    console.log("[CK RECONCILIATION] No pending ClubKonnect transactions.");
    return;
  }

  for (const doc of snap.docs) {
    try {
      const txn = doc.data() || {};
      if (String(txn.provider || "").toLowerCase() !== "clubkonnect") continue;
      // users/{uid}/transactions/{reference}
      const userId = doc.ref.parent.parent?.id;
      const reference = txn.reference || txn.id || doc.id;
      const category = String(txn.type || "").toLowerCase();
      if (!userId || !reference || !["electricity", "airtime", "data"].includes(category)) continue;

      const description = category === "electricity"
        ? `Electricity Purchase (${txn.meterNumber || ""})`
        : `${category[0].toUpperCase()}${category.slice(1)} Purchase (${txn.phone || ""})`;

      const result = await bills.processQuery({
        userId,
        reference,
        orderId: txn.providerReference || txn.orderId || null,
        category,
        description,
      });

      // After the provider's documented retry window, stop describing the
      // transaction as actively processing. Keep it pending for support review;
      // never refund an unresolved provider state.
      const createdAt = Number(txn.timestamp || txn.createdAt || 0);
      const ageMs = createdAt ? Date.now() - createdAt : 0;
      if (result.status === "PENDING" && ageMs >= 60 * 60 * 1000) {
        await doc.ref.set({
          resolutionStatus: "provider_review",
          customerMessage: "Your transaction is awaiting ClubKonnect confirmation. GiftPay is tracking it and will update your wallet when the provider confirms the outcome.",
          lastReconciledAt: Date.now(),
          lastProviderResponse: result.raw || null,
        }, { merge: true });
      } else if (result.status === "PENDING") {
        await doc.ref.set({
          lastReconciledAt: Date.now(),
          lastProviderResponse: result.raw || null,
        }, { merge: true });
      }
    } catch (err) {
      console.error("[CK RECONCILIATION]", doc.id, err.message || err);
    }
  }
}

// ClubKonnect documents retrying network-unresponsive orders every 5 minutes.
cron.schedule("*/5 * * * *", requeryPendingTransactions);

module.exports = { requeryPendingTransactions };
