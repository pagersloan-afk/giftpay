const admin = require("firebase-admin");
const db = admin.firestore();

function millis(value) {
  if (typeof value === "number") return value;
  if (value && typeof value.toMillis === "function") return value.toMillis();
  if (value && typeof value.toDate === "function") return value.toDate().getTime();
  return Date.parse(value || "") || 0;
}

exports.getRecentBeneficiaries = async (req, res) => {
  const userId = String(req.user?.uid || "").trim();
  if (!userId) {
    return res.status(401).json({ status: false, code: "AUTH_REQUIRED", message: "Please sign in again." });
  }

  try {
    const snap = await db.collection("users").doc(userId).collection("transactions").limit(150).get();
    const unique = new Map();

    for (const doc of snap.docs) {
      const tx = doc.data() || {};
      const type = String(tx.type || tx.category || "").toLowerCase();
      const status = String(tx.status || tx.transferStatus || "").toLowerCase();
      const accountNumber = String(tx.accountNumber || tx.destinationAccountNumber || "").trim();
      const bankCode = String(tx.bankCode || tx.destinationBankCode || "").trim();
      const accountName = String(tx.accountName || tx.destinationAccountName || "").trim();

      if (!/^\d{10}$/.test(accountNumber) || !bankCode || !accountName) continue;
      if (!type.includes("transfer") || !["success", "completed"].includes(status)) continue;

      const key = `${bankCode}:${accountNumber}`;
      const timestamp = millis(tx.timestamp || tx.createdAt || tx.date);
      const current = unique.get(key);
      if (!current || timestamp > current.lastUsedAt) {
        unique.set(key, {
          accountNumber,
          bankCode,
          bankName: String(tx.bankName || tx.destinationBankName || "").trim(),
          accountName,
          lastUsedAt: timestamp,
        });
      }
    }

    const beneficiaries = [...unique.values()]
      .sort((a, b) => b.lastUsedAt - a.lastUsedAt)
      .slice(0, 20);

    return res.json({ status: true, beneficiaries });
  } catch (error) {
    console.error("[RECENT BENEFICIARIES]", error.message || error);
    return res.status(500).json({ status: false, message: "Unable to load recent beneficiaries." });
  }
};
