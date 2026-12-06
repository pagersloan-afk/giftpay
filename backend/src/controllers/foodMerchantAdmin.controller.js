const admin = require("firebase-admin");
const { sendEmail } = require("../services/email.service");
const { sendPush } = require("../../utils/notify");

const db = admin.firestore();

function escapeHtml(value) {
  return String(value ?? "").replace(/&/g, "&amp;").replace(/</g, "&lt;")
    .replace(/>/g, "&gt;").replace(/"/g, "&quot;").replace(/'/g, "&#039;");
}
function emailHtml(storeName, categoryName) {
  const safeName = escapeHtml(storeName || "your store");
  const safeCategory = escapeHtml(categoryName || "Marketplace");
  return `<!DOCTYPE html><html><head><meta charset="UTF-8"><title>GiftPay Seller Approved</title></head>
  <body style="margin:0;padding:24px;background:#f4f7fb;font-family:Arial,sans-serif;color:#1f2937">
  <div style="max-width:620px;margin:20px auto;background:#fff;border-radius:14px;overflow:hidden">
  <div style="background:#273D68;padding:26px 30px;color:#fff;font-size:24px;font-weight:700">GiftPay</div>
  <div style="padding:30px"><h2 style="color:#273D68">Your GiftPay seller application is approved!</h2>
  <p style="font-size:16px;line-height:1.7;color:#4b5563">Congratulations! <strong>${safeName}</strong> has been approved in the ${safeCategory} category. You can now set up your storefront and publish products.</p></div>
  <div style="padding:18px 30px;background:#f8fafc;border-top:1px solid #e5e7eb;font-size:12px;color:#9ca3af">© ${new Date().getFullYear()} GiftPay. All rights reserved.</div>
  </div></body></html>`;
}

exports.reviewFoodMerchantApplication = async (req, res) => {
  try {
    const adminUid = req.user?.uid;
    const applicantUid = String(req.params.uid || "").trim();
    const decision = String(req.body?.decision || "").toLowerCase();
    const notes = String(req.body?.notes || "").trim();
    const registrationChecked = req.body?.registrationChecked === true;
    const categoryPermitChecked = req.body?.categoryPermitChecked === true ||
      req.body?.foodSafetyChecked === true; // legacy admin clients remain compatible.

    if (!adminUid) return res.status(401).json({ status: false, message: "Authentication required." });
    if (!applicantUid) return res.status(400).json({ status: false, message: "Seller user ID is required." });
    if (!["approved", "rejected"].includes(decision)) return res.status(400).json({ status: false, message: "Decision must be approved or rejected." });
    if (decision === "rejected" && !notes) return res.status(400).json({ status: false, message: "A rejection reason is required." });
    if (adminUid === applicantUid) return res.status(403).json({ status: false, message: "Administrators cannot review their own seller application." });

    const adminRef = db.collection("users").doc(adminUid);
    const adminDoc = await adminRef.get();
    const adminData = adminDoc.exists ? adminDoc.data() || {} : {};
    if (!(adminData.isAdmin === true || adminData.role === "admin")) {
      return res.status(403).json({ status: false, message: "Administrator access required." });
    }

    const sellerRef = db.collection("foodMerchants").doc(applicantUid);
    const userRef = db.collection("users").doc(applicantUid);
    const [sellerDoc, userDoc] = await Promise.all([sellerRef.get(), userRef.get()]);
    if (!sellerDoc.exists) return res.status(404).json({ status: false, message: "Seller application not found." });
    if (!userDoc.exists) return res.status(404).json({ status: false, message: "Applicant user profile not found." });

    const seller = sellerDoc.data() || {};
    const user = userDoc.data() || {};
    const sellerType = String(seller.sellerType || "business");
    const category = String(seller.businessCategory || "food");
    const categoryName = ({
      food: "Food & Restaurants", fashion: "Fashion & Lifestyle", groceries: "Groceries",
      electronics: "Electronics", health_medical: "Health & Medical", home_living: "Home & Living",
      beauty: "Beauty & Personal Care", services: "Services", automobiles: "Automobiles & Vehicles",
    })[category] || "Marketplace";
    const storeName = String(seller.businessName || seller.restaurantName || "your store");
    if (decision === "approved" && sellerType === "business" && !registrationChecked) {
      return res.status(400).json({ status: false, message: "Verify the business registration before approval." });
    }
    // Category-specific permit review is mandatory for regulated categories.
    const permitRequired = ["food", "health_medical", "automobiles"].includes(category);
    if (decision === "approved" && permitRequired && !categoryPermitChecked) {
      return res.status(400).json({ status: false, message: `Complete the ${categoryName} compliance review before approval.` });
    }
    const registeredEmail = String(user.email || seller.businessEmail || "").trim();
    if (decision === "approved" && !registeredEmail) {
      return res.status(422).json({ status: false, message: "The applicant has no registered email address." });
    }

    const title = decision === "approved" ? "GiftPay Seller Application Approved" : "GiftPay Seller Application Update";
    const body = decision === "approved"
      ? `Congratulations! Your store ${storeName} has been approved in ${categoryName}. You can now set up your GiftPay storefront.`
      : `Your seller application for ${storeName} was not approved. Reason: ${notes}`;
    const notificationRef = userRef.collection("notifications").doc();

    await db.runTransaction(async (tx) => {
      const latest = await tx.get(sellerRef);
      if (!latest.exists) throw new Error("This application no longer exists.");
      if ((latest.data() || {}).status !== "pending") throw new Error("This application has already been reviewed. Refresh the list.");
      const now = admin.firestore.FieldValue.serverTimestamp();
      tx.update(sellerRef, {
        status: decision, isActive: decision === "approved", updatedAt: now,
        "verification.status": decision,
        "verification.registrationChecked": registrationChecked,
        "verification.categoryPermitChecked": categoryPermitChecked,
        "verification.foodSafetyPermitChecked": category === "food" ? categoryPermitChecked : false,
        "verification.reviewedBy": adminUid,
        "verification.reviewedAt": now,
        "verification.reviewNotes": notes,
      });
      tx.set(notificationRef, {
        title, body, category: "marketplace_seller",
        createdAt: admin.firestore.FieldValue.serverTimestamp(), read: false,
      });
    });

    try { await sendPush(applicantUid, title, body); }
    catch (error) { console.error("Seller approval push failed:", error.message); }

    let emailSent = false;
    let emailError = null;
    if (decision === "approved") {
      try {
        await sendEmail({ to: registeredEmail, subject: "GiftPay — Seller Application Approved", html: emailHtml(storeName, categoryName) });
        emailSent = true;
      } catch (error) {
        emailError = error.message || "Email delivery failed";
        console.error(`Seller approval email failed for ${applicantUid}:`, emailError);
      }
    }
    return res.status(200).json({
      status: true,
      message: decision === "approved" ? "Seller approved. In-app notification saved." : "Seller application rejected. In-app notification saved.",
      decision, emailSent: decision === "approved" ? emailSent : null, emailError,
    });
  } catch (error) {
    const message = error.message || "Unable to review seller application.";
    const statusCode = message.includes("already been reviewed") || message.includes("no longer exists") ? 409 : 500;
    console.error("Seller review error:", error);
    return res.status(statusCode).json({ status: false, message });
  }
};
