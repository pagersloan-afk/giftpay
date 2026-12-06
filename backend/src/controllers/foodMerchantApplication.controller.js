const admin = require("firebase-admin");

const db = admin.firestore();
const FieldValue = admin.firestore.FieldValue;

const VALID_CATEGORIES = new Set([
  "food", "fashion", "groceries", "electronics", "health_medical",
  "home_living", "beauty", "services", "automobiles",
]);

function uidOf(req) { return String(req.user?.uid || ""); }
function clean(value, max = 500) { return String(value ?? "").trim().slice(0, max); }
function fail(res, status, message) { return res.status(status).json({ status: false, message }); }
function lengthBetween(value, min, max) { return value.length >= min && value.length <= max; }

// Backwards-compatible endpoint: existing food vendor clients may continue
// submitting restaurantName and foodSafetyPermitNumber.
async function applyForFoodMerchant(req, res) {
  const uid = uidOf(req);
  if (!uid) return fail(res, 401, "Authentication required");

  const legalOwnerName = clean(req.body?.legalOwnerName, 120);
  const businessName = clean(req.body?.businessName || req.body?.restaurantName, 120);
  const businessCategory = clean(req.body?.businessCategory || "food", 60).toLowerCase();
  const sellerType = clean(req.body?.sellerType || "business", 30).toLowerCase();
  const businessType = clean(req.body?.businessType, 40);
  const registrationType = clean(req.body?.registrationType, 40);
  const registrationNumber = clean(req.body?.registrationNumber, 80).toUpperCase();
  const phone = clean(req.body?.phone, 30);
  const businessEmail = clean(req.body?.businessEmail, 254).toLowerCase();
  const address = clean(req.body?.address, 300);
  const regulatoryPermitNumber = clean(req.body?.regulatoryPermitNumber || req.body?.foodSafetyPermitNumber, 120);
  const description = clean(req.body?.description, 1000);

  if (!lengthBetween(legalOwnerName, 2, 120)) return fail(res, 400, "Enter the owner's full legal name");
  if (!lengthBetween(businessName, 2, 120)) return fail(res, 400, "Business or store name must be between 2 and 120 characters");
  if (!VALID_CATEGORIES.has(businessCategory)) return fail(res, 400, "Select a valid business category");
  if (!["business", "individual"].includes(sellerType)) return fail(res, 400, "Select business or individual seller");
  if (!["sole_proprietorship", "partnership", "limited_company", "other"].includes(businessType)) {
    return fail(res, 400, "Select a valid business structure");
  }
  if (sellerType === "business" && !["CAC", "government", "other"].includes(registrationType)) {
    return fail(res, 400, "Select the business registration authority");
  }
  if (sellerType === "business" && !lengthBetween(registrationNumber, 3, 80)) {
    return fail(res, 400, "Enter a valid business registration number");
  }
  if (!lengthBetween(phone, 7, 30)) return fail(res, 400, "A valid business phone number is required");
  if (businessEmail && (businessEmail.length > 254 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(businessEmail))) {
    return fail(res, 400, "Enter a valid business email address");
  }
  if (!lengthBetween(address, 5, 300)) return fail(res, 400, "Enter the full physical business address");
  if (description.length > 1000) return fail(res, 400, "Business description must not exceed 1000 characters");

  try {
    const ref = db.collection("foodMerchants").doc(uid);
    const existing = await ref.get();
    if (existing.exists) {
      const current = existing.data() || {};
      if (current.status === "approved" && current.isActive === true) {
        return res.json({ status: true, applicationStatus: "approved", message: "This seller account is already approved" });
      }
      if (current.status === "pending") {
        return res.status(200).json({ status: true, applicationStatus: "pending", message: "Your seller application is already awaiting review" });
      }
    }

    const now = FieldValue.serverTimestamp();
    const payload = {
      uid, legalOwnerName, businessName, storeName: businessName,
      // Keep legacy field for current food menu/profile/order code.
      restaurantName: businessName,
      sellerType, businessCategory, businessType,
      registrationType: sellerType === "business" ? registrationType : "individual",
      registrationNumber: sellerType === "business" ? registrationNumber : "",
      phone, businessEmail, address,
      regulatoryPermitNumber,
      foodSafetyPermitNumber: businessCategory === "food" ? regulatoryPermitNumber : "",
      description,
      status: "pending", isActive: false, appliedAt: now, updatedAt: now,
      verification: {
        status: "pending",
        registrationChecked: false,
        categoryPermitChecked: false,
        foodSafetyPermitChecked: false,
        reviewedBy: null, reviewedAt: null, reviewNotes: "",
      },
    };
    await ref.set(payload, { merge: true });
    return res.status(201).json({
      status: true,
      applicationStatus: "pending",
      message: "Seller application submitted. GiftPay will review the information and any category-specific requirements before enabling your store.",
    });
  } catch (err) {
    console.error("Marketplace seller application error:", err.message || err);
    return fail(res, 500, "Unable to submit seller application");
  }
}

module.exports = { applyForFoodMerchant };
