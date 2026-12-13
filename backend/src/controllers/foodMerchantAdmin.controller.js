const admin = require("firebase-admin");
const { sendEmail } = require("../services/email.service");
const { sendPush } = require("../../utils/notify");

const db = admin.firestore();
const FV = admin.firestore.FieldValue;
const CATEGORY_NAMES = {
  food: "Food & Restaurants", fashion: "Fashion & Lifestyle", groceries: "Groceries & Supermarket",
  electronics: "Electronics & Gadgets", health_medical: "Health & Medical", home_living: "Home & Living",
  beauty: "Beauty & Personal Care", services: "Services & Professionals", automobiles: "Automobiles & Vehicles",
};
const clean = (v, n = 500) => String(v ?? "").trim().slice(0, n);
const fail = (res, status, message) => res.status(status).json({ status: false, message });

function escapeHtml(value) {
  return String(value ?? "").replace(/&/g, "&amp;").replace(/</g, "&lt;")
    .replace(/>/g, "&gt;").replace(/"/g, "&quot;").replace(/'/g, "&#039;");
}
function emailHtml(storeName, categoryName, decision) {
  const safeName = escapeHtml(storeName || "your store");
  const safeCategory = escapeHtml(categoryName || "Marketplace");
  const approved = decision === "approved";
  return `<!DOCTYPE html><html><head><meta charset="UTF-8"><title>GiftPay Seller Application</title></head>
  <body style="margin:0;padding:24px;background:#f4f7fb;font-family:Arial,sans-serif;color:#1f2937">
  <div style="max-width:620px;margin:20px auto;background:#fff;border-radius:14px;overflow:hidden">
  <div style="background:#273D68;padding:26px 30px;color:#fff;font-size:24px;font-weight:700">GiftPay</div>
  <div style="padding:30px"><h2 style="color:#273D68">${approved ? "Your GiftPay storefront is approved!" : "Your GiftPay application has been updated"}</h2>
  <p style="font-size:16px;line-height:1.7;color:#4b5563">${approved ? `Congratulations! <strong>${safeName}</strong> has been approved in ${safeCategory}. You can now set up this storefront and publish products.` : `Your application for <strong>${safeName}</strong> in ${safeCategory} was not approved. Please review the reason in your GiftPay account.`}</p></div>
  <div style="padding:18px 30px;background:#f8fafc;border-top:1px solid #e5e7eb;font-size:12px;color:#9ca3af">© ${new Date().getFullYear()} GiftPay. All rights reserved.</div>
  </div></body></html>`;
}

async function requireAdmin(uid) {
  if (!uid) return false;
  const snap = await db.collection("users").doc(uid).get();
  const data = snap.exists ? snap.data() || {} : {};
  return data.isAdmin === true || data.role === "admin";
}

exports.listMerchantApplications = async (req, res) => {
  try {
    if (!(await requireAdmin(req.user?.uid))) return fail(res, 403, "Administrator access required.");
    const status = clean(req.query.status || "pending", 20).toLowerCase();
    const limit = Math.min(Math.max(Number(req.query.limit) || 100, 1), 250);
    let query = db.collection("merchantCategoryApplications").limit(limit);
    if (["pending", "approved", "rejected"].includes(status)) {
      query = db.collection("merchantCategoryApplications").where("status", "==", status).limit(limit);
    }

    // Keep pre-multi-storefront food merchant records visible in the same
    // admin screen until every legacy account has a category application.
    const [categorySnap, allFoodCategorySnap, legacySnap] = await Promise.all([
      query.get(),
      db.collection("merchantCategoryApplications").where("category", "==", "food").limit(limit).get(),
      db.collection("foodMerchants").limit(limit).get(),
    ]);
    const applications = categorySnap.docs.map((d) => ({ id: d.id, ...d.data() }));
    const categoryFoodUids = new Set(
      allFoodCategorySnap.docs.map((d) => String(d.data()?.merchantUid || "")),
    );

    for (const doc of legacySnap.docs) {
      const legacy = doc.data() || {};
      const legacyStatus = clean(legacy.status || "pending", 20).toLowerCase();
      if (categoryFoodUids.has(doc.id)) continue;
      if (["pending", "approved", "rejected"].includes(status) && legacyStatus !== status) continue;
      if (!["pending", "approved", "rejected"].includes(legacyStatus)) continue;
      applications.push({
        id: doc.id,
        merchantUid: doc.id,
        storefrontId: legacy.storefrontId || "",
        category: clean(legacy.businessCategory || "food", 60),
        categoryName: CATEGORY_NAMES[clean(legacy.businessCategory || "food", 60)] || "Food & Restaurants",
        storeName: clean(legacy.storeName || legacy.businessName || legacy.restaurantName || "Existing Food Store", 120),
        legalOwnerName: legacy.legalOwnerName || "",
        sellerType: legacy.sellerType || "business",
        businessType: legacy.businessType || "",
        registrationType: legacy.registrationType || "",
        registrationNumber: legacy.registrationNumber || "",
        phone: legacy.phone || "",
        businessEmail: legacy.businessEmail || "",
        address: legacy.address || "",
        regulatoryPermitNumber: legacy.regulatoryPermitNumber || legacy.foodSafetyPermitNumber || "",
        description: legacy.description || "",
        status: legacyStatus,
        appliedAt: legacy.appliedAt || legacy.createdAt || null,
        verification: legacy.verification || {},
        legacy: true,
      });
    }

    applications.sort((a, b) => {
      const millis = (v) => v && typeof v.toMillis === "function" ? v.toMillis() : 0;
      return millis(b.appliedAt) - millis(a.appliedAt);
    });
    return res.json({ status: true, applications });
  } catch (error) {
    console.error("List merchant applications error:", error.message || error);
    return fail(res, 500, "Unable to load merchant applications.");
  }
};

exports.reviewMerchantCategoryApplication = async (req, res) => {
  try {
    const adminUid = req.user?.uid;
    const applicationId = clean(req.params.applicationId, 180);
    const decision = clean(req.body?.decision, 20).toLowerCase();
    const notes = clean(req.body?.notes, 1000);
    const registrationChecked = req.body?.registrationChecked === true;
    const categoryPermitChecked = req.body?.categoryPermitChecked === true;
    if (!adminUid) return fail(res, 401, "Authentication required.");
    if (!(await requireAdmin(adminUid))) return fail(res, 403, "Administrator access required.");
    if (!applicationId) return fail(res, 400, "Application ID is required.");
    if (!["approved", "rejected"].includes(decision)) return fail(res, 400, "Decision must be approved or rejected.");
    if (decision === "rejected" && !notes) return fail(res, 400, "A rejection reason is required.");

    const appRef = db.collection("merchantCategoryApplications").doc(applicationId);
    const appSnap = await appRef.get();
    if (!appSnap.exists) return fail(res, 404, "Category application not found.");
    const app = appSnap.data() || {};
    const uid = clean(app.merchantUid, 180);
    const category = clean(app.category, 60);
    const categoryName = CATEGORY_NAMES[category] || "Marketplace";
    const storeName = clean(app.storeName, 120);
    const storefrontId = clean(app.storefrontId, 180);
    const userRef = db.collection("users").doc(uid);
    const userSnap = await userRef.get();
    if (!userSnap.exists) return fail(res, 404, "Applicant user profile not found.");
    if (decision === "approved" && app.sellerType === "business" && !registrationChecked) {
      return fail(res, 400, "Verify the business registration before approval.");
    }
    const permitRequired = ["food", "health_medical", "automobiles"].includes(category);
    if (decision === "approved" && permitRequired && !categoryPermitChecked) {
      return fail(res, 400, `Complete the ${categoryName} compliance review before approval.`);
    }
    const email = clean(userSnap.data()?.email || app.businessEmail, 254);
    if (decision === "approved" && !email) return fail(res, 422, "The applicant has no registered email address.");

    const storefrontRef = db.collection("merchantStorefronts").doc(storefrontId);
    const notificationRef = userRef.collection("notifications").doc();
    const title = decision === "approved" ? "GiftPay Storefront Approved" : "GiftPay Storefront Application Update";
    const body = decision === "approved"
      ? `Congratulations! ${storeName} has been approved in ${categoryName}. You can now manage this storefront on GiftPay.`
      : `Your application for ${storeName} in ${categoryName} was not approved. Reason: ${notes}`;

    await db.runTransaction(async (tx) => {
      const latest = await tx.get(appRef);
      if (!latest.exists) throw new Error("This application no longer exists.");
      if ((latest.data() || {}).status !== "pending") throw new Error("This application has already been reviewed.");
      const now = FV.serverTimestamp();
      tx.update(appRef, {
        status: decision, updatedAt: now,
        "verification.status": decision,
        "verification.registrationChecked": registrationChecked,
        "verification.categoryPermitChecked": categoryPermitChecked,
        "verification.reviewedBy": adminUid,
        "verification.reviewedAt": now,
        "verification.reviewNotes": notes,
      });
      tx.set(storefrontRef, { status: decision, isActive: decision === "approved", reviewedAt: now, updatedAt: now }, { merge: true });
      tx.set(notificationRef, { title, body, category: "marketplace_seller", createdAt: now, read: false });
      // The existing food module still reads foodMerchants/{uid}; mirror only
      // the food storefront decision there until its service layer is migrated.
      if (category === "food") {
        const legacyRef = db.collection("foodMerchants").doc(uid);
        tx.set(legacyRef, {
          status: decision, isActive: decision === "approved", businessCategory: "food",
          businessName: storeName, restaurantName: storeName, storeName,
          categoryApplicationId: applicationId, storefrontId,
          updatedAt: now,
          verification: {
            status: decision, registrationChecked, categoryPermitChecked,
            foodSafetyPermitChecked: categoryPermitChecked,
            reviewedBy: adminUid, reviewedAt: now, reviewNotes: notes,
          },
        }, { merge: true });
      }
    });

    try { await sendPush(uid, title, body); } catch (error) { console.error("Merchant review push failed:", error.message); }
    let emailSent = false;
    if (email) {
      try {
        await sendEmail({ to: email, subject: `GiftPay — ${categoryName} Storefront ${decision}`, html: emailHtml(storeName, categoryName, decision) });
        emailSent = true;
      } catch (error) { console.error(`Merchant application email failed for ${uid}:`, error.message || error); }
    }
    return res.json({ status: true, decision, emailSent, message: `Storefront ${decision}.` });
  } catch (error) {
    const message = error.message || "Unable to review merchant application.";
    const statusCode = message.includes("already been reviewed") || message.includes("no longer exists") ? 409 : 500;
    console.error("Merchant category review error:", error);
    return fail(res, statusCode, message);
  }
};

// Backward-compatible review path for existing foodMerchants/{uid} records.
exports.reviewFoodMerchantApplication = async (req, res) => {
  try {
    const adminUid = req.user?.uid;
    const applicantUid = clean(req.params.uid, 180);
    const decision = clean(req.body?.decision, 20).toLowerCase();
    const notes = clean(req.body?.notes, 1000);
    const registrationChecked = req.body?.registrationChecked === true;
    const categoryPermitChecked = req.body?.categoryPermitChecked === true || req.body?.foodSafetyChecked === true;
    if (!adminUid) return fail(res, 401, "Authentication required.");
    if (!(await requireAdmin(adminUid))) return fail(res, 403, "Administrator access required.");
    if (!applicantUid || !["approved", "rejected"].includes(decision)) return fail(res, 400, "A valid applicant and decision are required.");
    if (decision === "rejected" && !notes) return fail(res, 400, "A rejection reason is required.");
    const sellerRef = db.collection("foodMerchants").doc(applicantUid);
    const [sellerSnap, userSnap] = await Promise.all([sellerRef.get(), db.collection("users").doc(applicantUid).get()]);
    if (!sellerSnap.exists) return fail(res, 404, "Seller application not found.");
    const seller = sellerSnap.data() || {};
    const category = clean(seller.businessCategory || "food", 60);
    const categoryName = CATEGORY_NAMES[category] || "Marketplace";
    if (decision === "approved" && seller.sellerType === "business" && !registrationChecked) return fail(res, 400, "Verify the business registration before approval.");
    if (decision === "approved" && ["food", "health_medical", "automobiles"].includes(category) && !categoryPermitChecked) return fail(res, 400, `Complete the ${categoryName} compliance review before approval.`);
    const now = FV.serverTimestamp();
    await sellerRef.set({ status: decision, isActive: decision === "approved", updatedAt: now, "verification.status": decision, "verification.registrationChecked": registrationChecked, "verification.categoryPermitChecked": categoryPermitChecked, "verification.foodSafetyPermitChecked": category === "food" ? categoryPermitChecked : false, "verification.reviewedBy": adminUid, "verification.reviewedAt": now, "verification.reviewNotes": notes }, { merge: true });
    if (userSnap.exists) {
      const userRef = db.collection("users").doc(applicantUid);
      await userRef.collection("notifications").add({ title: "GiftPay Seller Application Update", body: `Your ${categoryName} application for ${clean(seller.businessName || seller.restaurantName, 120)} is ${decision}.${notes ? ` ${notes}` : ""}`, category: "marketplace_seller", createdAt: now, read: false });
    }
    return res.json({ status: true, decision, message: `Legacy seller application ${decision}.` });
  } catch (error) {
    console.error("Legacy seller review error:", error.message || error);
    return fail(res, 500, "Unable to review seller application.");
  }
};
